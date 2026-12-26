#!/usr/bin/env bash
# Shared settings for the other scripts: finds Xcode even when xcode-select points at the Command Line Tools.
if ! xcodebuild -version >/dev/null 2>&1; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
DERIVED_DATA="${DERIVED_DATA:-.dist/DerivedData}"
