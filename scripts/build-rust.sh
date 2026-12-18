#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUST_DIR="$ROOT_DIR/crates"
PROFILE="${1:-release}"

if [[ "$PROFILE" == "release" ]]; then
  CARGO_FLAG="--release"
  TARGET_SUBDIR="release"
else
  CARGO_FLAG=""
  TARGET_SUBDIR="debug"
fi

echo "==> Building ripple-engine ($PROFILE) for aarch64-apple-darwin..."
cargo build \
  --offline \
  --manifest-path "$RUST_DIR/Cargo.toml" \
  -p ripple-engine \
  --target aarch64-apple-darwin \
  $CARGO_FLAG

LIB_DYLIB="$RUST_DIR/target/aarch64-apple-darwin/$TARGET_SUBDIR/libripple_engine.dylib"
LIB_STATIC="$RUST_DIR/target/aarch64-apple-darwin/$TARGET_SUBDIR/libripple_engine.a"
BINDINGS_TMP="$RUST_DIR/target/uniffi-swift"
HEADERS_TMP="$RUST_DIR/target/uniffi-headers"
GENERATED_DIR="$ROOT_DIR/swift/RippleCore/Generated"
XCFRAMEWORK_OUT="$ROOT_DIR/swift/Frameworks/RippleEngineFFIInternal.xcframework"

rm -rf "$BINDINGS_TMP" "$HEADERS_TMP" "$XCFRAMEWORK_OUT"
mkdir -p "$BINDINGS_TMP" "$HEADERS_TMP" "$GENERATED_DIR" "$ROOT_DIR/swift/Frameworks"

echo "==> Generating Swift UniFFI bindings..."
(
  cd "$RUST_DIR"
  cargo run \
    --offline \
    -p uniffi-bindgen -- \
    generate \
    --library "$LIB_DYLIB" \
    --language swift \
    --out-dir "$BINDINGS_TMP"
)

cp "$BINDINGS_TMP/RippleEngineFFI.swift" "$GENERATED_DIR/RippleEngineFFI.swift"
cp "$BINDINGS_TMP/RippleEngineFFIInternal.h" "$HEADERS_TMP/RippleEngineFFIInternal.h"
cp "$BINDINGS_TMP/RippleEngineFFIInternal.modulemap" "$HEADERS_TMP/module.modulemap"

echo "==> Creating RippleEngineFFIInternal.xcframework..."
xcodebuild -create-xcframework \
  -library "$LIB_STATIC" \
  -headers "$HEADERS_TMP" \
  -output "$XCFRAMEWORK_OUT"

echo "==> Done:"
echo "    Swift bindings : $GENERATED_DIR/RippleEngineFFI.swift"
echo "    XCFramework    : $XCFRAMEWORK_OUT"
