#!/bin/sh
# Builds the Rust core for Android and generates the Kotlin bindings into apps/android/core-ffi.
# Needs the NDK (Android Studio → SDK Manager → SDK Tools → NDK) and `cargo install cargo-ndk`.
set -eu
cd "$(dirname "$0")/../core"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
[ -d "$ANDROID_HOME/ndk" ] || { echo "NDK missing in $ANDROID_HOME/ndk" >&2; exit 1; }
LIB_EXT=so; [ "$(uname)" = Darwin ] && LIB_EXT=dylib
JNI=../apps/android/core-ffi/src/main/jniLibs
KT=../apps/android/core-ffi/src/main/kotlin

cargo ndk -t arm64-v8a -t x86_64 -o "$JNI" build -p pocketdesk-ffi --release
cargo build -p pocketdesk-ffi --features bindgen
cargo run -q -p pocketdesk-ffi --features bindgen --bin uniffi-bindgen -- \
  generate --library "target/debug/libpocketdesk_ffi.$LIB_EXT" --language kotlin --no-format --out-dir "$KT"
