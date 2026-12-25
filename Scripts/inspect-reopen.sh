#!/bin/bash
# Exercise a new library across four real launches with one isolated preferences domain.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Restore.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
source_app="${1:-.work/QA/Layer.app}"
test "$(plutil -extract CFBundleIdentifier raw "$source_app/Contents/Info.plist")" = cn.chenstudio.Layer.qa
ditto "$source_app" "$app"
identifier=cn.chenstudio.Layer.reopenqa
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
export NSUnbufferedIO=YES
export LAYER_QA_TOKEN="$(uuidgen)"
for stage in folder-choose folder-board folder-tray folder-inbox; do
    LAYER_QA_ROOT=container LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
    grep -q '^QA folder .*passed' "$base/$stage.log"
    grep -q '^QA finished' "$base/$stage.log"
done
root="$(sed -n 's/^QA results //p' "$base/folder-choose.log" | head -1)"
[[ "$root" = "$HOME/Library/Containers/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" ]]
cp "$root"/3[1-4]-*.png "$base/"
