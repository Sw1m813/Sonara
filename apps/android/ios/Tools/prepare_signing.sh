#!/bin/bash
# This also runs as the top-level launcher in the iPad handoff archive.
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -f apps/android/ios/Tools/build.sh && -f ./common.sh ]]; then
    cd ../../../..
fi
case "${1:-}" in
    ""|--prepare-only) ;;
    *) echo "Usage: bash $0 [--prepare-only]" >&2; exit 2 ;;
esac
unset SONARA_MUSICKIT_DEVELOPER_URL
bash apps/android/ios/Tools/build.sh prepare
echo "Sonara-Device · Release · com.Fclosesource.sonara"
echo "请在 Runner 的 Signing & Capabilities 中选择已注册此标识的团队。"
if [[ "${1:-}" != --prepare-only ]]; then
    /usr/bin/open apps/android/ios/Runner.xcworkspace
fi
