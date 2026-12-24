#!/bin/bash
set -euo pipefail
destination="$HOME/Applications/Speedwidget Blood.app"
link="$HOME/.local/bin/speedwidget-blood"
if [[ -e "$destination" ]]; then
    actual=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)
    [[ "$actual" == io.github.allen-n.speedwidget-blood ]] || { echo "Refusing to remove an app with a different identity." >&2; exit 1; }
    if /usr/sbin/lsof -t "$destination/Contents/MacOS/speedwidget-blood" >/dev/null 2>&1; then
        echo "Turn Open at Login off and quit Speedwidget Blood before uninstalling." >&2
        exit 1
    fi
    rm -rf -- "$destination"
fi
if [[ -L "$link" && "$(readlink "$link")" == "$destination/Contents/MacOS/speedwidget-blood" ]]; then
    rm -- "$link"
fi
printf 'Removed Speedwidget Blood. History is preserved in:\n%s\nThe original speedwidget app is untouched.\n' "$HOME/Library/Application Support/speedwidget-blood"
