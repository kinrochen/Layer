#!/bin/bash
# Round-trip the local package and verify the contents of the recovered app.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-settings.sh
source Scripts/bundled-plugins.sh
mkdir -p .work
python3 Scripts/check-contrast.py
base="$(mktemp -d "$PWD/.work/Verify.XXXXXXXX")"
(cd "$release_dir" && shasum -a 256 -c SHA256SUMS)
(
    # Use a local mountpoint even if the checkout is on a removable volume.
    disk="$(mktemp -d /private/tmp/Layer-verify.XXXXXXXX)"
    mounted=false
    cleanup_disk() {
        if [[ "$mounted" == true ]]; then hdiutil detach -quiet "$disk/volume" || exit 1; fi
        rm -f "$disk/Layer-macOS.dmg"
        rmdir "$disk"
    }
    trap cleanup_disk EXIT
    cp "$release_dir/Layer-macOS.dmg" "$disk/Layer-macOS.dmg"
    hdiutil verify -quiet "$disk/Layer-macOS.dmg"
    hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$disk/volume" "$disk/Layer-macOS.dmg"
    mounted=true
    test "$(readlink "$disk/volume/Applications")" = /Applications
    test -d "$disk/volume/Layer.app"
    test ! -L "$disk/volume/Layer.app"
    cmp Scripts/Layer.dmg-layout "$disk/volume/.DS_Store"
    cmp Resources/Layer.icns "$disk/volume/.VolumeIcon.icns"
    codesign --verify --deep --strict --verbose=2 "$disk/volume/Layer.app"
    diff -r "$release_dir/Layer.app" "$disk/volume/Layer.app"
)
ditto -x -k "$release_dir/Layer-macOS.zip" "$base"
for app in "$release_dir/Layer.app" "$base/Layer.app"; do
    exe="$app/Contents/MacOS/Layer"
    info="$app/Contents/Info.plist"
    test -x "$exe"
    plutil -lint "$info"
    test "$(plutil -extract CFBundleIdentifier raw "$info")" = "cn.chenstudio.Layer"
    test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = "14.0"
    test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$release_version"
    test "$(plutil -extract CFBundleVersion raw "$info")" = "$release_build"
    test "$(plutil -extract LSUIElement raw "$info")" = "true"
    codesign --verify --deep --strict --verbose=2 "$app"
    codesign --display --verbose=3 "$app" 2> "$base/codesign.txt"
    grep -Eq '^CodeDirectory .*flags=.+runtime' "$base/codesign.txt"
    grep -qx 'Identifier=cn.chenstudio.Layer' "$base/codesign.txt"
    codesign -d --entitlements - --xml "$app" > "$base/actual.plist" 2> "$base/sign.log"
    plutil -convert json -o "$base/actual.json" "$base/actual.plist"
    plutil -convert json -o "$base/expected.json" Resources/Layer.entitlements
    python3 - "$base/expected.json" "$base/actual.json" <<'PY'
import json, sys
with open(sys.argv[1]) as a, open(sys.argv[2]) as b:
    if json.load(a) != json.load(b):
        sys.exit("Unexpected entitlements")
PY
    assets=(Layer.icns Guide.pdf Tide.png Ridge.png LayerPluginGuide.md)
    for asset in "${assets[@]}"; do cmp "$app/Contents/Resources/$asset" "Resources/$asset"; done
    test "$(find "$app/Contents/Resources" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" = "$((${#assets[@]} + ${#bundled_plugins[@]}))"
    test ! -e "$app/Contents/Resources/AspectRatio.layerplugin"
    for name in "${bundled_plugins[@]}"; do
        plugin="$app/Contents/Resources/$name.layerplugin"
        test "$(find "$plugin" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" = 4
        for part in manifest.json view.html style.css main.js; do
            cmp "$plugin/$part" "Plugins/$name.layerplugin/$part"
        done
    done
done
diff -r "$release_dir/Layer.app" "$base/Layer.app"
ditto -x -k "$release_dir/$train_archive" "$base/standalone"
diff -r "$base/Layer.app/Contents/Resources/NightTrain.layerplugin" "$base/standalone/NightTrain.layerplugin"
binary="$base/Layer.app/Contents/MacOS/Layer"
file "$binary" | grep 'arm64'
vtool -show-build "$binary" > "$base/build-version.txt"
grep -Eq 'minos +14\.0' "$base/build-version.txt"
# otool prints the executable path first. Only indented entries are dependencies.
otool -L "$binary" | awk '/^[[:space:]]/ {print}' > "$base/frameworks.txt"
test -s "$base/frameworks.txt"
if grep -E '/Users/|/opt/homebrew/|/Volumes/' "$base/frameworks.txt"; then
    echo "Unexpected local dynamic library" >&2; exit 1
fi
strings "$binary" > "$base/strings.txt"
if grep -E 'LAYER_QA_|LAYER_METRIC|QA interrupted|QA finished' "$base/strings.txt"; then
    echo "Test runner must not be shipped" >&2; exit 1
fi
python3 - "$binary" <<'PY'
import sys
from pathlib import Path
executable = Path(sys.argv[1]).read_bytes()
for value in ("演示模式", "石墨", "连续取用", "复制完整清单", "画幅换算", "example.layer.aspect-ratio", "PrivacyPanel", "setPrivacy", "privateMode", "LAYER_QA_TOKEN",
              "QA board focus:", "QA isolated developer guide", "QA cards independent relaunch", "QA search focus passed", "QA mouse status item toggle"):
    for encoding in ("utf-8", "utf-16le"):
        if value.encode(encoding) in executable:
            sys.exit("Unexpected retired control or inspection code present in release")
# Reject stale executables even when the Info.plist was replaced. Use long
# strings or type metadata. Swift may inline short labels in instructions.
for value in ("继续上次", "点按复制，按住拖出", "打开多选托盘", "查看关联续记", "整理暂存区", "复制搜索结果",
              "lastOpenedID", "回到上次的空间", "打开暂存区",
              "托盘回到屏边", "记住上次手动切换的模式。临时取用资料不会影响下次打开。",
              "项资料仅引用原件。请在 Finder 里另存这些文件。", "GlassRow",
              "FrostedPanel", "WindowBackdrop", "SettingsNavigation", "WebPageExcerpt",
              "boardInBackground", "recallBoard", "studio.chen.night-train", "studio.chen.teleprompter", "studio.chen.palette",
              "复制开发规范", "PluginRuntime", "PluginAccess.json", "cn.chenstudio.Layer.offline.v1",
              "LayerDesktopFrost", "WorkspaceBackground.png", "移除自定义图片", "EdgeHandleDrag",
              "EdgePositionEditor", "EdgeMapInput", "按住拖到任意位置，松开自动贴到最近的屏边。右键可调整唤起设置。", "把手位置与唤起…", "单击打开或收起，右键或按住 Control 点按查看菜单"):
    if not any(value.encode(encoding) in executable for encoding in ("utf-8", "utf-16le")):
        sys.exit("Missing expected release feature: " + value)
print("Merged workflow, tray, settings, direct handle and background markers present. Retired and inspection entry points absent.")
PY
echo "Release validated · Apple Silicon · macOS 14.0+ · sandbox · exact DMG and ZIP round trips"
