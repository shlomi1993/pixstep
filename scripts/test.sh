#!/usr/bin/env bash
# Builds everything once, then runs independent groups of tests at the same time.
#
# Usage: scripts/test.sh             core, app and speed tests
#        scripts/test.sh --ui        also the UI tests, which take over the mouse and keyboard for a few minutes
#        scripts/test.sh --ui-only   only the UI tests
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/dev.sh
mode="${1:-}"
logs=".dist/test-logs"
rm -rf "$logs" && mkdir -p "$logs"
common=(-project Pixstep.xcodeproj -scheme Pixstep -derivedDataPath "$DERIVED_DATA" -destination "platform=macOS,arch=$(uname -m)")

echo "Building…"
if ! xcodebuild "${common[@]}" build-for-testing >"$logs/build.log" 2>&1; then
    grep -E "error: " "$logs/build.log" | sort -u | head -30
    exit 1
fi

run() { # name, test identifiers…
    local name="$1"; shift
    # A test that hangs is stopped after three minutes, with a report of where it hung.
    xcodebuild "${common[@]}" -resultBundlePath "$logs/$name.xcresult" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 180 \
        -default-test-execution-time-allowance 180 test-without-building "${@/#/-only-testing:}" >"$logs/$name.log" 2>&1
    echo $? >"$logs/$name.status"
}

if [[ "$mode" != "--ui-only" ]]; then
    # Each group runs in its own process with its own settings and temporary folders.
    run core ViewerCoreTests &
    run app-browsing PixstepTests/BrowsingTests PixstepTests/LiveFolderTests &
    run app-canvas PixstepTests/CanvasTests PixstepTests/PageTests PixstepTests/HDRTests &
    run app-files PixstepTests/RobustnessTests PixstepTests/SlideshowTests &
    run app-actions PixstepTests/RotationTests PixstepTests/FileActionTests &
    run app-video PixstepTests/VideoTests &
    run app-video-slideshow PixstepTests/VideoSlideshowTests &
    wait
    # Alone, because anything running at the same time would distort the measurements.
    run performance PixstepTests/PerformanceTests
fi
[[ "$mode" == --ui* ]] && run ui PixstepUITests

failed=0
for status in "$logs"/*.status; do
    name="$(basename "$status" .status)"
    grep -E "error: -\[|error: Test|macOS asked|audit: |perf: |Restarting after|Testing failed" "$logs/$name.log" | awk '!seen[$0]++' | sed "s/^/[$name] /"
    echo "[$name] $(grep -cE "^Test Case .* passed" "$logs/$name.log") passed, $(grep -cE "^Test Case .* failed" "$logs/$name.log") failed"
    [[ "$(cat "$status")" == 0 ]] || { failed=1; echo "[$name] FAILED, see $logs/$name.log"; }
done
exit $failed
