#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="AniLibrix Native.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"
swiftc -swift-version 6 -target arm64-apple-macosx15.0 -O -whole-module-optimization Models.swift App.swift Player.swift Downloads.swift Transfer.swift -o "$app/Contents/MacOS/AniLibrixNative"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
