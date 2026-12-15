#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$ROOT_DIR/.." && pwd)"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/transcribe-dist}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/WhiteDictate.app"
SDK_PATH="${SDK_PATH:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
if [[ ! -d "$SDK_PATH" ]] && command -v xcrun >/dev/null 2>&1; then
    SDK_PATH="$(xcrun --show-sdk-path)"
fi

CLANG="${CLANG:-$(command -v clang)}"
SWIFTC="${SWIFTC:-$(command -v swiftc)}"
DEFAULT_OS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1".0"}')"
MIN_MACOS="${MIN_MACOS:-$DEFAULT_OS_MAJOR}"
TARGET_TRIPLE="arm64-apple-macosx${MIN_MACOS}"

if [[ ! -d "$DIST_DIR/lib" || ! -d "$DIST_DIR/include" ]]; then
    echo "Missing transcribe-dist at $DIST_DIR. Run ./WhiteDictate/Scripts/build-transcribe.sh first." >&2
    exit 1
fi

rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "[1/3] Compiling C bridge ($TARGET_TRIPLE)..."
"$CLANG" -O2 -Wall -Wextra \
    -target "$TARGET_TRIPLE" \
    -isysroot "$SDK_PATH" \
    -I"$DIST_DIR/include" \
    -c "$ROOT_DIR/Bridge/wd_engine.c" \
    -o "$BUILD_DIR/wd_engine.o"

echo "[2/3] Compiling Swift sources ($TARGET_TRIPLE)..."
"$SWIFTC" -O \
    -target "$TARGET_TRIPLE" \
    -sdk "$SDK_PATH" \
    -import-objc-header "$ROOT_DIR/Bridge/wd_engine.h" \
    -I"$DIST_DIR/include" \
    -L"$DIST_DIR/lib" \
    "$BUILD_DIR/wd_engine.o" \
    "$ROOT_DIR/Sources/"*.swift \
    -ltranscribe -lggml -lggml-cpu -lggml-metal -lggml-base \
    -lc++ -lm -lsqlite3 \
    -Xlinker -framework -Xlinker Accelerate \
    -Xlinker -framework -Xlinker Foundation \
    -Xlinker -framework -Xlinker Metal \
    -Xlinker -framework -Xlinker MetalKit \
    -Xlinker -framework -Xlinker AppKit \
    -Xlinker -framework -Xlinker SwiftUI \
    -Xlinker -framework -Xlinker AVFoundation \
    -Xlinker -framework -Xlinker CoreAudio \
    -Xlinker -framework -Xlinker CoreMedia \
    -Xlinker -framework -Xlinker AudioToolbox \
    -Xlinker -framework -Xlinker Carbon \
    -Xlinker -framework -Xlinker ServiceManagement \
    -Xlinker -framework -Xlinker Speech \
    -Xlinker -weak_framework -Xlinker ScreenCaptureKit \
    -Xlinker -weak_framework -Xlinker FoundationModels \
    -o "$APP_BUNDLE/Contents/MacOS/WhiteDictate"

echo "[3/3] Packaging bundle..."
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS" "$APP_BUNDLE/Contents/Info.plist"
if [[ -n "${APP_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
fi

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/WhiteDictate.app"
    cp -R "$APP_BUNDLE" "/Applications/WhiteDictate.app"
    echo "Installed: /Applications/WhiteDictate.app"
fi
