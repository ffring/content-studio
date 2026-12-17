#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p native/.build
product="$PWD/native/.build/Контент.app"
bundle="$product/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
swiftc -O -whole-module-optimization -target arm64-apple-macos14.0 -swift-version 5 native/Sources/*.swift -o "$bundle/MacOS/ContentStudio"
cp native/Info.plist "$bundle/Info.plist"
plutil -lint "$bundle/Info.plist"
printf '%s\n' "${CONTENT_ROOT:-$PWD}" >"$bundle/Resources/Source.txt"
swift native/Art/Icon.swift "$PWD/native/.build/Studio.iconset"
iconutil -c icns native/.build/Studio.iconset -o "$bundle/Resources/Studio.icns"
codesign -s - --force --identifier local.ffring.content-studio "$product"
codesign --verify --deep --strict "$product"
if [[ "${1:-}" = "--install" ]];then
    mkdir -p "$HOME/Applications"
    dest="$HOME/Applications/Контент.app"
    if [[ -e "$dest" ]];then
        test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" = "local.ffring.content-studio"
        mv "$dest" "$PWD/native/.build/previous-$(date +%Y%m%d%H%M%S)-$$.app"
    fi
    ditto "$product" "$dest"
    codesign --verify --deep --strict "$dest"
    echo "$dest"
else
    echo "$product"
fi
