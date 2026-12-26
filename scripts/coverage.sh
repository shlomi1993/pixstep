#!/usr/bin/env bash
# Measures how much of ViewerCore its own tests run. Usage: scripts/coverage.sh [--min PERCENT]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/dev.sh
minimum=0
[[ "${1:-}" == "--min" ]] && minimum="$2"
package=Packages/ViewerCore
build="$PWD/.dist/coverage"
mkdir -p "$build"
if ! swift test --package-path "$package" --scratch-path "$build" --enable-code-coverage >"$build/test.log" 2>&1; then
    grep -E "error:" "$build/test.log" | head -20
    exit 1
fi
bin="$(swift build --package-path "$package" --scratch-path "$build" --show-bin-path)"
coverage() {
    xcrun llvm-cov "$@" "$bin/ViewerCorePackageTests.xctest/Contents/MacOS/ViewerCorePackageTests" -instr-profile "$bin/codecov/default.profdata" \
        -ignore-filename-regex "Tests|ViewerTestSupport|\.build|\.dist|checkouts|runner\.swift"
}
summary="$(coverage report)"
awk '/swift |cpp |TOTAL/ { printf "%-28s %s\n", $1, $10 }' <<<"$summary"
total="$(awk '/TOTAL/ { sub("%", "", $10); print $10 }' <<<"$summary")"
echo "ViewerCore line coverage: $total%"
awk -v total="$total" -v minimum="$minimum" 'BEGIN { exit !(total >= minimum) }' || { echo "Below the minimum of $minimum%."; exit 1; }
