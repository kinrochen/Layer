#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$(mktemp -d "$PWD/.work/QA/Exchange.XXXXXXXX")"
echo "$base"
xcrun --sdk macosx swiftc -parse-as-library -module-cache-path "$PWD/.work/module-cache" -target "$(uname -m)-apple-macosx14.0" Scripts/ExchangeProbe.swift -o "$base/Probe"
for name in Writer Layer Reader; do
    app="$base/$name.app"
    ditto .work/QA/Layer.app "$app"
    plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.transfer.$name" "$app/Contents/Info.plist"
    if [[ "$name" != "Layer" ]]; then install -m 755 "$base/Probe" "$app/Contents/MacOS/Layer"; fi
    codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
    codesign --verify --deep --strict "$app"
done
export LAYER_QA_TOKEN="$(uuidgen)"
export LAYER_QA_ROOT=container
cleanup_probe() { "$base/Writer.app/Contents/MacOS/Layer" clear || true; }
trap cleanup_probe EXIT
"$base/Writer.app/Contents/MacOS/Layer" write
LAYER_QA_WORKLOAD=exchange "$base/Layer.app/Contents/MacOS/Layer" 2>&1 | tee "$base/layer.log"
grep -q '^QA external representations produced' "$base/layer.log"
"$base/Reader.app/Contents/MacOS/Layer" read | tee "$base/reader.log"
LAYER_QA_WORKLOAD=persisted "$base/Layer.app/Contents/MacOS/Layer" 2>&1 | tee "$base/persisted.log"
grep -q '^QA external bookmark reopened' "$base/persisted.log"
echo "QA independent send / receive / relaunch passed"
