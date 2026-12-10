#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_ROOT="$(cd "$ROOT_DIR/.." && pwd)"
SRC_DIR="${SRC_DIR:-$REPO_ROOT/transcribe.cpp}"
BUILD_DIR="${TRANSCRIBE_BUILD_DIR:-$REPO_ROOT/transcribe-build}"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/transcribe-dist}"
DEFAULT_OS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1".0"}')"
MIN_MACOS="${MIN_MACOS:-$DEFAULT_OS_MAJOR}"

if [[ ! -d "$SRC_DIR" || ! -f "$SRC_DIR/CMakeLists.txt" ]]; then
    echo "Missing transcribe.cpp at $SRC_DIR. Run: git submodule update --init --recursive" >&2
    exit 1
fi

echo "Building transcribe.cpp static libraries (arm64, macOS $MIN_MACOS+)..."
cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
    -DBUILD_SHARED_LIBS=OFF \
    -DTRANSCRIBE_BUILD_EXAMPLES=OFF \
    -DTRANSCRIBE_BUILD_TESTS=OFF \
    -DGGML_METAL=ON \
    -DGGML_METAL_EMBED_LIBRARY=ON

cmake --build "$BUILD_DIR" --config Release -j"$(sysctl -n hw.ncpu)"
cmake --install "$BUILD_DIR" --prefix "$DIST_DIR"

echo "Installed static transcribe libs into $DIST_DIR"
