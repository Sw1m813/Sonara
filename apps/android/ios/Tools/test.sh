#!/bin/bash
# Test only the QA bundle on a specified, already booted iPhone or iPad simulator.
source "$(dirname "$0")/common.sh"
sim="${1:-${SIM_ID:-}}"
if [[ -z "$sim" ]]; then
    echo "Usage: $0 <booted iPhone or iPad simulator UDID>" >&2
    exit 2
fi
model="$(xcrun simctl list devices booted -j | /usr/bin/python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
model = next((d["deviceTypeIdentifier"] for d in devices if d["udid"] == sys.argv[1]), "")
if not any(family in model for family in ("iPhone", "iPad")):
    raise SystemExit("Boot the specified iPhone or iPad simulator first.")
print(model)
' "$sim")"

prepare_ios
cd "$app_dir"
flutter analyze --no-pub
(
    # Keep Dart's native-asset SDK probes on the same Xcode as the app.
    DERIVED_FILE_DIR="$build_dir/Quality"
    source "$ios_dir/Flutter/toolchain.sh"
    flutter test --no-pub --reporter expanded
)
cd "$ios_dir"

qa_id=com.Fclosesource.sonara.qa
qa_dir="$build_dir/Quality"
run_args=("${xcode_args[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$sim"
    -derivedDataPath "$qa_dir" -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1
    ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES SONARA_BUNDLE_ID="$qa_id" "SONARA_DISPLAY_NAME=Sonara QA")
xcodebuild "${run_args[@]}" build-for-testing
app="$qa_dir/Build/Products/Debug-iphonesimulator/Runner.app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == "$qa_id" ]]
xcrun simctl install "$sim" "$app"
data="$(xcrun simctl get_app_container "$sim" "$qa_id" data)"
[[ -d "$data/Documents" ]]
if [[ -n "$(find "$data/Documents" -maxdepth 1 -mindepth 1 ! -name 'Sonara QA' ! -name '.DS_Store' ! -name Inbox -print -quit)" ]]; then
    echo "Unrelated content found in the QA app. Use a separate test simulator." >&2
    exit 1
fi
if [[ ! -e "$data/Documents/Sonara QA" ]]; then
    /usr/bin/python3 "$tools_dir/fixtures.py" "$data/Documents/Sonara QA"
fi
[[ -f "$data/Documents/Sonara QA/OfflinePlugin.zip" ]]
[[ -f "$data/Documents/Sonara QA/Aurora/Aurora 01.flac" ]]
# The optional plugin ships separately. Keep host trust pins unchanged during tests.
if [[ -n "${SONARA_MUSICKIT_TEST_ZIP:-}" ]]; then
    cp "$SONARA_MUSICKIT_TEST_ZIP" "$data/Documents/Sonara QA/MusicKitPlugin.zip"
fi
results="$(mktemp -d "$build_dir/results.XXXXXXXX")"
echo "Test results at $results"
# Duo uses native side bars and XCUIHinge. Only the test runner needs to
# identify the simulator. The app always lays out the current window.
selection=()
if [[ "$model" == *iPad* ]]; then
    selection+=("-only-testing:RunnerTests" "-only-testing:RunnerUITests/SonaraUITests/testPadTransport")
    filter=skip
elif [[ "$model" == *.iPhone-Duo ]]; then
    selection+=("-only-testing:RunnerTests")
    filter=only
else
    filter=skip
fi
for test in DuoCentering DuoPlayback DuoSearch DuoSettings; do
    selection+=("-$filter-testing:RunnerUITests/SonaraUITests/test$test")
done
xcodebuild "${run_args[@]}" "${selection[@]}" -resultBundlePath "$results/Sonara.xcresult" test-without-building
xcrun xcresulttool export attachments --path "$results/Sonara.xcresult" --output-path "$results/Attachments"
