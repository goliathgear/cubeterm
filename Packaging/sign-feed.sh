#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools=.build/artifacts/cubeterm/Sparkle/bin
info=Info.plist
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
account="$(plutil -extract CFBundleIdentifier raw "$info")"
name="CubeTerm-$version-macOS-Apple-Silicon.dmg"
prefix="https://github.com/goliathgear/cubeterm/releases/download/v$version/"
test -s "dist/$name" || { echo "Run bash Packaging/release.sh --notarize first." >&2; exit 1; }
# A ticket must be attached before computing the final file length and signature.
xcrun stapler validate "dist/$name"
codesign --verify --strict "dist/$name"
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$info")" ]]; then
    echo "This Mac needs the original CubeTerm update-signing key in Keychain." >&2
    exit 1
fi

# Build a single-release feed in isolation. Do not prune older releases in dist.
stage="$(mktemp -d "$PWD/.build/CubeTerm-feed.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cp "dist/$name" "$stage/$name"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "$prefix" "$stage"
feed="$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feed"
signature="$(python3 - "$feed" "$name" "$info" "$prefix" <<'PY'
from pathlib import Path
import plistlib, sys, xml.etree.ElementTree as ET

xml, name, info, prefix = sys.argv[1:]
app = plistlib.loads(Path(info).read_bytes())
channel = ET.parse(xml).find("channel")
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
item = channel.find("item")
enclosure = item.find("enclosure")
if (channel.findtext(ns + "bundleIdentifier") != app["CFBundleIdentifier"]
    or item.findtext(ns + "version") != app["CFBundleVersion"]
    or item.findtext(ns + "shortVersionString") != app["CFBundleShortVersionString"]
    or enclosure.get("url") != prefix + name
    or int(enclosure.get("length")) != (Path("dist") / name).stat().st_size):
    sys.exit("Generated feed does not match this release")
print(enclosure.attrib[ns + "edSignature"])
PY
)"
"$tools/sign_update" --account "$account" --verify "dist/$name" "$signature"
mv "$feed" dist/appcast.xml
echo "Verified dist/appcast.xml and dist/$name"
