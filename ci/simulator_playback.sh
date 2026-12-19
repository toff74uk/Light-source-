#!/bin/bash
set -euo pipefail
mkdir -p playback-check
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
matches=[d for version in sorted(devices, reverse=True) if ".iOS-" in version for d in devices[version] if d["name"].startswith("iPhone")]
if not matches: raise SystemExit("No iPhone runtime installed")
print(next((d["udid"] for d in matches if "Pro Max" in d["name"]), matches[0]["udid"]))')
echo "Booting iPhone"
xcrun simctl bootstatus "$DEVICE" -b
echo "Compiling simulator app"
xcodebuild build -workspace LightMedia.xcworkspace -scheme LightMedia -configuration Debug \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath "$RUNNER_TEMP/Sim" \
  CODE_SIGNING_ALLOWED=NO > playback-check/build.log 2>&1 || {
  grep 'error:' playback-check/build.log | head -40
  exit 1
}
echo "Installing simulator app"
xcrun simctl install "$DEVICE" "$RUNNER_TEMP/Sim/Build/Products/Debug-iphonesimulator/LightMedia.app"
folder="$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE_ID" data)/tmp"
xcrun simctl launch --stdout="$PWD/playback-check/app.log" --stderr="$PWD/playback-check/errors.log" "$DEVICE" "$BUNDLE_ID" --check-player
for i in {1..720}; do
    if [[ -e "$folder/failed" ]]; then
        cat "$folder/failed"
        xcrun simctl io "$DEVICE" screenshot playback-check/error.png
        exit 1
    fi
    if [[ -e "$folder/movie" && ! -e playback-check/video.png ]]; then
        xcrun simctl io "$DEVICE" screenshot playback-check/video.png
        touch "$folder/movie.captured"
    fi
    for name in music settings appearance; do
        if [[ -e "$folder/$name" && ! -e "playback-check/$name.png" ]]; then
            xcrun simctl io "$DEVICE" screenshot "playback-check/$name.png"
            touch "$folder/$name.captured"
        fi
    done
    if [[ -e "$folder/passed" ]]; then
        cat "$folder/passed"
        exit 0
    fi
    sleep 0.25
done
echo "No playback result from the simulator"
ls -la "$folder"
tail -30 playback-check/errors.log || true
xcrun simctl io "$DEVICE" screenshot playback-check/error.png
exit 1
