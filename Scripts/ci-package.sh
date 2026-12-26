#!/bin/bash
# Build on a disposable Apple Silicon runner. Only the release environment supplies credentials.
set +x
set -euo pipefail
cd "$(dirname "$0")/.."
unset SIGN_IDENTITY SIGN_TIMESTAMP LAYER_USE_EXISTING_BUILD
credentials=(MAC_CERTIFICATE_P12_BASE64 MAC_CERTIFICATE_PASSWORD APPLE_API_KEY_P8_BASE64 APPLE_API_KEY_ID APPLE_API_ISSUER_ID)
provided=0
for key in "${credentials[@]}"; do
    if [[ -n "${!key:-}" ]]; then
        export -n "$key"
        provided=$((provided + 1))
    fi
done
if ((provided != 0 && provided != ${#credentials[@]})); then
    echo "Apple signing credentials are incomplete. Refusing to fall back to ad hoc signing." >&2
    exit 1
fi
[[ "$(uname -m)" == arm64 ]] || { echo "Layer requires an Apple Silicon runner." >&2; exit 1; }
source Scripts/release-settings.sh

notarized=false
if ((provided == 0)); then
    echo "::warning::Building with an ad hoc signature, without Apple notarization."
    Scripts/package.sh release
else
    # Compile before unlocking the signing key. Keep credentials out of the build environment.
    Scripts/swift build -c release --product Layer
    private="$(mktemp -d "${RUNNER_TEMP:?}/layer-sign.XXXXXXXX")"
    keychain="$private/Layer.keychain-db"
    cleanup() {
        security delete-keychain "$keychain" >/dev/null 2>&1 || true
        rm -f "$private/certificate.p12" "$private/key.p8" "$private/result.json" "$private"/Layer-macOS.{zip,dmg}
        rmdir "$private" 2>/dev/null || true
    }
    trap cleanup EXIT
    printf '%s' "$MAC_CERTIFICATE_P12_BASE64" | base64 -D > "$private/certificate.p12"
    printf '%s' "$APPLE_API_KEY_P8_BASE64" | base64 -D > "$private/key.p8"
    password="$(openssl rand -hex 32)"
    search=("$keychain")
    while IFS= read -r path; do
        [[ -z "$path" ]] || search+=("$path")
    done < <(security list-keychains -d user | sed 's/^[[:space:]]*"//;s/"[[:space:]]*$//')
    security create-keychain -p "$password" "$keychain"
    security unlock-keychain -p "$password" "$keychain"
    security import "$private/certificate.p12" -k "$keychain" -P "$MAC_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
    security list-keychains -d user -s "${search[@]}"
    identity="$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application: / {print $2}')"
    [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "Expected one Developer ID Application identity." >&2; exit 1; }
    SIGN_IDENTITY="$identity" SIGN_TIMESTAMP=1 LAYER_USE_EXISTING_BUILD=1 Scripts/package.sh release
    security lock-keychain "$keychain"
    notarize() {
        xcrun notarytool submit "$1" --wait --output-format json \
            --key "$private/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" > "$private/result.json"
        if [[ "$(plutil -extract status raw "$private/result.json")" != Accepted ]]; then
            echo "Notarization failed. Submission: $(plutil -extract id raw "$private/result.json")" >&2
            exit 1
        fi
        xcrun stapler staple "$2"
        xcrun stapler validate "$2"
    }
    # Both archives must contain the same stapled app. Sign and notarize the
    # final disk image separately, then hash the exact bytes users download.
    notarize "$release_dir/Layer-macOS.zip" "$release_dir/Layer.app"
    ditto -c -k --keepParent "$release_dir/Layer.app" "$private/Layer-macOS.zip"
    security unlock-keychain -p "$password" "$keychain"
    SIGN_IDENTITY="$identity" Scripts/create-dmg.sh "$release_dir/Layer.app" "$private/Layer-macOS.dmg"
    security lock-keychain "$keychain"
    notarize "$private/Layer-macOS.dmg" "$private/Layer-macOS.dmg"
    codesign --verify --strict "$private/Layer-macOS.dmg"
    mv "$private"/Layer-macOS.{zip,dmg} "$release_dir/"
    (cd "$release_dir" && shasum -a 256 Layer-macOS.dmg Layer-macOS.zip "$train_archive" > SHA256SUMS)
    notarized=true
fi
Scripts/verify.sh
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "notarized=$notarized" >> "$GITHUB_OUTPUT"; fi
