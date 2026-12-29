#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d /private/tmp/relay-build.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
dest="$PWD/Relay.app"
app="$work/Relay.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/Relay.iconset"
swift mac/Icon.swift mac/Artwork/Relay.png "$work/Relay.iconset"
/usr/bin/python3 mac/iconset.py "$work/Relay.iconset" "$app/Contents/Resources/Relay.icns"
cp guardian.py titles.py preview.py clients.py clients.json discovery.py history.py native.py opencode.py storage.py handoff.py desktop.py l10n.py en.json "$app/Contents/Resources/"
cp -R mac/Brands "$app/Contents/Resources/"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp mac/Info.plist "$app/Contents/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library -O mac/{Relay,Model,SessionTree,LibraryPreferences,Views,Language,Skills,Reader,Picker,ListKeys,Batch,Voice,Approvals,Settings,Guide,Tour}.swift -o "$app/Contents/MacOS/Relay"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ -e "$dest" ]; then
    [ ! -L "$dest" ] && [ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" = "local.rah.Relay" ] || exit 1
    mv "$dest" "$work/previous.app"
fi
mv "$app" "$dest" || { [ ! -d "$work/previous.app" ] || mv "$work/previous.app" "$dest"; exit 1; }
echo "$dest"
