#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
applications="$HOME/Applications"
destination="$applications/Speedwidget Blood.app"
identity="io.github.allen-n.speedwidget-blood"
mkdir -p "$applications" "$HOME/.local/bin"
if [[ -e "$destination" ]]; then
    actual=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)
    [[ "$actual" == "$identity" ]] || { echo "Refusing to replace an app with a different identity: $destination" >&2; exit 1; }
    if /usr/sbin/lsof -t "$destination/Contents/MacOS/speedwidget-blood" >/dev/null 2>&1; then
        echo "Quit Speedwidget Blood before updating it." >&2
        exit 1
    fi
fi
link="$HOME/.local/bin/speedwidget-blood"
target="$destination/Contents/MacOS/speedwidget-blood"
if [[ -L "$link" ]]; then
    [[ "$(readlink "$link")" == "$target" ]] || { echo "Refusing to replace a symlink owned by another installation: $link" >&2; exit 1; }
elif [[ -e "$link" ]]; then
    echo "Refusing to overwrite an existing path: $link" >&2
    exit 1
fi
/usr/bin/ditto "build/Speedwidget Blood.app" "$destination"
if [[ ! -L "$link" ]]; then
    ln -s "$target" "$link"
fi
printf 'Installed %s\nCLI: %s\nOpen at Login stays unchanged; configure it in the popover.\n' "$destination" "$link"
/usr/bin/open "$destination"
