#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
PROJECT="$REPO_ROOT/macos/SoundHub/SoundHub.xcodeproj"
SCHEME=${SOUNDHUB_XCODE_SCHEME:-SoundHub}
CONFIGURATION=${SOUNDHUB_BUILD_CONFIGURATION:-Debug}
DERIVED_DATA_PATH=${SOUNDHUB_DERIVED_DATA:-"${TMPDIR:-/tmp}/SoundHubVSCodeDerivedData"}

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
    echo "Install Xcode or set DEVELOPER_DIR to Xcode.app/Contents/Developer." >&2
    exit 1
  fi
fi

export DEVELOPER_DIR
exec xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  build
