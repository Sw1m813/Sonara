#!/bin/bash
# Shared setup for local builds from a fresh checkout. No machine-wide changes.
set -euo pipefail
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
export FLUTTER_SUPPRESS_ANALYTICS=true COCOAPODS_DISABLE_STATS=true
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
tools_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ios_dir="$(cd "$tools_dir/.." && pwd)"
app_dir="$(cd "$ios_dir/.." && pwd)"
repo_dir="$(cd "$app_dir/../.." && pwd)"

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    for developer in "$(xcode-select -p)" /Applications/Xcode{,-beta}.app/Contents/Developer; do
        if [[ -d "$developer/Platforms/iPhoneOS.platform" ]]; then
            export DEVELOPER_DIR="$developer"
            break
        fi
    done
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    echo "Select a full Xcode installation with DEVELOPER_DIR." >&2
    exit 1
fi
for tool in flutter dart pod xcodebuild meson ninja pkg-config; do
    command -v "$tool" >/dev/null || { echo "Missing $tool. See ios/README.md." >&2; exit 1; }
done
workspace_key="$(printf %s "$app_dir" | /usr/bin/shasum -a 256 | cut -c 1-12)"
build_dir="${SONARA_BUILD:-$HOME/Library/Caches/com.Fclosesource.sonara/build-$workspace_key}"
out_dir="${SONARA_OUTPUT:-$repo_dir/outputs}"
mkdir -p "$build_dir" "$out_dir"
build_dir="$(cd "$build_dir" && pwd)"
out_dir="$(cd "$out_dir" && pwd)"
xcode_args=(-workspace Runner.xcworkspace -scheme Runner -jobs "${SONARA_JOBS:-4}")

prepare_ios() {
    cd "$app_dir"
    if [[ "${SONARA_OFFLINE:-0}" == "1" ]]; then
        flutter pub get --offline --enforce-lockfile
    else
        flutter pub get --enforce-lockfile
    fi
    # Flutter writes the URL into the client. Never supply a token or key.
    if [[ -n "${SONARA_MUSICKIT_DEVELOPER_URL:-}" ]]; then
        flutter build ios --config-only --release --no-pub --no-codesign \
            --dart-define="SONARA_MUSICKIT_DEVELOPER_URL=$SONARA_MUSICKIT_DEVELOPER_URL"
    else
        flutter build ios --config-only --release --no-pub --no-codesign
    fi
    cd "$ios_dir"
    pod install --deployment
}
