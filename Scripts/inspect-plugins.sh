#!/bin/bash
# Isolated QA build only. Never opens the user's Layer library or plugin directory.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Plugins.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
case "${1:-}" in
    template) ;;
    ""|night-train)
        train="$app/Contents/Resources/NightTrain.layerplugin"
        mkdir -p "$train"
        cp Resources/LayerPluginGuide.md "$app/Contents/Resources/"
        for part in manifest.json view.html style.css main.js; do
            cp "Plugins/NightTrain.layerplugin/$part" "$train/"
        done
        ;;
    *) echo "Use Scripts/inspect-plugins.sh [night-train|template]" >&2; exit 2 ;;
esac
bin=".build/debug/Layer"
if [[ ! -x "$bin" ]] || [[ -n "$(find Sources -name '*.swift' -newer "$bin" -print -quit)" ]]; then
    echo "Run Scripts/swift build -c debug --product Layer first." >&2
    exit 1
fi
identifier=cn.chenstudio.Layer.pluginqa
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Layer.icns Resources/Tide.png Resources/Guide.pdf Resources/Ridge.png "$app/Contents/Resources/"
if [[ "${1:-}" = template ]]; then
    mkdir -p "$app/Contents/Resources/AspectRatio.layerplugin"
    for part in manifest.json view.html style.css main.js; do
        cp "PluginKit/templates/AspectRatio.layerplugin/$part" "$app/Contents/Resources/AspectRatio.layerplugin/$part"
    done
fi
install -m 755 "$bin" "$app/Contents/MacOS/Layer"
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
export NSUnbufferedIO=YES
export LAYER_QA_TOKEN="$(uuidgen)"
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=plugins "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/output.log"
grep -q '^QA plugins passed' "$base/output.log"
grep -q '^QA finished' "$base/output.log"
root="$(sed -n 's/^QA results //p' "$base/output.log" | head -1)"
[[ "$root" = "$HOME/Library/Containers/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" ]]
cp "$root"/plugin-*.png "$base/"
if [[ -n "${train:-}" ]]; then
    cmp "$root/plugin-clipboard.md" Resources/LayerPluginGuide.md
    cp "$root/plugin-clipboard.md" "$base/"
fi
