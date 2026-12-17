#!/usr/bin/env bash
set -euo pipefail
mkdir -p compatibility-evidence
test_dir=$(mktemp -d)
device_id=""
trap 'if [[ -n "$device_id" ]]; then xcrun simctl delete "$device_id"; fi; rm -rf "$test_dir"' EXIT
app_dir="$test_dir/DKCompatibility.app"
mkdir -p "$app_dir"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
architecture=$(uname -m)
xcrun --sdk iphonesimulator clang -arch "$architecture" -isysroot "$sdk" -mios-simulator-version-min=15.0 \
    -fobjc-arc -Werror=unguarded-availability-new -DDK_TEST_LEGACY_GLASS=1 '-DDK_VERSION=@"test"' \
    -Isrc/Shared -Isrc/Features/Temple -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    tests/CompatibilityHarness.m src/Shared/DKLegacyGlassView.m src/Shared/DKGlassGuard.m \
    src/Features/Temple/DKTempleLoginPay.m src/Features/Temple/DKTempleStatusProbe.m \
    -o "$app_dir/DKCompatibility"
cat > "$app_dir/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.doimty.DKCompatibility</string>
<key>CFBundleExecutable</key><string>DKCompatibility</string>
<key>CFBundleName</key><string>DKCompatibility</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>15.0</string>
<key>LSRequiresIPhoneOS</key><true/>
<key>UILaunchScreen</key><dict/>
</dict></plist>
PLIST
codesign --force --sign - "$app_dir"
# Exercise the actual native tab-bar functions and UIKit's real platter. The
# source prefix is plain ObjC++: omit only Logos hooks and settings registration
# so the harness can drive layout/mirror explicitly against its host fixtures.
native_app_dir="$test_dir/DKNativeTabBar.app"
mkdir -p "$native_app_dir"
python3 - "$test_dir" "$app_dir/Info.plist" "$native_app_dir/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
source = Path('src/Features/TabBar/DKGlassTabBar.xm').read_text()
prefix, marker, _ = source.partition('\n#pragma mark - Hook\n')
assert marker and '%hook' not in prefix and '%ctor' not in prefix
Path(sys.argv[1], 'DKGlassTabBarUnderTest.inc').write_text(prefix)
info = plistlib.loads(Path(sys.argv[2]).read_bytes())
info.update(CFBundleIdentifier='com.doimty.DKNativeTabBar', CFBundleExecutable='DKNativeTabBar',
            CFBundleName='DKNativeTabBar', MinimumOSVersion='26.0')
Path(sys.argv[3]).write_bytes(plistlib.dumps(info))
PY
native_includes=(-I"$test_dir")
while IFS= read -r directory; do native_includes+=(-I"$directory"); done < <(find src -type d | sort)
xcrun --sdk iphonesimulator clang++ -arch "$architecture" -isysroot "$sdk" -mios-simulator-version-min=26.0 \
    -fobjc-arc -Werror=unguarded-availability-new -Wno-deprecated-declarations '-DDK_VERSION=@"test"' \
    "${native_includes[@]}" -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    tests/NativeTabBarHarness.mm src/Shared/DKUtils.m src/Shared/DKGlassGuard.m \
    src/Shared/DKLegacyGlassView.m src/Shared/DKViewAdjust.m src/Shared/DKImageOpaque.m \
    src/Features/TabBar/DKTabBarIcons.m src/Features/TabBar/DKTabBarIconDraw.m \
    -o "$native_app_dir/DKNativeTabBar"
codesign --force --sign - "$native_app_dir"
xcrun simctl list -j > "$test_dir/simulators.json"
python3 - "$test_dir/simulators.json" > "$test_dir/selection.txt" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
runtimes = [r for r in data['runtimes'] if r.get('isAvailable') and r['identifier'].startswith('com.apple.CoreSimulator.SimRuntime.iOS-')]
assert runtimes, 'No installed iOS simulator runtime'
runtime = sorted(runtimes, key=lambda r: tuple(map(int, r['version'].split('.'))))[-1]
existing = [d for d in data['devices'].get(runtime['identifier'], []) if d.get('isAvailable') and 'iPhone' in d['name']]
device_type = next((d.get('deviceTypeIdentifier') for d in existing if d.get('deviceTypeIdentifier')), None)
devices = [d for d in data['devicetypes'] if d['name'] == 'iPhone 16 Pro']
assert devices
print(device_type or devices[0]['identifier'])
print(runtime['identifier'])
PY
device_type=$(sed -n '1p' "$test_dir/selection.txt")
runtime=$(sed -n '2p' "$test_dir/selection.txt")
device_id=$(xcrun simctl create DYKillerCompatibility "$device_type" "$runtime")
xcrun simctl boot "$device_id"
xcrun simctl bootstatus "$device_id" -b
xcrun simctl install "$device_id" "$app_dir"
xcrun simctl launch "$device_id" com.doimty.DKCompatibility
container=$(xcrun simctl get_app_container "$device_id" com.doimty.DKCompatibility data)
for attempt in $(seq 1 30); do
    if [[ -f "$container/Documents/compatibility.json" ]]; then break; fi
    sleep 1
done
cp "$container/Documents/compatibility.json" compatibility-evidence/compatibility.json
xcrun simctl io "$device_id" screenshot compatibility-evidence/legacy-glass.png
python3 - <<'PY'
import json
data = json.load(open('compatibility-evidence/compatibility.json'))
print(json.dumps(data, ensure_ascii=False, indent=2))
assert data['passed'], 'Compatibility runtime contracts failed'
PY
xcrun simctl install "$device_id" "$native_app_dir"
xcrun simctl launch "$device_id" com.doimty.DKNativeTabBar
native_container=$(xcrun simctl get_app_container "$device_id" com.doimty.DKNativeTabBar data)
for attempt in $(seq 1 45); do
    if [[ -f "$native_container/Documents/native-tabbar.json" ]]; then break; fi
    sleep 1
done
if [[ ! -f "$native_container/Documents/native-tabbar.json" ]]; then
    xcrun simctl spawn "$device_id" log show --last 2m --predicate 'process == "DKNativeTabBar"' > compatibility-evidence/native-tabbar-console.txt
    echo 'Native tab-bar harness did not finish' >&2
    exit 1
fi
cp "$native_container/Documents/native-tabbar.json" compatibility-evidence/
cp "$native_container"/Documents/native-*.png compatibility-evidence/
cp "$native_container"/Documents/legacy-*.png compatibility-evidence/
python3 - <<'PY'
import json
data = json.load(open('compatibility-evidence/native-tabbar.json'))
print(json.dumps(data, ensure_ascii=False, indent=2))
assert data['passed'] and all(data['checks'].values()), 'Native glass/ink runtime checks failed'
PY
