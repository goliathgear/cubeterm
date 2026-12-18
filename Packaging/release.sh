#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---local}"
identity=""
suffix=""
case "$mode" in
    --local) suffix="-local" ;;
    --sign|--notarize)
        # Restrict selection to valid Developer ID Application identities with a private key.
        identity="$(security find-identity -v -p codesigning |
            awk -v team="${APPLE_TEAM_ID:-}" '/"Developer ID Application:/ {
                if (!team || index($0, "(" team ")")) print $2
            }')"
        if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
            echo "Select one valid Developer ID Application identity. Set APPLE_TEAM_ID if needed." >&2
            exit 1
        fi
        bash Packaging/test.sh
        ;;
    *) echo "Usage: bash Packaging/release.sh [--local|--sign|--notarize]" >&2; exit 2 ;;
esac
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
name="CubeTerm-$version-macOS-Apple-Silicon$suffix.dmg"
if [[ -n "$identity" && -e "dist/$name" ]]; then
    echo "Existing release image at dist/$name. Resume notarization or increment the version." >&2
    exit 1
fi
bash build-app.sh "$identity"
stage="$(mktemp -d "$PWD/.build/CubeTerm-dmg.XXXXXX")"
mounted=false
cleanup() {
    if "$mounted"; then hdiutil detach "$stage/mount" -quiet || return 1; fi
    rm -rf "$stage"
}
trap cleanup EXIT

swift Packaging/Installer.swift "$stage"
uv run --isolated --with dmgbuild==2.0.0 dmgbuild \
    -s Packaging/dmg-settings.py -D "art=$stage" "CubeTerm" "$stage/$name"

if [[ -n "$identity" ]]; then
    identifier="$(plutil -extract CFBundleIdentifier raw Info.plist)"
    codesign --sign "$identity" --timestamp --identifier "$identifier.dmg" "$stage/$name"
    codesign --verify --strict "$stage/$name"
fi
hdiutil verify "$stage/$name" -quiet
mkdir "$stage/mount"
hdiutil attach -nobrowse -readonly -mountpoint "$stage/mount" "$stage/$name" -quiet
mounted=true
test "$(readlink "$stage/mount/Applications")" = /Applications
test -s "$stage/mount/.background.tiff"
test -s "$stage/mount/.DS_Store"
codesign --verify --deep --strict "$stage/mount/CubeTerm.app"
cmp dist/CubeTerm.app/Contents/MacOS/CubeTerm "$stage/mount/CubeTerm.app/Contents/MacOS/CubeTerm"
hdiutil detach "$stage/mount" -quiet
mounted=false
mv "$stage/preview.png" dist/CubeTerm-Installer.png
mv "$stage/$name" "dist/$name"
echo "Verified $PWD/dist/$name"
if [[ "$mode" == --notarize ]]; then
    bash Packaging/notarize.sh
fi
