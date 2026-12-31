#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
SOURCE="$REPO_ROOT/macos/SoundHubBootstrap/Sources/BootstrapApp.swift"
INFO_PLIST="$REPO_ROOT/macos/SoundHubBootstrap/Info.plist"
OUTPUT_ROOT=${SOUNDHUB_BOOTSTRAP_OUTPUT_DIR:-"$REPO_ROOT/dist/bootstrap-manager"}
APP_NAME="SoundHub Installer.app"
APP_PATH="$OUTPUT_ROOT/$APP_NAME"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")
ZIP_PATH="$REPO_ROOT/dist/SoundHub-Installation-Manager-macOS-$VERSION.zip"

if [ ! -f "$SOURCE" ] || [ ! -f "$INFO_PLIST" ]; then
  echo "Bootstrap manager source or Info.plist is missing." >&2
  exit 1
fi
if [ -n "${DEVELOPER_DIR:-}" ]; then
  if [ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]; then
    echo "DEVELOPER_DIR does not point to a full Xcode installation: $DEVELOPER_DIR" >&2
    exit 1
  fi
elif [ -x "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
elif [ -x "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  DEVELOPER_DIR="/Applications/Xcode-beta.app/Contents/Developer"
elif [ -x "$HOME/Downloads/Xcode.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  DEVELOPER_DIR="$HOME/Downloads/Xcode.app/Contents/Developer"
else
  DEVELOPER_DIR=$(xcode-select -p 2>/dev/null || true)
  if [ -z "$DEVELOPER_DIR" ] || [ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]; then
    echo "Install full Xcode or set DEVELOPER_DIR to Xcode.app/Contents/Developer." >&2
    exit 1
  fi
fi
export DEVELOPER_DIR
SWIFTC=$(xcrun --find swiftc)
LIPO=$(xcrun --find lipo)
SDK_PATH=$(xcrun --sdk macosx --show-sdk-path)

rm -rf "$OUTPUT_ROOT"
mkdir -p "$OUTPUT_ROOT/architectures" "$APP_PATH/Contents/MacOS"

for ARCH in arm64 x86_64; do
  "$SWIFTC" -O -parse-as-library \
    -target "$ARCH-apple-macos13.0" \
    -sdk "$SDK_PATH" \
    -framework SwiftUI \
    -framework AppKit \
    -framework CryptoKit \
    "$SOURCE" \
    -o "$OUTPUT_ROOT/architectures/$ARCH"
done

"$LIPO" -create \
  "$OUTPUT_ROOT/architectures/arm64" \
  "$OUTPUT_ROOT/architectures/x86_64" \
  -output "$APP_PATH/Contents/MacOS/SoundHubBootstrapManager"
chmod 755 "$APP_PATH/Contents/MacOS/SoundHubBootstrapManager"
cp "$INFO_PLIST" "$APP_PATH/Contents/Info.plist"

codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

mkdir -p "$(dirname -- "$ZIP_PATH")"
rm -f "$ZIP_PATH" "$ZIP_PATH.sha256"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"
if unzip -Z1 "$ZIP_PATH" | grep -E '(^|/)(SoundHub\.app|[^/]+\.dmg)$' >/dev/null; then
  echo "Refusing to package a SoundHub.app payload or DMG in the bootstrap manager ZIP." >&2
  exit 1
fi
ZIP_DIRECTORY=$(dirname -- "$ZIP_PATH")
ZIP_NAME=$(basename -- "$ZIP_PATH")
(cd "$ZIP_DIRECTORY" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")

echo "Built manager-only package: $ZIP_PATH"
du -h "$ZIP_PATH"
cat "$ZIP_PATH.sha256"
