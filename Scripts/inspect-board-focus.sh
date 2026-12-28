#!/bin/bash
# Use two temporary sandboxed applications, without registering a global shortcut.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/QA .work/module-cache
base="$(mktemp -d "$PWD/.work/QA/BoardFocus.XXXXXXXX")"
echo "$base"
app="$base/Layer.app"
partner="$base/Partner.app"
export LAYER_QA_TOKEN="$(uuidgen)"
for bundle in "$app" "$partner"; do
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
    cp Resources/Info.plist "$bundle/Contents/Info.plist"
done
install -m 755 .build/debug/Layer "$app/Contents/MacOS/Layer"
strings "$app/Contents/MacOS/Layer" > "$base/strings.txt"
grep -q 'LAYER_QA_PARTNER' "$base/strings.txt"
cp Resources/{Layer.icns,Guide.pdf,Ridge.png,Tide.png} "$app/Contents/Resources/"
identifier="cn.chenstudio.Layer.focusqa.$LAYER_QA_TOKEN"
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
info="$partner/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.partner.$LAYER_QA_TOKEN" "$info"
plutil -replace CFBundleExecutable -string Partner "$info"
plutil -replace CFBundleName -string Partner "$info"
plutil -replace CFBundleDisplayName -string Partner "$info"
plutil -replace LSUIElement -bool false "$info"
peerBin="$PWD/.work/QA/FocusPartner"
if [[ ! -x "$peerBin" || Scripts/DragPartner.swift -nt "$peerBin" ]]; then
    xcrun --sdk macosx swiftc -module-cache-path "$PWD/.work/module-cache" -target "$(uname -m)-apple-macosx14.0" \
        Scripts/DragPartner.swift -o "$base/Partner"
    mv "$base/Partner" "$peerBin"
fi
install -m 755 "$peerBin" "$partner/Contents/MacOS/Partner"
for bundle in "$app" "$partner"; do
    codesign --force --sign - --options runtime --entitlements Resources/Layer.entitlements "$bundle"
    codesign --verify --deep --strict "$bundle"
done
touch "$base/partner.log"
"$partner/Contents/MacOS/Partner" > "$base/partner.log" 2>&1 &
peer=$!
trap 'kill "$peer" 2>/dev/null || true' EXIT
for ((i=0; i<120; i++)); do
    if grep -q '^screen ' "$base/partner.log"; then break; fi
    sleep 0.1
done
grep '^screen ' "$base/partner.log"
export LAYER_QA_DESTINATION="$(awk '/^screen /{print $NF}' "$base/partner.log")"
unset LAYER_QA_LIVE LAYER_QA_CLIPBOARD_ONLY
if [[ "${1:-}" == clipboard ]]; then export LAYER_QA_CLIPBOARD_ONLY=1; fi
NSUnbufferedIO=YES LAYER_QA_PARTNER="$peer" LAYER_QA_ROOT=container LAYER_QA_WORKLOAD=board-focus \
    "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/board-focus.log"
grep -q "^QA results .*/$identifier/Data/tmp/Layer-Tests-$LAYER_QA_TOKEN" "$base/board-focus.log"
grep -q '^QA clipboard history panel .*passed$' "$base/board-focus.log"
if [[ "${1:-}" != clipboard ]]; then
    test "$(grep -c '^QA board focus: .*passed$' "$base/board-focus.log")" -eq 4
fi
grep -q '^QA finished' "$base/board-focus.log"
