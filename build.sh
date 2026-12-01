#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! /usr/libexec/PlistBuddy -c 'Print :IsiXPluginCapabilities' Info.plist | grep -Eq '^[[:space:]]*report[[:space:]]*$'; then
  echo "Info.plist must declare report for IsiXCommand.Placement.report." >&2
  exit 1
fi
SDK_SOURCE="${1:-../IsiXPluginKit-SDK-6.1.1.zip}"
mkdir -p .build
mkdir -p .build/ModuleCache
if [[ -d "$SDK_SOURCE/IsiXPluginKit.framework" ]]; then
  FRAMEWORK_DIR="$(cd "$SDK_SOURCE" && pwd)"
elif [[ -f "$SDK_SOURCE" ]]; then
  SDK_STAGING="$(mktemp -d "$PWD/.build/sdk.XXXXXXXX")"
  trap 'rm -rf "$SDK_STAGING"' EXIT
  ditto -x -k "$SDK_SOURCE" "$SDK_STAGING"
  shopt -s nullglob
  FRAMEWORKS=("$SDK_STAGING"/[I]siXPluginKit.framework "$SDK_STAGING"/*/IsiXPluginKit.framework)
  if [[ "${#FRAMEWORKS[@]}" != 1 ]]; then
    echo "Expected exactly one IsiXPluginKit.framework in the SDK ZIP." >&2
    exit 1
  fi
  FRAMEWORK_DIR="$(dirname "${FRAMEWORKS[0]}")"
else
  echo "IsiX SDK not found: $SDK_SOURCE"
  echo "Usage: ./build.sh /path/to/IsiXPluginKit-SDK-6.1.1.zip"
  echo "   or: ./build.sh /path/to/IsiXPluginKit-SDK-6.1.1"
  exit 1
fi
BUNDLE="$PWD/.build/ProstateMRIReporter.isixplugin"
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"
cp Info.plist "$BUNDLE/Contents/Info.plist"
ditto Resources "$BUNDLE/Contents/Resources"
xcrun swiftc -module-name ProstateMRIReporter -parse-as-library \
  -target arm64-apple-macos15.0 -F "$FRAMEWORK_DIR" \
  -module-cache-path "$PWD/.build/ModuleCache" \
  -framework IsiXPluginKit -framework AppKit -framework SwiftUI \
  -Xlinker -bundle \
  -o "$BUNDLE/Contents/MacOS/ProstateMRIReporter" Sources/*.swift
xattr -cr "$BUNDLE"
codesign --force --sign - "$BUNDLE"
echo "Build complete: $BUNDLE"
echo "Install with: mkdir -p \"$HOME/Library/Application Support/IsiX/Plugins\""
echo "             ditto \"$BUNDLE\" \"$HOME/Library/Application Support/IsiX/Plugins/ProstateMRIReporter.isixplugin\""
