#!/usr/bin/env bash
# Checks the code style. Usage: scripts/lint.sh [--fix]
set -euo pipefail
cd "$(dirname "$0")/.."
sources=(App/Sources AppTests AppUITests Packages/ViewerCore/Sources Packages/ViewerCore/Tests Packages/ViewerCore/Package.swift)
[[ "${1:-}" == "--fix" ]] && xcrun swift-format format --in-place --recursive "${sources[@]}"
xcrun swift-format lint --strict --recursive "${sources[@]}"
echo "Style is clean."
