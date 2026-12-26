#!/usr/bin/env bash
# Builds an optimized Pixstep.app for Apple silicon and Intel, and packages it as dist/Pixstep-<version>.zip.
#
# Usage: scripts/build-release.sh [--dmg]          --dmg also makes dist/Pixstep.dmg
#
# Without a Developer ID the app is signed ad hoc, and macOS asks for confirmation the first time it is opened.
# To sign it for others: IDENTITY="Developer ID Application: …" scripts/build-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/dev.sh
identity="${IDENTITY:--}"

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi

log=.dist/release.log
mkdir -p .dist dist
echo "Building…"
if ! xcodebuild -project Pixstep.xcodeproj -scheme Pixstep -configuration Release -derivedDataPath "$DERIVED_DATA" \
    -destination "generic/platform=macOS" ONLY_ACTIVE_ARCH=NO build >"$log" 2>&1; then
    grep "error:" "$log" | sort -u | head -20
    exit 1
fi
app="$DERIVED_DATA/Build/Products/Release/Pixstep.app"
if [[ "$identity" != "-" ]]; then codesign --force --options runtime --timestamp --sign "$identity" "$app"; fi

codesign --verify --deep --strict "$app"
signature="$(codesign -dv "$app" 2>&1)"
entitlements="$(codesign -d --entitlements - "$app" 2>/dev/null)"
[[ "$signature" == *runtime* ]] || { echo "error: the hardened runtime is off" >&2; exit 1; }
[[ "$entitlements" != *get-task-allow* ]] || { echo "error: this is a debug signature" >&2; exit 1; }
version="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")"
echo "Pixstep $version for $(lipo -archs "$app/Contents/MacOS/Pixstep"), $(du -sh "$app" | cut -f1 | tr -d ' '), signature valid, hardened runtime on"

zip="dist/Pixstep-$version.zip"
rm -f "$zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
echo "Wrote $zip ($(du -h "$zip" | cut -f1 | tr -d ' '))"

if [[ "${1:-}" == "--dmg" ]]; then
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    icon="$app/Contents/Resources/AppIcon.icns"
    mkdir "$work/disk"
    cp -R "$app" "$work/disk/"
    ln -s /Applications "$work/disk/Applications"
    cp "$icon" "$work/disk/.VolumeIcon.icns"
    hdiutil create -quiet -volname "Pixstep $version" -srcfolder "$work/disk" -fs HFS+ -format UDRW "$work/writable.dmg"
    # The icon counts only once the disk itself is marked as having one.
    hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/mount" "$work/writable.dmg"
    xcrun SetFile -a C "$work/mount"
    hdiutil detach -quiet "$work/mount"
    rm -f dist/Pixstep.dmg
    hdiutil convert -quiet "$work/writable.dmg" -format UDZO -imagekey zlib-level=9 -o dist/Pixstep.dmg
    # Also for the file in Finder. This one is lost when the file is uploaded, and CI has no use for it.
    [[ -n "${CI:-}" ]] || osascript -l JavaScript >/dev/null -e "ObjC.import('AppKit'); \$.NSWorkspace.sharedWorkspace.setIconForFileOptions(\$.NSImage.alloc.initWithContentsOfFile('$icon'), '$PWD/dist/Pixstep.dmg', 0)"
    hdiutil verify -quiet dist/Pixstep.dmg
    echo "Wrote dist/Pixstep.dmg ($(du -h dist/Pixstep.dmg | cut -f1 | tr -d ' '))"
fi
