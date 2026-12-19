#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

identity="${1:-}"
if [[ -n "$identity" && ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "Expected a signing identity fingerprint or no argument for a local build." >&2
    exit 1
fi

swift build -c release --arch arm64 --product CubeTerm
bin_dir="$(swift build -c release --arch arm64 --show-bin-path)"
sparkle=".build/artifacts/cubeterm/Sparkle"
stage="$(mktemp -d "$PWD/.build/CubeTerm-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/CubeTerm.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$app/Contents/Frameworks" dist

install -m 644 Info.plist "$app/Contents/Info.plist"
install -m 755 "$bin_dir/CubeTerm" "$app/Contents/MacOS/CubeTerm"
xcrun strip -S -x "$app/Contents/MacOS/CubeTerm"
ditto "$bin_dir/CubeTerm_CubeTerm.bundle" "$resources/CubeTerm_CubeTerm.bundle"
install -m 644 .build/checkouts/SwiftTerm/LICENSE "$resources/SwiftTerm-LICENSE.txt"
install -m 644 LICENSE "$resources/CubeTerm-LICENSE.txt"
install -m 644 "$sparkle/LICENSE" "$resources/Sparkle-LICENSE.txt"

# Give macOS the dark tile as the icon background so it doesn't add a second plate.
# The installer also uses the legacy .icns generated alongside the asset catalog.
icon="$(plutil -extract CFBundleIconName raw Info.plist)"
xcrun actool "$PWD/Packaging/$icon.icon" --compile "$resources" \
    --platform macosx --target-device mac --app-icon "$icon" \
    --minimum-deployment-target "$(plutil -extract LSMinimumSystemVersion raw Info.plist)" \
    --output-partial-info-plist "$stage/icon.plist" --output-format human-readable-text --warnings --notices
for key in CFBundleIconName CFBundleIconFile; do
    if [[ "$(plutil -extract "$key" raw "$stage/icon.plist")" != "$(plutil -extract "$key" raw Info.plist)" ]]; then
        echo "The compiled icon and Info.plist disagree on $key." >&2
        exit 1
    fi
done
test -s "$resources/Assets.car" && test -s "$resources/CubeTerm.icns" || {
    echo "The compiled app icon or installer icon is missing." >&2
    exit 1
}

# Validate the original arm64 slices before signing from the innermost helpers out.
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto --arch arm64 "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
codesign --verify --deep --strict "$framework"
if [[ -n "$identity" ]]; then
    sign=(codesign --force --sign "$identity" --options runtime --timestamp)
    helpers="$framework/Versions/B"
    "${sign[@]}" "$helpers/XPCServices/Installer.xpc"
    "${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
    "${sign[@]}" "$helpers/Autoupdate"
    "${sign[@]}" "$helpers/Updater.app"
    "${sign[@]}" "$framework"
    "${sign[@]}" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"
while IFS= read -r -d '' binary; do
    if file -b "$binary" | grep -q 'Mach-O'; then
        if [[ "$(lipo -archs "$binary")" != arm64 ]]; then
            echo "Unexpected architecture in $binary" >&2
            exit 1
        fi
        if [[ -n "$identity" ]]; then
            details="$(codesign --display --verbose=4 "$binary" 2>&1)"
            if [[ "$details" != *"Authority=Developer ID Application:"* ||
                  "$details" != *"Timestamp="* || "$details" != *"runtime)"* ]]; then
                echo "Missing Developer ID signature, timestamp or hardened runtime in $binary" >&2
                exit 1
            fi
        fi
    fi
done < <(find "$app" -type f -perm -111 -print0)

# Only replace the previous generated bundle once the new build passes verification.
if [[ -e dist/CubeTerm.app ]]; then mv dist/CubeTerm.app "$stage/previous.app"; fi
if ! mv "$app" dist/CubeTerm.app; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" dist/CubeTerm.app; fi
    exit 1
fi
echo "Built $PWD/dist/CubeTerm.app"
