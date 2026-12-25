#!/usr/bin/env bash
# Build and package Apple Silicon and Intel apps separately.
# Usage: scripts/build-macos.sh arm64|x64 [flutter build arguments]
set -euo pipefail

case "${1:-}" in
  arm64) target_arch=arm64; excluded_arch=x86_64; package_arch=arm64 ;;
  x64|x86_64) target_arch=x86_64; excluded_arch=arm64; package_arch=x64 ;;
  *) echo "用法：$0 arm64|x64 [构建参数]" >&2; exit 2 ;;
esac
shift
cd "$(dirname "$0")/.."

if [ "$(uname -s)" != Darwin ]; then
  echo "macOS builds require a Mac with Xcode and CocoaPods." >&2
  exit 1
fi
sdk=$(xcrun --sdk macosx --show-sdk-version)
if [ "${sdk%%.*}" -lt 26 ]; then
  echo "Native Liquid Glass requires macOS SDK 26 or newer (found $sdk)." >&2
  echo "Select a newer Xcode with DEVELOPER_DIR before building." >&2
  exit 1
fi

# Disable Flutter's ARM-only setting so it cannot override an Intel build.
export FLUTTER_MACOS_ARM64_ONLY=false
export FLUTTER_XCODE_ARCHS="$target_arch"
export FLUTTER_XCODE_EXCLUDED_ARCHS="$excluded_arch"
export FLUTTER_XCODE_ONLY_ACTIVE_ARCH=NO
flutter build macos --release "$@"

app=build/macos/Build/Products/Release/Sonara.app
bash scripts/check-macos-sdk.sh "$app"
actual_arch=$(lipo -archs "$app/Contents/MacOS/Sonara")
if [ "$actual_arch" != "$target_arch" ]; then
  echo "架构不符：期望 $target_arch，实际为 $actual_arch" >&2
  exit 1
fi

find "$app/Contents/Frameworks" -type f -print0 | while IFS= read -r -d '' binary; do
  if [[ "$(file -b "$binary")" == *Mach-O* ]] && ! lipo "$binary" -verify_arch "$target_arch"; then
    echo "原生库缺少 $target_arch 架构：$binary" >&2
    exit 1
  fi
done

output="build/macos/packages/$package_arch/Sonara.app"
mkdir -p "$(dirname "$output")"
rm -rf "$output"
ditto "$app" "$output"
# Finder metadata on copied bundles invalidates strict signature validation.
xattr -cr "$output"
# ZIP the bundle before uploading so framework symlinks and executable modes survive.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$output/Contents/Info.plist")
archive="Sonara-${version}-macos-${package_arch}.zip"
package_dir=$(dirname "$output")
ditto -c -k --sequesterRsrc --keepParent "$output" "$package_dir/$archive"
(cd "$package_dir" && shasum -a 256 "$archive" > "$archive.sha256")
echo "已生成 $package_arch 应用：$output"
echo "已生成压缩包：$package_dir/$archive"

# A drag-to-install disk image with an Applications shortcut.
staging=$(mktemp -d "${TMPDIR:-/tmp}/sonara-dmg.XXXXXX")
trap 'rm -rf "$staging"; rm -f "$staging.dmg"' EXIT
ditto --norsrc --noextattr "$output" "$staging/Sonara.app"
xattr -cr "$staging/Sonara.app"
ln -s /Applications "$staging/Applications"
dmg="Sonara-${version}-macos-${package_arch}.dmg"
hdiutil create -volname Sonara -srcfolder "$staging" -ov -format UDZO "$staging.dmg"
cp "$staging.dmg" "$package_dir/$dmg"
hdiutil verify "$package_dir/$dmg"
(cd "$package_dir" && shasum -a 256 "$dmg" > "$dmg.sha256")
echo "Created disk image: $package_dir/$dmg"
