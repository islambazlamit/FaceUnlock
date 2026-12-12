#!/bin/zsh
# Builds FaceUnlock.app in ./build and signs it ad hoc.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/FaceUnlock.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/FaceUnlock "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Resources"
xcrun coremlc compile Models/ArcFace.mlpackage "$APP/Contents/Resources" >/dev/null
codesign --force --sign - "$APP"
echo "Built $APP"
