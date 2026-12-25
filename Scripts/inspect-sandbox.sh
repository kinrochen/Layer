#!/bin/bash
# Sign the test runner with exactly the production entitlements and a distinct container identifier.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$(mktemp -d "$PWD/.work/QA/Sandbox.XXXXXXXX")"
app="$base/Layer.app"
ditto .work/QA/Layer.app "$app"
plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.sandboxqa" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
echo "$base"
LAYER_QA_ROOT=container "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/output.log"
grep -q '^QA finished' "$base/output.log"
if grep -q 'QA error' "$base/output.log"; then exit 1; fi
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=studio "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/studio.log"
grep -q '^QA finished' "$base/studio.log"
if grep -q 'QA error' "$base/studio.log"; then exit 1; fi
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=workflow "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/workflow.log"
grep -q '^QA finished' "$base/workflow.log"
if grep -q 'QA error' "$base/workflow.log"; then exit 1; fi
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=search-editing "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/search-editing.log"
grep -q '^QA search focus passed' "$base/search-editing.log"
grep -q '^QA finished' "$base/search-editing.log"
token="$(uuidgen)"
for stage in interrupt reopen; do
    LAYER_QA_ROOT=container LAYER_QA_TOKEN="$token" LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
done
grep -q '^QA interrupted with pending data' "$base/interrupt.log"
grep -q '^QA relaunch passed' "$base/reopen.log"
