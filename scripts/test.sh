#!/usr/bin/env bash
# Builds everything once, then runs independent groups of tests at the same time.
#
# Usage: scripts/test.sh [--ui]      --ui also runs the UI tests, which take over the mouse and keyboard.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/dev.sh
logs=".dist/test-logs"
rm -rf "$logs" && mkdir -p "$logs"

echo "Building…"
if ! xcodebuild -project Pixstep.xcodeproj -scheme Pixstep -derivedDataPath "$DERIVED_DATA" -destination "platform=macOS,arch=$(uname -m)" \
    build-for-testing >"$logs/build.log" 2>&1; then
    grep -E "error: " "$logs/build.log" | sort -u | head -30
    exit 1
fi

run() { # name, test identifiers…
    local name="$1"; shift
    xcodebuild -project Pixstep.xcodeproj -scheme Pixstep -derivedDataPath "$DERIVED_DATA" -destination "platform=macOS,arch=$(uname -m)" \
        -resultBundlePath "$logs/$name.xcresult" test-without-building "${@/#/-only-testing:}" >"$logs/$name.log" 2>&1
    echo $? >"$logs/$name.status"
}

# Each group runs in its own process with its own settings and temporary folders.
run core ViewerCoreTests &
run app-browsing PixstepTests/BrowsingTests PixstepTests/LiveFolderTests &
run app-canvas PixstepTests/CanvasTests &
run app-files PixstepTests/RobustnessTests PixstepTests/SlideshowTests &
run app-actions PixstepTests/RotationTests PixstepTests/FileActionTests &
wait
# Alone, because anything running at the same time would distort the measurements.
run performance PixstepTests/PerformanceTests
[[ "${1:-}" == "--ui" ]] && run ui PixstepUITests

failed=0
for status in "$logs"/*.status; do
    name="$(basename "$status" .status)"
    grep -E "error: -\[|error: Test|Executed .* tests?,|perf: |Restarting after|Testing failed" "$logs/$name.log" | awk '!seen[$0]++' | grep -v "^$" | sed "s/^/[$name] /"
    [[ "$(cat "$status")" == 0 ]] || { failed=1; echo "[$name] FAILED, see $logs/$name.log"; }
done
exit $failed
