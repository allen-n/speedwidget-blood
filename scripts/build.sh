#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v blood >/dev/null || { echo "Install the Blood CLI first: https://blood-lang.org" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || { echo "This app targets macOS." >&2; exit 1; }
mkdir -p build
blood pkg fetch
blood build --release speedwidget.main -o build/speedwidget-blood
app="build/Speedwidget Blood.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp build/speedwidget-blood "$app/Contents/MacOS/speedwidget-blood"
cp resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
/usr/bin/ditto resources/licenses "$app/Contents/Resources/licenses"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
printf '\nBuilt %s\nNo installation or login settings were changed.\n' "$PWD/$app"
