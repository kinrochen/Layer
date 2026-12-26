#!/bin/bash
# Wrap a signed Layer.app without modifying its bundle or installing it.
set -euo pipefail
app="${1:?Expected a Layer.app path}"
image="${2:?Expected the output .dmg path}"
[[ -d "$app" && ! -L "$app" && "$image" == *.dmg ]]
codesign --verify --deep --strict "$app"

work="$(mktemp -d "${TMPDIR:-/tmp}/Layer-image.XXXXXXXX")"
stage="$work/volume"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then
        hdiutil detach -quiet "$stage" || return 1
    fi
    rm -f "$work/install.dmg"
    rmdir "$work" 2>/dev/null || true
}
trap cleanup EXIT
# Size the temporary writable HFS+ volume for the app, icon and filesystem.
app_kb="$(du -sk "$app" | awk '{print $1}')"
hdiutil create -quiet -size "$((app_kb / 1024 + 33))m" -volname Layer -fs HFS+ "$work/install.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$stage" "$work/install.dmg"
mounted=true
ditto "$app" "$stage/Layer.app"
ln -s /Applications "$stage/Applications"
# Finder icon view, 540 x 280, Layer on the left and Applications on the right.
# The template contains just the window settings and two icon positions, so
# the GitHub runner needs neither Finder automation nor a GUI session.
cp "$(dirname "$0")/Layer.dmg-layout" "$stage/.DS_Store"
cp "$app/Contents/Resources/Layer.icns" "$stage/.VolumeIcon.icns"
# Set the custom-icon flag on the empty volume's FinderInfo record.
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$stage"
hdiutil detach -quiet "$stage"
mounted=false
hdiutil convert -quiet -format UDZO "$work/install.dmg" -o "$image"
if [[ "${SIGN_IDENTITY:--}" != - ]]; then
    codesign --sign "$SIGN_IDENTITY" --timestamp --identifier cn.chenstudio.Layer.dmg "$image"
    codesign --verify --strict "$image"
fi
