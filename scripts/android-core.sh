#!/bin/sh
# Builds the Rust core for Android and generates the Kotlin bindings into apps/android/core-ffi.
# Needs the NDK (Android Studio → SDK Manager → SDK Tools → NDK) and the BoltFFI CLI pinned to
# the crate's version: `cargo install boltffi_cli@0.32.1 --locked`.
set -eu
cd "$(dirname "$0")/../core"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
[ -d "$ANDROID_HOME/ndk" ] || { echo "NDK missing in $ANDROID_HOME/ndk" >&2; exit 1; }
KT=../apps/android/core-ffi/src/main/kotlin/dev/pocketdesk/ffi

# Writes jniLibs straight into core-ffi; Kotlin and the JNI glue land in target/boltffi-android.
(cd crates/ffi && boltffi pack android --release --deny-skipped)
mkdir -p "$KT"
cp target/boltffi-android/kotlin/dev/pocketdesk/ffi/*.kt "$KT/"
