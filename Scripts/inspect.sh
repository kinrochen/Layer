#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Run.XXXXXXXX")"
echo "$base"
app="${2:-.work/QA/Layer.app}"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = cn.chenstudio.Layer.qa
codesign --verify --deep --strict "$app"
LAYER_QA_ROOT="$base" LAYER_QA_WORKLOAD="${1:-all}" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/output.log"
test -f "$base/result.txt"
test ! -f "$base/error.txt"
