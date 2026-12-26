#!/bin/bash
# Assemble a native app and drag-to-install disk image with macOS tools.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-settings.sh
build_kind="${1:-release}"
case "$build_kind" in
    release) destination="$release_dir" ;;
    debug) destination="$PWD/.work/QA" ;;
    *) echo "use Scripts/package.sh [release|debug]" >&2; exit 2 ;;
esac
mkdir -p "$destination" .work
if [[ "${LAYER_USE_EXISTING_BUILD:-}" != 1 ]]; then
    Scripts/swift build -c "$build_kind" --product Layer
fi
bin=""
for path in ".build/out/Products/$(printf '%s' "$build_kind" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')/Layer" ".build/$build_kind/Layer"; do
    if [[ -x "$path" ]]; then bin="$path";break;fi
done
if [[ -z "$bin" ]]; then bin="$(Scripts/swift build -c "$build_kind" --show-bin-path)/Layer"; fi
test -x "$bin"
if [[ "${LAYER_USE_EXISTING_BUILD:-}" == 1 ]]; then
    changed="$(find Sources -name '*.swift' -newer "$bin" -print -quit)"
    if [[ -n "$changed" || Package.swift -nt "$bin" ]]; then
        echo "Sources changed since compilation. Rebuild Layer before packaging." >&2
        exit 1
    fi
fi
stage="$(mktemp -d "$destination/.build.XXXXXXXX")"
app="$stage/Layer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Layer.icns Resources/Tide.png Resources/Guide.pdf Resources/Ridge.png Resources/LayerPluginGuide.md "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/NightTrain.layerplugin"
for part in manifest.json view.html style.css main.js; do
    cp "Plugins/NightTrain.layerplugin/$part" "$app/Contents/Resources/NightTrain.layerplugin/$part"
done
install -m 755 "$bin" "$app/Contents/MacOS/Layer"
if [[ "$build_kind" == "release" ]]; then
    plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer" "$app/Contents/Info.plist"
    sign_args=(--force --sign "${SIGN_IDENTITY:--}" --options runtime --entitlements Resources/Layer.entitlements)
    if [[ "${SIGN_TIMESTAMP:-}" == 1 && "${SIGN_IDENTITY:--}" != - ]]; then sign_args+=(--timestamp); fi
    codesign "${sign_args[@]}" "$app"
else
    xcrun swift -module-cache-path "$PWD/.work/module-cache" Scripts/Artwork.swift "$app/Contents/Resources" --gallery
    plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.qa" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --verify --strict --verbose=2 "$app"
if [[ "$build_kind" == "release" ]]; then
    # Leave the last working build intact until the new packages are complete.
    Scripts/create-dmg.sh "$app" "$stage/Layer-macOS.dmg"
    ditto -c -k --keepParent "$app" "$stage/Layer-macOS.zip"
    (cd "$app/Contents/Resources" && /usr/bin/zip -Xq "$stage/$train_archive" NightTrain.layerplugin/{manifest.json,view.html,style.css,main.js})
    (cd "$stage" && shasum -a 256 Layer-macOS.dmg Layer-macOS.zip "$train_archive" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
fi
if [[ -e "$destination/Layer.app" ]]; then
    previous="$(mktemp -d "$PWD/.work/previous.XXXXXXXX")"
    mv "$destination/Layer.app" "$previous/Layer.app"
fi
mv "$app" "$destination/Layer.app"
if [[ "$build_kind" == "release" ]]; then
    mv "$stage"/Layer-macOS.{dmg,zip} "$stage/$train_archive" "$stage"/SHA256SUMS "$destination/"
fi
rmdir "$stage"
echo "$destination/Layer.app"
