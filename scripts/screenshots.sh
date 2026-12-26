#!/usr/bin/env bash
# Takes the screenshots in docs/images. The app's windows come to the front for about 20 seconds.
# Only those windows are captured, never the rest of the screen. The terminal needs the Screen Recording permission.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/dev.sh
out="${1:-docs/images}"
exchange="$(mktemp -d)"
trap 'rm -rf "$exchange"' EXIT
mkdir -p "$out" .dist
TEST_RUNNER_SCREENSHOTS="$exchange" xcodebuild -project Pixstep.xcodeproj -scheme Pixstep -derivedDataPath "$DERIVED_DATA" \
    -destination "platform=macOS,arch=$(uname -m)" test -only-testing:PixstepTests/ScreenshotTests >.dist/screenshots.log 2>&1 &
tests=$!
while kill -0 $tests 2>/dev/null; do
    for request in "$exchange"/*; do
        [[ -f "$request" ]] || continue
        name="$(basename "$request")"
        screencapture -x -o "-l$(cat "$request")" "$out/$name.png" && sips -Z 1400 "$out/$name.png" >/dev/null && echo "$name"
        rm -f "$request"
    done
    sleep 0.1
done
wait $tests || { grep -E "error:" .dist/screenshots.log | sort -u | head; exit 1; }
