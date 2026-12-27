# Sourced by the Flutter build phase and tests. Dart native asset hooks pass
# PATH to child processes but strip DEVELOPER_DIR. Preserve Xcode's selected
# SDK even when xcode-select points at the standalone Command Line Tools.
if [ -n "$DEVELOPER_DIR" ] && [ -d "$DEVELOPER_DIR/Platforms/iPhoneOS.platform" ]; then
  tool_dir="$DERIVED_FILE_DIR/SonaraToolchain"
  mkdir -p "$tool_dir"
  ln -sfn "$DEVELOPER_DIR" "$tool_dir/Developer"
  cat > "$tool_dir/xcrun" <<'SCRIPT'
#!/bin/sh
export DEVELOPER_DIR="$(readlink "$(dirname "$0")/Developer")"
exec /usr/bin/xcrun "$@"
SCRIPT
  chmod +x "$tool_dir/xcrun"
  export PATH="$tool_dir:$PATH"
fi
