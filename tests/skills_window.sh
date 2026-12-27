#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /private/tmp/relay-ui.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
app="$work/SkillsTest.app/Contents"
mkdir -p "$app/MacOS"
cp -R Relay.app/Contents/Resources "$app/"
cp mac/Info.plist "$app/"
plutil -replace CFBundleIdentifier -string local.rah.Relay.SkillsTest "$app/Info.plist"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library mac/{Model,SessionTree,LibraryPreferences,Views,Language,Skills,Reader,Picker,ListKeys,Batch,Voice,Tour,Approvals}.swift tests/SkillsWindow.swift -o "$app/MacOS/Relay"
codesign --force --sign - "$work/SkillsTest.app"
out="$(mktemp -d /private/tmp/relay-shots.XXXXXXXX)"
echo "$out"
"$app/MacOS/Relay" "$out" --demo --synced-only
"$app/MacOS/Relay" "$out" --demo
