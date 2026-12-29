#!/bin/bash
# Builds run in a cache outside of iCloud Drive. The Runner target remains
# selectable from Xcode for teams that want to sign or archive the app.
source "$(dirname "$0")/common.sh"
mode="${1:-all}"
case "$mode" in
    all|device|simulator|prepare) ;;
    *) echo "Usage: $0 [all|device|simulator|prepare]" >&2; exit 2 ;;
esac
prepare_ios

package_app() {
    local target="$1" config platform destination product version tag archive folder log
    local args=()
    if [[ "$target" == device ]]; then
        config=Release
        platform=iphoneos
        destination='generic/platform=iOS'
        # The embedded watch target also needs arm64_32. Use each SDK's default architectures.
        args=(ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)
    else
        config=Debug
        platform=iphonesimulator
        destination='generic/platform=iOS Simulator'
        args=(ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES)
    fi
    log="$build_dir/$target.log"
    echo "Building $config for $platform. Log at $log"
    xcodebuild "${xcode_args[@]}" -configuration "$config" -destination "$destination" \
        -derivedDataPath "$build_dir/Products" "${args[@]}" build >"$log" 2>&1 || {
        grep -E 'error:|failed:|Unhandled exception' "$log" | tail -n 20 >&2 || true
        tail -n 12 "$log" >&2
        return 1
    }
    product="$build_dir/Products/Build/Products/$config-$platform/Runner.app"
    /usr/bin/python3 "$tools_dir/check_product.py" "$product" "$platform"
    version="$(plutil -extract CFBundleShortVersionString raw "$product/Info.plist")"
    tag="$(plutil -extract CFBundleVersion raw "$product/Info.plist")"
    folder="$(mktemp -d "$build_dir/package.XXXXXXXX")"
    if [[ "$target" == device ]]; then
        archive="Sonara-$version-$tag-iOS-unsigned.ipa"
        mkdir "$folder/Payload"
        ditto --norsrc --noextattr --noacl "$product" "$folder/Payload/Sonara.app"
        ditto -c -k --norsrc --noextattr --noacl --keepParent "$folder/Payload" "$folder/$archive"
    else
        archive="Sonara-$version-$tag-Simulator-$(uname -m).zip"
        ditto --norsrc --noextattr --noacl "$product" "$folder/Sonara.app"
        ditto -c -k --norsrc --noextattr --noacl --keepParent "$folder/Sonara.app" "$folder/$archive"
    fi
    unzip -tq "$folder/$archive"
    mv -f "$folder/$archive" "$out_dir/$archive"
    rm -rf "$folder"
    echo "$out_dir/$archive"
}
if [[ "$mode" == all || "$mode" == device ]]; then package_app device; fi
if [[ "$mode" == all || "$mode" == simulator ]]; then package_app simulator; fi
