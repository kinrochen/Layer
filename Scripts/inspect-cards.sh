#!/bin/bash
# Reuse the synthetic portrait for both the WebP card and the offline HTML cover.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/Cards.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
ditto "${1:-.work/QA/Layer.app}" "$app"
cp Tests/Fixtures/portrait.webp "$app/Contents/Resources/image.webp"
cover="$(base64 < Tests/Fixtures/portrait.webp)"
cat > "$app/Contents/Resources/PRD-Layer.html" <<HTML
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>Layer 卡片预览测试</title></head>
<body>
<nav><p>目录</p></nav>
<main>
  <h1>Layer</h1>
  <h2>屏幕边缘的私人空间</h2>
  <p>把散落在不同应用里的资料放到同一张工作台。</p>
  <img alt="测试封面" src="data:image/webp;base64,$cover">
  <p>先让一张截图在两个应用间走通，再试试把文字拖回文档。</p>
</main>
</body>
</html>
HTML
identifier=cn.chenstudio.Layer.cardcheck
if [[ "${2:-}" == sdk ]]; then identifier=cn.chenstudio.Layer.cardcheck.sdk; fi
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
export NSUnbufferedIO=YES
export LAYER_QA_TOKEN="$(uuidgen)"
for stage in cards tray-reopen tray-last; do
    LAYER_QA_ROOT=container LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
    root="$(sed -n 's/^QA results //p' "$base/$stage.log" | head -1)"
    if [[ "$stage" != tray-last && "$root" == "$HOME/Library/Containers/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" ]]; then
        for shot in "$root"/[0-9][0-9]-*.png; do
            if [[ -f "$shot" ]]; then cp "$shot" "$base/"; fi
        done
    fi
    grep -q '^QA finished' "$base/$stage.log"
    if grep -q 'QA error' "$base/$stage.log"; then exit 1; fi
done
grep -q '^QA cards independent relaunch' "$base/tray-reopen.log"
grep -q '^QA cards follow last mode across process' "$base/tray-last.log"
