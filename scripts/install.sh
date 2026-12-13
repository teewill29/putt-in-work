#!/bin/bash
# Installs Putt In Work on this Mac from a downloaded build.
#
#   bash scripts/install.sh                         # newest PuttInWork download in ~/Downloads
#   bash scripts/install.sh ~/Downloads/PuttInWork-build12.zip
#
# Accepts the zip from the Actions run, a zip inside a zip, or a folder Safari already unzipped.
set -euo pipefail

APP_NAME="Putt In Work.app"
PROC_NAME="Putt In Work"
DEST="/Applications/$APP_NAME"

die() { echo "Error: $*" >&2; exit 1; }

src="${1:-}"
if [ -z "$src" ]; then
    # shellcheck disable=SC2012  # our own file names, newest first
    src=$(ls -td "$HOME"/Downloads/PuttInWork* 2>/dev/null | head -1 || true)
    [ -n "$src" ] || die "no PuttInWork download in ~/Downloads. Pass the path: bash install.sh ~/Downloads/PuttInWork-buildN.zip"
fi
[ -e "$src" ] || die "not found: $src"
echo "Installing from: $src"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/in"

if [ -d "$src" ]; then
    ditto "$src" "$work/in/$(basename "$src")"
else
    ditto -x -k "$src" "$work/in" || die "couldn't unzip $src"
fi

find_app() { find "$work/in" -maxdepth 4 -type d -name "$APP_NAME" -prune -print | head -1; }

app=$(find_app)
round=0
while [ -z "$app" ] && [ $round -lt 3 ]; do
    round=$((round + 1))
    zips=$(find "$work/in" -maxdepth 4 -type f -name '*.zip')
    [ -n "$zips" ] || break
    while IFS= read -r z; do
        ditto -x -k "$z" "$(dirname "$z")" && rm -f "$z"
    done <<< "$zips"
    app=$(find_app)
done
[ -n "$app" ] || die "couldn't find \"$APP_NAME\" inside $src"

if pgrep -xq "$PROC_NAME"; then
    echo "Quitting the running copy..."
    osascript -e "tell application \"$PROC_NAME\" to quit" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do pgrep -xq "$PROC_NAME" || break; sleep 1; done
    pkill -x "$PROC_NAME" 2>/dev/null || true
fi

# Clear the "downloaded from the internet" flag so Gatekeeper doesn't block an unsigned app.
xattr -cr "$app"

if [ -e "$DEST" ]; then
    rm -rf "$DEST" || die "couldn't remove the old $DEST. Try: sudo bash $0 \"$src\""
fi
ditto "$app" "$DEST" || die "couldn't copy to /Applications. Try: sudo bash $0 \"$src\""
xattr -cr "$DEST"

codesign --verify "$DEST" 2>/dev/null || echo "Warning: signature check failed. The app may still open."

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$DEST/Contents/Info.plist" 2>/dev/null || echo "?")
sha=$(/usr/libexec/PlistBuddy -c "Print :PIWGitSHA" "$DEST/Contents/Info.plist" 2>/dev/null || echo "?")
echo "Installed $DEST (build $version, commit $sha). Launching..."
echo "If macOS asks for camera access, click Allow. It may ask again after each new build."
open "$DEST"
