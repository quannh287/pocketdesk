#!/bin/sh
# Builds the Rust host core for macOS and generates the Swift bindings into apps/macos.
# Run once before `swift build` and again whenever core/crates/host* changes.
set -eu
cd "$(dirname "$0")/../core"
PKG=../apps/macos/Sources
GEN=$(mktemp -d)

cargo build -p pocketdesk-host-ffi --release
cargo build -p pocketdesk-host-ffi --features bindgen
cargo run -q -p pocketdesk-host-ffi --features bindgen --bin uniffi-bindgen -- \
  generate --library target/debug/libpocketdesk_host_ffi.a --language swift --out-dir "$GEN"

mkdir -p "$PKG/PocketHostFFI" "$PKG/CPocketHost"
cp "$GEN/pocketdesk_host_ffi.swift" "$PKG/PocketHostFFI/"
cp "$GEN/pocketdesk_host_ffiFFI.h" "$PKG/CPocketHost/"
cp "$GEN/pocketdesk_host_ffiFFI.modulemap" "$PKG/CPocketHost/module.modulemap"
rm -rf "$GEN"
