#!/bin/bash
# Builds one app bundle into build/.
#   scripts/build.sh release   UltraMac.app      black icon, com.funmac.app
#   scripts/build.sh dev       UltraMac-Dev.app  blue icon,  com.funmac.app.dev
#   scripts/build.sh dev2      UltraMac-Dev-2.app blue icon, com.funmac.app.dev2
# Each variant has its own bundle id, so macOS keeps their permissions separate.
set -euo pipefail

VARIANT="${1:-release}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

case "$VARIANT" in
  release)
    APP_NAME="UltraMac"; DISPLAY_NAME="Ultra Mac"
    BUNDLE_ID="com.funmac.app"; ICON_BUNDLE="FunMac.icon" ;;
  dev)
    APP_NAME="UltraMac-Dev"; DISPLAY_NAME="Ultra Mac Dev"
    BUNDLE_ID="com.funmac.app.dev"; ICON_BUNDLE="FunMac-Dev.icon" ;;
  dev2)
    # A second dev copy, to run beside another build from a different branch.
    APP_NAME="UltraMac-Dev-2"; DISPLAY_NAME="Ultra Mac Dev 2"
    BUNDLE_ID="com.funmac.app.dev2"; ICON_BUNDLE="FunMac-Dev.icon" ;;
  *)
    echo "Unknown variant '$VARIANT'. Use release, dev or dev2." >&2
    exit 2 ;;
esac

# A stable identity keeps macOS permission grants across rebuilds. Without one
# the build is ad-hoc signed and every rebuild looks like a new app.
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
  if security find-identity -p codesigning | grep -q '"FunMac Local Signing"'; then
    SIGN_IDENTITY="FunMac Local Signing"
  else
    SIGN_IDENTITY="-"
    echo "warning: no 'FunMac Local Signing' identity; signing ad-hoc, permissions will reset on every build" >&2
  fi
fi

swift build -c release

APP_DIR="$ROOT_DIR/build/$APP_NAME.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
cp ".build/release/UltraMac" "$APP_DIR/Contents/MacOS/$APP_NAME"
# llama.cpp (runs S1-mini) is a dynamic framework, so it travels inside the app.
mkdir -p "$APP_DIR/Contents/Frameworks"
cp -R .build/release/llama.framework "$APP_DIR/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_DIR/Contents/MacOS/$APP_NAME" 2>/dev/null

# SwiftPM records the minimum macOS as the SDK too, and macOS then draws the
# app in that older style. Record the SDK it was really built with.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
xcrun vtool -set-build-version macos 15.0 "$SDK_VERSION" -replace \
  -output "$APP_DIR/Contents/MacOS/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"

# Resource bundles of package dependencies (FluidAudio), when there are any.
for bundle in .build/release/*.bundle; do
  [ -e "$bundle" ] || continue
  mkdir -p "$APP_DIR/Contents/Resources"
  cp -R "$bundle" "$APP_DIR/Contents/Resources/"
done
# The MediaRemote adapter (Now Playing in the island): a perl script plus a
# framework it loads. /usr/bin/perl runs it, so it is bundled, never linked.
# Built by scripts/fetch-mediaremote-adapter.sh and kept in Resources/.
ADAPTER_DIR="$ROOT_DIR/Resources/MediaRemoteAdapter"
if [ ! -d "$ADAPTER_DIR/MediaRemoteAdapter.framework" ]; then
  echo "MediaRemote adapter missing; building it" >&2
  "$ROOT_DIR/scripts/fetch-mediaremote-adapter.sh"
fi
mkdir -p "$APP_DIR/Contents/Resources"
cp -R "$ADAPTER_DIR" "$APP_DIR/Contents/Resources/MediaRemoteAdapter"
cp Resources/Info.plist "$APP_DIR/Contents/Info.plist"
PLIST="$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleIdentifier $BUNDLE_ID" \
  -c "Set :CFBundleName $DISPLAY_NAME" \
  -c "Add :CFBundleDisplayName string $DISPLAY_NAME" \
  -c "Set :CFBundleExecutable $APP_NAME" \
  "$PLIST"

# App icon: compile the Icon Composer bundle for this variant with actool.
ICON_OUT="$ROOT_DIR/build/icon-$VARIANT"
rm -rf "$ICON_OUT"
mkdir -p "$ICON_OUT"
ICON_NAME="${ICON_BUNDLE%.icon}"
xcrun actool "$ROOT_DIR/$ICON_BUNDLE" --compile "$ICON_OUT" \
  --output-format human-readable-text --warnings --errors \
  --output-partial-info-plist "$ICON_OUT/partial.plist" \
  --app-icon "$ICON_NAME" --include-all-app-icons NO \
  --development-region en --target-device mac \
  --minimum-deployment-target 15.0 --platform macosx >/dev/null
mkdir -p "$APP_DIR/Contents/Resources"
cp "$ICON_OUT/Assets.car" "$ICON_OUT/$ICON_NAME.icns" "$APP_DIR/Contents/Resources/"
/usr/libexec/PlistBuddy \
  -c "Add :CFBundleIconFile string $ICON_NAME" \
  -c "Add :CFBundleIconName string $ICON_NAME" \
  "$PLIST"

# Nested code is signed before the app that contains it.
codesign --sign "$SIGN_IDENTITY" --force "$APP_DIR/Contents/Frameworks/llama.framework"
codesign --sign "$SIGN_IDENTITY" --force "$APP_DIR/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework"
codesign --sign "$SIGN_IDENTITY" --force "$APP_DIR"
echo "Built $APP_DIR (signed: $SIGN_IDENTITY)"
