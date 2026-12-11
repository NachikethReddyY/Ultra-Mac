#!/bin/bash
# Fetches ungive/mediaremote-adapter (BSD-3-Clause) and builds it into
# Resources/MediaRemoteAdapter/ without needing CMake:
#   mediaremote-adapter.pl          the script /usr/bin/perl runs
#   MediaRemoteAdapter.framework    universal (arm64 + x86_64), ad-hoc signed
#   LICENSE                         the adapter's licence text
# The framework is loaded by the perl script, never linked, so it only has to
# sit next to the script inside the app bundle. scripts/build.sh copies it.
set -euo pipefail

# Pinned so a rebuild gives the same code.
REPO="https://github.com/ungive/mediaremote-adapter.git"
COMMIT="9e9dcbe4f05e322a35e818c256b3e960c3a74f28"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT_DIR/Resources/MediaRemoteAdapter"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet "$REPO" "$WORK/src"
git -C "$WORK/src" checkout --quiet "$COMMIT"
SRC="$WORK/src"

FW="$WORK/MediaRemoteAdapter.framework"
mkdir -p "$FW/Versions/A/Resources" "$FW/Versions/A/Headers"

SOURCES=(
  adapter/env adapter/get adapter/globals adapter/keys adapter/now_playing
  adapter/repeat adapter/seek adapter/send adapter/shuffle adapter/speed
  adapter/stream adapter/commands adapter/test
  private/MediaRemote utility/Debounce utility/helpers
)
FILES=()
for name in "${SOURCES[@]}"; do FILES+=("$SRC/src/$name.m"); done

# One architecture at a time, then joined.
for arch in arm64 x86_64; do
  clang -arch "$arch" -mmacosx-version-min=15.0 -dynamiclib -fobjc-arc -fvisibility=default \
    -I "$SRC/include" -I "$SRC/src" \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name "@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" \
    -o "$WORK/MediaRemoteAdapter.$arch" "${FILES[@]}"
done
lipo -create "$WORK/MediaRemoteAdapter.arm64" "$WORK/MediaRemoteAdapter.x86_64" \
  -output "$FW/Versions/A/MediaRemoteAdapter"

cp "$SRC/include/MediaRemoteAdapter.h" "$FW/Versions/A/Headers/"
cat > "$FW/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
  <key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
  <key>CFBundleName</key><string>MediaRemoteAdapter</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
</dict>
</plist>
PLIST
ln -s A "$FW/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
ln -s Versions/Current/Headers "$FW/Headers"
ln -s Versions/Current/Resources "$FW/Resources"
codesign --force --deep --sign - "$FW"

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R "$FW" "$OUT/"
cp "$SRC/bin/mediaremote-adapter.pl" "$SRC/LICENSE" "$OUT/"
echo "$COMMIT" > "$OUT/VERSION"
echo "Built $OUT ($COMMIT)"
