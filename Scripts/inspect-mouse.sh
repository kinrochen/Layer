#!/bin/bash
# The test app uses in-process event handlers and a disposable container.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Mouse.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
build=.work/QA/Layer.app
if [[ $# -gt 0 ]]; then build="$1"; fi
ditto "$build" "$app"
identifier=cn.chenstudio.Layer.mousecheck
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
export NSUnbufferedIO=YES
export LAYER_QA_TOKEN="$(uuidgen)"
for stage in mouse mouse-reopen; do
    LAYER_QA_ROOT=container LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
    grep -q '^QA finished' "$base/$stage.log"
    if grep -q 'QA error' "$base/$stage.log"; then exit 1; fi
done
grep -q '^QA mouse direct handle' "$base/mouse.log"
grep -q '^QA mouse status item toggle' "$base/mouse.log"
grep -q '^QA mouse second process restored' "$base/mouse-reopen.log"
root="$(sed -n 's/^QA results //p' "$base/mouse.log" | head -1)"
if [[ "$root" = "$HOME/Library/Containers/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" ]]; then
    cp "$root"/2[12]-position-*.png "$base/"
fi
