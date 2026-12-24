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
# Stage beside the destination so bundle replacement uses same-volume renames.
staging=$(mktemp -d "$applications/.speedwidget-blood-install.XXXXXX")
staged="$staging/Speedwidget Blood.app"
backup="$staging/previous.app"
cleanup() {
    local status=$?
    trap - EXIT
    if [[ -e "$backup" || -L "$backup" ]]; then
        if [[ ! -e "$destination" && ! -L "$destination" ]]; then
            mv -- "$backup" "$destination" || true
        fi
        # Never delete the only remaining old bundle if rollback failed.
        if [[ -e "$backup" || -L "$backup" ]]; then
            printf 'Previous installation preserved at: %s\n' "$backup" >&2
        fi
    fi
    rm -rf -- "$staged"
    if [[ ! -e "$backup" && ! -L "$backup" ]]; then
        rmdir -- "$staging"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
/usr/bin/ditto "build/Speedwidget Blood.app" "$staged"
if [[ -e "$destination" ]]; then
    mv -- "$destination" "$backup"
fi
mv -- "$staged" "$destination"
rm -rf -- "$backup"
if [[ ! -L "$link" ]]; then
    ln -s "$target" "$link"
fi
printf 'Installed %s\nCLI: %s\nOpen at Login stays unchanged; configure it in the popover.\n' "$destination" "$link"
/usr/bin/open "$destination"
