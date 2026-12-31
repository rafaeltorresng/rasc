#!/bin/bash
# Rebuilds libtinyasr.a from the pinned commit. Needs git and Rust with llvm-tools (rustup component add llvm-tools).
#   Vendor/TinyASR/build.sh <empty scratch folder>
set -euo pipefail
COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
here="$(cd "$(dirname "$0")" && pwd)"
work="${1:?usage: build.sh <empty scratch folder>}"
export MACOSX_DEPLOYMENT_TARGET=15.0 CARGO_PROFILE_RELEASE_LTO=fat CARGO_PROFILE_RELEASE_STRIP=debuginfo
git clone --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "$work/tinyasr"
cd "$work/tinyasr"
git sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /LICENSE
git checkout --quiet "$COMMIT"
cargo build --release --features c-api
# One object with the C interface alone. The compiler's own data (five times the code) is left out.
keep=(-u _rust_eh_personality)
for name in $(grep -ohE '\b(tinyasr|tinylid)_[a-z0-9_]+\(' include/*.h | tr -d '(' | sort -u | grep -vE 'alloc$|dealloc$|_task$|parallel_for$'); do
  keep+=(-u "_$name")
done
xcrun ld -r -arch arm64 -platform_version macos 15.0 26.0 "${keep[@]}" target/release/libtinyasr.a -o "$work/all.o"
xcrun strip -S -x "$work/all.o"
objcopy="$(find "$(rustc --print sysroot)" -name rust-objcopy | head -1)"
"$objcopy" --remove-section=__LLVM,__bitcode --remove-section=__LLVM,__cmdline "$work/all.o" "$work/tinyasr.o"
rm -f "$here/libtinyasr.a"
xcrun libtool -static -o "$here/libtinyasr.a" "$work/tinyasr.o"
cp include/tinyasr.h include/tinylid.h "$here/include/"
