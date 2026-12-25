#!/bin/bash
# Prepare two independent sandboxed apps for hands-on testing. No GUI startup.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-settings.sh
codesign --verify --strict --deep "$release_dir/Layer.app"
mkdir -p .work/QA .work/module-cache
base="$(mktemp -d "$PWD/.work/QA/HandsOn.XXXXXXXX")"
app="$base/Layer.app"
partner="$base/拖放验证.app"
ditto "$release_dir/Layer.app" "$app"
plutil -replace CFBundleIdentifier -string cn.chenstudio.Layer.handsOn "$app/Contents/Info.plist"
mkdir -p "$partner/Contents/MacOS" "$partner/Contents/Resources"
xcrun --sdk macosx swiftc -module-cache-path "$PWD/.work/module-cache" -target "$(uname -m)-apple-macosx14.0" Scripts/DragPartner.swift -o "$partner/Contents/MacOS/LayerPartner"
cp Resources/Tide.png "$partner/Contents/Resources/海面余晖.png"
cp Resources/Guide.pdf "$partner/Contents/Resources/放映手册.pdf"
info="$partner/Contents/Info.plist"
plutil -create xml1 "$info"
plutil -insert CFBundleExecutable -string LayerPartner "$info"
plutil -insert CFBundleIdentifier -string cn.chenstudio.Layer.dragtest "$info"
plutil -insert CFBundleName -string "拖放验证" "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert LSMinimumSystemVersion -string 14.0 "$info"
for build in "$app" "$partner"; do
    codesign --force --sign - --options runtime --entitlements Resources/Layer.entitlements "$build"
    codesign --verify --deep --strict "$build"
done
echo "$base"
