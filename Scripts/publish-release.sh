#!/bin/bash
# Only the protected job gets a write token, and only after owner approval.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$GITHUB_REPOSITORY" == kinrochen/Layer && "$GITHUB_REF" == refs/heads/main ]]
[[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_ACTOR" == kinrochen ]]
[[ "$GITHUB_TRIGGERING_ACTOR" == kinrochen && "$PUBLISH" == true ]]
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]
source Scripts/release-settings.sh
[[ "$VERSION" == "$release_version" ]]
tag="v$release_version"
api="repos/$GITHUB_REPOSITORY"
# Fail closed even if the approval rule was removed or bypassed on GitHub.
gh api "$api/actions/runs/$GITHUB_RUN_ID/approvals" |
    jq -e 'any(.[]; .user.id == 45138415 and .state == "approved" and any(.environments[]; .name == "release"))' >/dev/null ||
    { echo "Missing release approval from kinrochen." >&2; exit 1; }
[[ "$(gh api "$api/git/ref/heads/main" --jq .object.sha)" == "$GITHUB_SHA" ]] ||
    { echo "main changed. Review the new commit in a fresh run." >&2; exit 1; }
gh api "$api/git/matching-refs/tags/v" |
    jq -e --arg ref "refs/tags/$tag" 'all(.[]; .ref != $ref)' >/dev/null ||
    { echo "Cannot verify tag availability." >&2; exit 1; }
notes="$RUNNER_TEMP/release-notes.md"
python3 Scripts/release-plan.py plan "$VERSION" > "$notes"
{
    echo
    echo "### 安装"
    echo
    echo '打开 `Layer-macOS.dmg`，将 Layer 拖到右侧的「应用程序」文件夹。已内置夜班列车插件。'
    echo
    case "$NOTARIZED" in
        true) echo '已使用 Developer ID 签名并通过 Apple 公证。' ;;
        false) echo '**此版本使用临时签名，未通过 Apple 公证，macOS 可能阻止打开。**' ;;
        *) echo "Unknown signing result" >&2; exit 1 ;;
    esac
    echo "<!-- layer-notarized:$NOTARIZED -->"
    echo
    echo '安装包 SHA-256'
    echo
    echo '~~~text'
    grep '  Layer-macOS\.dmg$' "$release_dir/SHA256SUMS"
    echo '~~~'
} >> "$notes"
(cd "$release_dir" && shasum -a 256 -c SHA256SUMS)
# gh uploads to a draft first. Publishing creates the tag at the reviewed SHA.
gh release create "$tag" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
    --title "Layer $release_version" --notes-file "$notes" --latest \
    "$release_dir/Layer-macOS.dmg" "$release_dir/Layer-macOS.zip" "$release_dir/$train_archive" "$release_dir/SHA256SUMS"
[[ "$(gh api "$api/git/ref/tags/$tag" --jq .object.sha)" == "$GITHUB_SHA" ]]
