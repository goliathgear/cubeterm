#!/bin/bash
# Submit the signed disk image once. Keep the receipt so an interrupted wait is resumable.
set -euo pipefail
cd "$(dirname "$0")/.."
profile="${NOTARY_PROFILE:-CubeTerm}"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
bundle_id="$(plutil -extract CFBundleIdentifier raw Info.plist)"
dmg="dist/CubeTerm-$version-macOS-Apple-Silicon.dmg"
test -f "$dmg" || { echo "Build the signed image with bash Packaging/release.sh --sign first." >&2; exit 1; }
codesign --verify --strict "$dmg"
details="$(codesign -dvv "$dmg" 2>&1)"
if ! grep -Fxq "Identifier=$bundle_id.dmg" <<<"$details" ||
   ! grep -q '^Authority=Developer ID Application:' <<<"$details"; then
    echo "Refusing to submit an image without CubeTerm's Developer ID signature." >&2
    exit 1
fi

if ! xcrun stapler validate "$dmg" >/dev/null 2>&1; then
    digest="$(shasum -a 256 "$dmg" | awk '{print $1}')"
    state=".build/notary/$digest"
    mkdir -p "$state"
    if [[ ! -s "$state/submission.json" ]]; then
        xcrun notarytool submit "$dmg" --keychain-profile "$profile" --no-wait \
            --output-format json > "$state/upload.json"
        plutil -extract id raw "$state/upload.json" >/dev/null
        mv "$state/upload.json" "$state/submission.json"
    fi
    submission="$(plutil -extract id raw "$state/submission.json")"
    echo "Waiting for Apple notarization $submission"
    if ! xcrun notarytool wait "$submission" --keychain-profile "$profile" \
          --output-format json > "$state/result.json"; then
        echo "Checking submission status after wait stopped." >&2
        xcrun notarytool info "$submission" --keychain-profile "$profile" \
            --output-format json > "$state/result.json"
    fi
    status="$(plutil -extract status raw "$state/result.json")"
    echo "Apple notarization status: $status"
    if [[ "$status" != Accepted ]]; then
        if [[ "$status" != "In Progress" ]]; then
            xcrun notarytool log "$submission" --keychain-profile "$profile" "$state/log.json"
            echo "See $state/log.json for Apple's findings." >&2
        fi
        exit 1
    fi
    test "$digest" = "$(shasum -a 256 "$dmg" | awk '{print $1}')"
    xcrun stapler staple "$dmg"
fi

xcrun stapler validate "$dmg"
codesign --verify --strict "$dmg"
hdiutil verify "$dmg" -quiet
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
stage="$(mktemp -d "$PWD/.build/CubeTerm-verify.XXXXXX")"
mkdir "$stage/mount"
hdiutil attach -nobrowse -readonly -mountpoint "$stage/mount" "$dmg" -quiet
trap 'hdiutil detach "$stage/mount" -quiet && rmdir "$stage/mount" "$stage"' EXIT
app="$stage/mount/CubeTerm.app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose=2 "$app"
# A local developer build may have replaced dist/CubeTerm.app during the wait.
cmp "$app/Contents/Info.plist" Info.plist
hdiutil detach "$stage/mount" -quiet
trap - EXIT
rmdir "$stage/mount" "$stage"

# Signing the Sparkle feed must be the last step because stapling changes the DMG.
bash Packaging/sign-feed.sh
shasum -a 256 "$dmg"
