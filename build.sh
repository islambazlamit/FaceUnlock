#!/bin/zsh
# Builds a universal (Apple Silicon and Intel) FaceUnlock.app in ./build, signed ad hoc.
# Usage: ./build.sh [version]   With a version, also writes build/FaceUnlock-<version>.zip.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:-}"
ARCHS=(--arch arm64 --arch x86_64)

swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP=build/FaceUnlock.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FaceUnlock" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
xcrun coremlc compile Models/ArcFace.mlpackage "$APP/Contents/Resources" >/dev/null
if [[ -n "$VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$APP/Contents/Info.plist"
fi
codesign --force --sign - "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/FaceUnlock"))"

if [[ -n "$VERSION" ]]; then
    ZIP="build/FaceUnlock-${VERSION#v}.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo "Packed $ZIP"
fi
