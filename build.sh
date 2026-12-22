#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/浮笺.app"
if [[ "${1:-}" == --test ]]; then app="build/Tests/FloatingNoteTests.app"; fi
bin="$app/Contents/MacOS/FloatingNote"
mkdir -p "$app/Contents/MacOS"
[[ -d node_modules ]] || npm ci --no-fund --no-audit
node Scripts/bundle.mjs "$app/Contents/Resources"
cp Native/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
if [[ "${1:-}" == --test ]]; then
  plutil -replace CFBundleIdentifier -string io.github.sent-ant.SideNoteTests "$app/Contents/Info.plist"
fi
if [[ -f Scripts/Icon.swift ]]; then
  if [[ ! -f build/AppIcon.icns || Scripts/Icon.swift -nt build/AppIcon.icns ]]; then
    swift Scripts/Icon.swift
    iconutil --convert icns build/AppIcon.iconset --output build/AppIcon.icns
  fi
  cp build/AppIcon.icns "$app/Contents/Resources"
fi
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx13.3")
if [[ "${1:-}" == --test ]]; then
  flags+=(-D INTEGRATION Tests/Integration.swift)
else
  flags+=(-O)
fi
swiftc "${flags[@]}" Native/*.swift -o "$bin"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == --test ]]; then
  "$bin" --self-test
else
  echo "$PWD/$app"
fi
