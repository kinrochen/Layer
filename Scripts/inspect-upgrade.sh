#!/bin/bash
# An older, instrumented build writes a disposable test library and exits
# abruptly. The new binary must read its original state in the same sandbox.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-settings.sh
legacy="${1:-}"
if [[ ! -d "$legacy/Contents" ]]; then
    echo "Usage: Scripts/inspect-upgrade.sh /path/to/earlier-debug/Layer.app" >&2
    exit 2
fi
current="${2:-$PWD/.work/QA/Layer.app}"
test "$(plutil -extract CFBundleShortVersionString raw "$current/Contents/Info.plist")" = "$release_version"
legacy_version="$(plutil -extract CFBundleShortVersionString raw "$legacy/Contents/Info.plist")"
case "$legacy_version" in
    1.0|1.1|1.2|1.3|1.3.1|1.3.2|1.3.3) ;;
    *) echo "Expected a 1.0 through 1.3.3 test application" >&2; exit 2 ;;
esac
for build in "$legacy" "$current"; do
    test "$(plutil -extract CFBundleIdentifier raw "$build/Contents/Info.plist")" = cn.chenstudio.Layer.qa
    codesign --verify --strict --deep "$build"
done
base="$(mktemp -d "$PWD/.work/QA/Upgrade.XXXXXXXX")"
token="$(uuidgen)"
echo "$base"
for stage in interrupt reopen; do
    app="$base/$stage/Layer.app"
    mkdir -p "$base/$stage"
    if [[ "$stage" == interrupt ]]; then ditto "$legacy" "$app"; else ditto "$current" "$app"; fi
    plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.upgradeqa" "$app/Contents/Info.plist"
    codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
    codesign --verify --deep --strict "$app"
    echo "QA $stage version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
    LAYER_QA_ROOT=container LAYER_QA_TOKEN="$token" LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
done
grep -q '^QA interrupted with pending data' "$base/interrupt.log"
grep -q '^QA relaunch passed saved=4' "$base/reopen.log"

if [[ "$legacy_version" == 1.3 || "$legacy_version" == 1.3.* ]]; then
    token="$(uuidgen)"
    for stage in workflow workflow-reopen; do
        app="$base/reopen/Layer.app"
        if [[ "$stage" == workflow ]]; then app="$base/interrupt/Layer.app"; fi
        echo "QA $stage version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
        LAYER_QA_ROOT=container LAYER_QA_TOKEN="$token" LAYER_QA_WORKLOAD="$stage" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/$stage.log"
        grep -q '^QA finished' "$base/$stage.log"
    done
    grep -q '^QA workflow upgrade passed' "$base/workflow-reopen.log"
fi
