#!/bin/sh
# Builds the Rust host core for macOS and generates the Swift bindings into apps/macos.
# Run once before `swift build` and again whenever core/crates/host* changes.
# Needs the BoltFFI CLI pinned to the crate's version: `cargo install boltffi_cli@0.32.1 --locked`.
set -eu
cd "$(dirname "$0")/../core"
PKG=../apps/macos/Sources
GEN=$(mktemp -d)

cargo build -p pocketdesk-host-ffi --release
(cd crates/host-ffi && boltffi generate swift --output "$GEN")

mkdir -p "$PKG/PocketHostFFI" "$PKG/CPocketHost"
rm -f "$PKG/PocketHostFFI/"*.swift
cp "$GEN"/*.swift "$PKG/PocketHostFFI/"
cp "$GEN/boltffi.h" "$PKG/CPocketHost/"
printf 'module CPocketHost {\n    header "boltffi.h"\n    export *\n}\n' > "$PKG/CPocketHost/module.modulemap"
rm -rf "$GEN"
