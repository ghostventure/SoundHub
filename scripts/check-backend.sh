#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

node --check "$REPO_ROOT/app/server.js"
node --check "$REPO_ROOT/app/db.js"
node --check "$REPO_ROOT/app/nativeApiV2.js"
echo "SoundHub backend JavaScript syntax is valid."
