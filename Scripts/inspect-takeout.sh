#!/bin/bash
# The test app uses in-process event handlers and a disposable container.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Takeout.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
build=.work/QA/Layer.app
if [[ $# -gt 0 ]]; then build="$1"; fi
ditto "$build" "$app"
cp Tests/Fixtures/portrait.webp "$app/Contents/Resources/image.webp"
identifier=cn.chenstudio.Layer.takeoutqa
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
export NSUnbufferedIO=YES
export LAYER_QA_TOKEN="$(uuidgen)"
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=takeout "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/takeout.log"
grep -q '^QA finished' "$base/takeout.log"
grep -q '^QA takeout pair ' "$base/takeout.log"
root="$(sed -n 's/^QA results //p' "$base/takeout.log" | head -1)"
[[ "$root" = "$HOME/Library/Containers/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" ]]
cp "$root"/flow-*.png "$base/"
