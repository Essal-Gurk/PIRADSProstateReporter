#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

SOURCE="$PWD/Prebuilt/ProstateMRIReporter.isixplugin"
TARGET_DIR="$HOME/Library/Application Support/IsiX/Plugins"
TARGET="$TARGET_DIR/ProstateMRIReporter.isixplugin"

if [[ ! -d "$SOURCE" ]]; then
  SOURCE="$PWD/.build/ProstateMRIReporter.isixplugin"
fi
if [[ ! -d "$SOURCE" ]]; then
  echo "Prebuilt plugin not found: $SOURCE"
  echo "Build it first with ./build.sh /path/to/IsiXPluginKit-SDK-6.1.1.zip"
  exit 1
fi

mkdir -p "$TARGET_DIR"
ditto "$SOURCE" "$TARGET"
echo "Installed: $TARGET"
echo "Restart IsiX, open an image viewer, then open Prostate MRI Reporter (v0.85.2) under Plugins > Report."
