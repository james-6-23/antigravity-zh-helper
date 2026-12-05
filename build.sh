#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Antigravity 汉化助手"
EXEC_NAME="AntigravityZhHelper"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
INSTALL_DEST="/Applications/$APP_NAME.app"

VERSION="2.3.0"
DO_INSTALL=1
DO_UNIVERSAL=0
DO_PACKAGE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2#v}"
      shift 2
      ;;
    --no-install)
      DO_INSTALL=0
      shift
      ;;
    --universal)
      DO_UNIVERSAL=1
      shift
      ;;
    --package)
      DO_PACKAGE=1
      shift
      ;;
    -h|--help)
      echo "Usage: ./build.sh [--version 2.1.0] [--universal] [--package] [--no-install]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Frameworks" "$APP_BUNDLE/Contents/Resources/scripts"

echo "[1/6] Generating macOS AppIcon.icns..."
swift "$ROOT/generate_icon.swift" "$BUILD_DIR/AppIcon.iconset" "$ROOT/Resources/antigravity_mark.png"
iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp -f "$ROOT/Resources/antigravity_mark.png" "$APP_BUNDLE/Contents/Resources/antigravity_mark.png"

echo "[2/6] Compiling native SwiftUI binary (universal=$DO_UNIVERSAL)..."
SWIFT_FLAGS=(-O -parse-as-library -framework SwiftUI -framework AppKit -framework Security -framework UniformTypeIdentifiers)
SWIFT_SOURCES=("$ROOT/Sources/"*.swift)
if [[ "$DO_UNIVERSAL" -eq 1 ]]; then
  swiftc "${SWIFT_FLAGS[@]}" -target arm64-apple-macosx14.0 \
    "${SWIFT_SOURCES[@]}" \
    -o "$BUILD_DIR/${EXEC_NAME}-arm64"
  swiftc "${SWIFT_FLAGS[@]}" -target x86_64-apple-macosx14.0 \
    "${SWIFT_SOURCES[@]}" \
    -o "$BUILD_DIR/${EXEC_NAME}-x86_64"
  lipo -create \
    "$BUILD_DIR/${EXEC_NAME}-arm64" \
    "$BUILD_DIR/${EXEC_NAME}-x86_64" \
    -output "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
  lipo -info "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
else
  ARCH="$(uname -m)"
  swiftc "${SWIFT_FLAGS[@]}" -target "${ARCH}-apple-macosx14.0" \
    "${SWIFT_SOURCES[@]}" \
    -o "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
fi

echo "[3/6] Compiling Zed CoreText localization dylib (universal arm64 + x86_64)..."
clang -dynamiclib -fobjc-arc -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 \
  -Wall -Wextra -Wno-unused-parameter \
  -framework Foundation -framework AppKit -framework CoreText \
  -install_name @executable_path/../Frameworks/libzedzh.dylib \
  -o "$APP_BUNDLE/Contents/Frameworks/libzedzh.dylib" \
  "$ROOT/Resources/zed/zed_zh_inject.m"
lipo -info "$APP_BUNDLE/Contents/Frameworks/libzedzh.dylib"

echo "[4/6] Bundling localization scripts & dictionaries..."
cp -f "$ROOT/Resources/scripts/"*.py \
      "$ROOT/Resources/scripts/"*.js \
      "$ROOT/Resources/scripts/"*.json \
      "$APP_BUNDLE/Contents/Resources/scripts/"
chmod +x "$APP_BUNDLE/Contents/Resources/scripts/patch_antigravity.py" \
         "$APP_BUNDLE/Contents/Resources/scripts/apply_js_patches.js" \
         "$APP_BUNDLE/Contents/Resources/scripts/sync_github_dicts.py" \
         "$APP_BUNDLE/Contents/Resources/scripts/patch_zed.py" \
         "$APP_BUNDLE/Contents/Resources/scripts/sync_zed_dict.py"

echo "[5/6] Writing Info.plist (v$VERSION) & PkgInfo..."
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"
cat > "$APP_BUNDLE/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh_CN</string>
	<key>CFBundleDisplayName</key>
	<string>Antigravity 汉化助手</string>
	<key>CFBundleExecutable</key>
	<string>AntigravityZhHelper</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>local.antigravity.zh-helper</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Antigravity 汉化助手</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>${VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${VERSION}</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSSupportsAutomaticGraphicsSwitching</key>
	<true/>
</dict>
</plist>
PLIST

echo "[6/6] Ad-hoc signing app bundle..."
codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/libzedzh.dylib"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$DO_PACKAGE" -eq 1 ]]; then
  echo "[Package] Creating .zip and .dmg release artifacts..."
  rm -rf "$DIST_DIR"
  mkdir -p "$DIST_DIR"

  ARCH_TAG="$( [[ "$DO_UNIVERSAL" -eq 1 ]] && echo "universal" || uname -m )"
  BASE_NAME="Antigravity-Zh-Helper-v${VERSION}-macOS-${ARCH_TAG}"

  # 1. ZIP (ditto preserves macOS resource forks & code signatures cleanly)
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/${BASE_NAME}.zip"

  # 2. DMG with /Applications drag-and-drop symlink
  DMG_STAGE="$BUILD_DIR/dmg_stage"
  rm -rf "$DMG_STAGE"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"

  hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DIST_DIR/${BASE_NAME}.dmg"

  (cd "$DIST_DIR" && shasum -a 256 "${BASE_NAME}.dmg" "${BASE_NAME}.zip" > SHA256SUMS.txt)
  ls -lh "$DIST_DIR"
fi

if [[ "$DO_INSTALL" -eq 1 ]]; then
  echo "[Install] Installing to $INSTALL_DEST..."
  rm -rf "$INSTALL_DEST"
  cp -R "$APP_BUNDLE" "$INSTALL_DEST"
  codesign --verify --deep --strict "$INSTALL_DEST"
fi

echo "✅ Build completed successfully!"
