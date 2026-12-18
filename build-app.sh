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
icons="$stage/CubeTerm.iconset"
mkdir -p "$app/Contents/MacOS" "$resources" "$app/Contents/Frameworks" "$icons" dist

install -m 644 Info.plist "$app/Contents/Info.plist"
install -m 755 "$bin_dir/CubeTerm" "$app/Contents/MacOS/CubeTerm"
xcrun strip -S -x "$app/Contents/MacOS/CubeTerm"
ditto "$bin_dir/CubeTerm_CubeTerm.bundle" "$resources/CubeTerm_CubeTerm.bundle"
install -m 644 .build/checkouts/SwiftTerm/LICENSE "$resources/SwiftTerm-LICENSE.txt"
install -m 644 LICENSE "$resources/CubeTerm-LICENSE.txt"
install -m 644 "$sparkle/LICENSE" "$resources/Sparkle-LICENSE.txt"

for size in 16 32 128 256 512; do
    base="$icons/icon_${size}x${size}"
    sips -s format png -z "$size" "$size" Packaging/CubeTerm.png --out "$base.png" >/dev/null
    double=$((size * 2))
    sips -s format png -z "$double" "$double" Packaging/CubeTerm.png --out "$base@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$resources/CubeTerm.icns"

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
