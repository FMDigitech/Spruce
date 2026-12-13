#!/bin/bash
# Builds the Rust engine as a static library for every architecture Xcode is building, and
# merges them into SpruceCore/target/universal/libspruce_core.a. Run from an Xcode "Run Script"
# phase (uses SRCROOT / ARCHS / MACOSX_DEPLOYMENT_TARGET) or by hand from anywhere.
#
# Always builds --release: an unoptimised engine is 10-50x slower and would make Debug
# builds of the app misleading to profile.
set -euo pipefail

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
root="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root/SpruceCore"

if ! command -v cargo >/dev/null 2>&1; then
  echo "error: cargo not found. Install Rust from https://rustup.rs and rebuild." >&2
  exit 1
fi

export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
# Xcode exports variables that confuse cargo's C toolchain discovery for build scripts.
unset CC CXX LD CPATH LIBRARY_PATH 2>/dev/null || true
# Point the C compiler (used by crates such as blake3) at the macOS SDK explicitly. Leaving
# SDKROOT unset worked on a Mac with the Command Line Tools but not on a clean runner, where
# clang then found no system headers ("'assert.h' file not found").
SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
export SDKROOT

archs="${ARCHS:-$(uname -m)}"
libs=()
for arch in $archs; do
  case "$arch" in
    arm64)  triple="aarch64-apple-darwin" ;;
    x86_64) triple="x86_64-apple-darwin" ;;
    *) echo "error: unsupported architecture $arch" >&2; exit 1 ;;
  esac
  if ! rustc --print target-libdir --target "$triple" >/dev/null 2>&1 || \
     [ ! -d "$(rustc --print target-libdir --target "$triple")" ]; then
    echo "error: Rust target $triple is not installed. Run: rustup target add $triple" >&2
    exit 1
  fi
  cargo build --release --lib --target "$triple" --quiet
  libs+=("target/$triple/release/libspruce_core.a")
done

mkdir -p target/universal
tmp="target/universal/.libspruce_core.a.$$.tmp"
lipo -create "${libs[@]}" -output "$tmp"
# Keep the old file when nothing changed so Xcode doesn't relink on every build.
if [ -f target/universal/libspruce_core.a ] && cmp -s "$tmp" target/universal/libspruce_core.a; then
  rm -f "$tmp"
else
  mv "$tmp" target/universal/libspruce_core.a
fi
