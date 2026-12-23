#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# Both sides exchange binary terminal snapshots. Build the same Ghostty
# release for the Rust bindings and the C API used by Qt.
version=1.0.1
archive=libghostty-vt-$version
prefix="$PWD/build/ghostty"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
if ! pkg-config --exact-version="$version" libghostty-vt; then
    (
        mkdir -p build/deps
        cd build/deps
        for file in "$archive.tar.gz" "$archive-deps.tar.gz"; do
            curl -fLSs --retry 3 "https://release.files.ghostty.org/libghostty-vt/$version/$file" -o "$file"
        done
        sha256sum -c - <<EOF
333dfce97641ef9b536bb9e08907ad86abaaada50e8f7417b70d9284adef37aa  $archive.tar.gz
91a4e10960a52bf5bf4b15aa2a2cddaff8a89d6cd903d3055bda4fd17de3356d  $archive-deps.tar.gz
EOF
        tar -xzf "$archive.tar.gz"
        tar -xzf "$archive-deps.tar.gz"
        cd "$archive"
        zig build --system "../$archive-deps" --prefix "$prefix" -Doptimize=ReleaseFast -Dcpu=baseline
    )
fi

GHOSTTY_VT_LIB_DIR=$(pkg-config --variable=libdir libghostty-vt)
export GHOSTTY_VT_LIB_DIR
cargo build --release --locked
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
