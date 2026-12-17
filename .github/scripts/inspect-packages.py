#!/usr/bin/env python3
"""Inspect actual deb payloads and Mach-O deployment/ABI/imports, without dpkg on macOS."""
import hashlib
import io
import json
import lzma
from pathlib import Path
import struct
import subprocess
import tarfile


def ar_members(blob):
    assert blob[:8] == b"!<arch>\n", "not a deb/ar archive"
    offset = 8
    while offset < len(blob):
        header = blob[offset:offset + 60]
        assert len(header) == 60 and header[58:] == b"`\n"
        size = int(header[48:58])
        name = header[:16].decode().strip().rstrip("/")
        offset += 60
        yield name, blob[offset:offset + size]
        offset += size + size % 2


def unpack_tar(name, blob):
    if name.endswith(".zst"):
        blob = subprocess.check_output(["zstd", "-d", "-c"], input=blob)
    return tarfile.open(fileobj=io.BytesIO(blob), mode="r:*")


def version(value):
    return f"{value >> 16}.{value >> 8 & 255}.{value & 255}"


def macho(blob):
    if blob[:4] == b"\xca\xfe\xba\xbe":
        count = struct.unpack_from(">I", blob, 4)[0]
        results = []
        for index in range(count):
            _, _, offset, size, _ = struct.unpack_from(">5I", blob, 8 + 20 * index)
            results.extend(macho(blob[offset:offset + size]))
        return results
    assert blob[:4] == b"\xcf\xfa\xed\xfe", "unsupported Mach-O format"
    _, cpu, subtype, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<8I", blob)
    assert cpu == 0x100000C, f"unexpected CPU {cpu:#x}"
    result = {"arch": "arm64e" if subtype & 0xFFFFFF == 2 else "arm64",
              "cpu_subtype": f"0x{subtype:08x}", "dependencies": []}
    offset, symtab = 32, None
    for _ in range(ncmds):
        command, size = struct.unpack_from("<II", blob, offset)
        assert size >= 8 and offset + size <= 32 + sizeofcmds
        if command == 0x32:  # LC_BUILD_VERSION
            platform, minimum, sdk = struct.unpack_from("<III", blob, offset + 8)
            result.update(platform=platform, minimum_ios=version(minimum), sdk=version(sdk))
        elif command == 0x25:  # LC_VERSION_MIN_IPHONEOS
            minimum, sdk = struct.unpack_from("<II", blob, offset + 8)
            result.update(platform=2, minimum_ios=version(minimum), sdk=version(sdk))
        elif command in (0xC, 0x80000018, 0x8000001F):
            name_offset = struct.unpack_from("<I", blob, offset + 8)[0]
            name = blob[offset + name_offset:offset + size].split(b"\0", 1)[0].decode()
            result["dependencies"].append({"path": name, "weak": command == 0x80000018})
        elif command == 2:
            symtab = struct.unpack_from("<4I", blob, offset + 8)
        offset += size
    assert result.get("platform") == 2 and "minimum_ios" in result
    minimum = tuple(map(int, result["minimum_ios"].split(".")))
    assert minimum <= (15, 0, 0), f"deployment target excludes iOS 15: {result}"
    if result["arch"] == "arm64e":
        assert subtype & 0x80000000, "arm64e uses legacy ABI rather than iOS 14+ ABI"
    assert not any("substrate" in d["path"].lower() for d in result["dependencies"]), "unexpected Substrate linkage"
    # New UIKit class references must be weak imports for loading on iOS 15.
    new_classes = ("UIGlassEffect", "UICornerConfiguration", "UICornerRadius", "UITraitUserInterfaceStyle")
    imports = {}
    if symtab:
        symoff, count, stroff, strsize = symtab
        for i in range(count):
            strx, kind, _, desc, _ = struct.unpack_from("<IBBHQ", blob, symoff + i * 16)
            if kind & 0x0E or not 0 < strx < strsize:
                continue
            name = blob[stroff + strx:stroff + strsize].split(b"\0", 1)[0].decode()
            if name.startswith("_OBJC_CLASS_$_") and any(name.endswith(c) for c in new_classes):
                imports[name] = bool(desc & 0x40)  # N_WEAK_REF
                assert desc & 0x40, f"new UIKit class is strongly imported: {name}"
    result["new_uikit_class_weak_imports"] = imports
    return [result]


def main():
    expected_version = next(line.split(":", 1)[1].strip() for line in Path("control").read_text().splitlines() if line.startswith("Version:"))
    expected_arch = {"arm-rootful": "iphoneos-arm", "arm64-rootless": "iphoneos-arm64", "arm64e-roothide": "iphoneos-arm64e"}
    report = []
    for suffix, arch in expected_arch.items():
        path = Path(f"packages/DYKiller_{expected_version}_{suffix}.deb")
        blob = path.read_bytes()
        members = dict(ar_members(blob))
        control_name = next(n for n in members if n.startswith("control.tar"))
        with unpack_tar(control_name, members[control_name]) as archive:
            member = next(m for m in archive if m.name.removeprefix("./") == "control")
            metadata = dict(line.split(": ", 1) for line in archive.extractfile(member).read().decode().splitlines() if ": " in line)
        assert metadata["Package"] == "com.hierarch.dykiller" and metadata["Version"] == expected_version
        assert metadata["Architecture"] == arch
        assert "firmware (>= 14.0)" in metadata["Depends"]
        data_name = next(n for n in members if n.startswith("data.tar"))
        with unpack_tar(data_name, members[data_name]) as archive:
            files = list(archive)
            dylib = next(m for m in files if m.name.endswith("/DYKiller.dylib"))
            prefix = "var/jb/" if suffix == "arm64-rootless" else ""
            assert dylib.name.removeprefix("./").startswith(prefix + "Library/MobileSubstrate/DynamicLibraries/")
            license_member = next(m for m in files if m.name.endswith("/com.hierarch.dykiller/copyright"))
            assert b"Copyright (c) 2026 TempleLab" in archive.extractfile(license_member).read()
            slices = macho(archive.extractfile(dylib).read())
        assert {s["arch"] for s in slices} == {"arm64", "arm64e"}
        report.append({"file": path.name, "size": len(blob), "sha256": hashlib.sha256(blob).hexdigest(), "control": metadata, "payload_dylib": dylib.name, "slices": slices})
    report_path = Path("packages/package-inspection.json")
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(report_path.read_text())


if __name__ == "__main__":
    main()
