#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
checker="$PWD/Scripts/check_ipa.py"
output="$PWD/artifacts"
derived="$PWD/build/DerivedData"
mkdir -p "$output"
base=(-project Anxin.xcodeproj -scheme Anxin -derivedDataPath "$derived")
if [[ "${1:-all}" != ipa ]]; then
    device=$(xcodebuild "${base[@]}" -showdestinations | python3 Scripts/select_simulator.py)
    xcrun simctl boot "$device" || xcrun simctl bootstatus "$device" -b
    xcodebuild "${base[@]}" -destination "platform=iOS Simulator,id=$device" -configuration Debug \
        -parallel-testing-enabled NO -resultBundlePath "$output/Test-$(date +%s).xcresult" test
    [[ "${1:-all}" == test ]] && exit 0
fi
xcodebuild "${base[@]}" -configuration Release -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
stage=$(mktemp -d)
mkdir "$stage/Payload"
ditto "$derived/Build/Products/Release-iphoneos/Anxin.app" "$stage/Payload/Anxin.app"
cd "$stage"
for binary in Payload/Anxin.app/Anxin Payload/Anxin.app/PlugIns/AnxinWidget.appex/AnxinWidget; do
    xcrun lipo "$binary" -verify_arch arm64
    xcrun vtool -show-build "$binary" | grep -E 'platform +IOS$'
    if codesign -dv "$binary" 2>/dev/null; then echo "Unexpected signature" >&2; exit 1; fi
done
zip -qry Anxin-unsigned.ipa Payload
unzip -tq Anxin-unsigned.ipa
python3 "$checker" Anxin-unsigned.ipa
mv Anxin-unsigned.ipa "$output/"
cd "$output"
shasum -a 256 Anxin-unsigned.ipa > Anxin-unsigned.ipa.sha256
shasum -a 256 -c Anxin-unsigned.ipa.sha256
