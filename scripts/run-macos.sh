#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DERIVED_DATA_PATH=${SOUNDHUB_DERIVED_DATA:-"${TMPDIR:-/tmp}/SoundHubVSCodeDerivedData"}
APP_PATH="$DERIVED_DATA_PATH/Build/Products/Debug/SoundHub.app"

"$SCRIPT_DIR/build-macos.sh"

if [ ! -d "$APP_PATH" ]; then
  echo "Build completed but the app was not found at: $APP_PATH" >&2
  exit 1
fi

# Local development signing makes the debug build launchable. It is not a
# publisher identity and is not suitable for release distribution.
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"
osascript -e 'tell application id "org.soundhub.mac" to quit' >/dev/null 2>&1 || true
open -n "$APP_PATH"
