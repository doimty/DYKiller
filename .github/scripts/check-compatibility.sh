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
