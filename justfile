set positional-arguments

target := absolute_path(env('CARGO_TARGET_DIR', 'target'))
desktop := if os() == 'macos' { 'build/macos/Manyworlds.app/Contents/MacOS/Manyworlds' } else { 'build/manyworlds' }
cmake_dir := if os() == 'macos' { 'build/macos' } else { 'build' }

# Reuse the Linux build's static Ghostty library unless the caller chose another.
ghostty := justfile_directory() / 'build/ghostty/lib'
bundled := if os() == 'linux' { path_exists(ghostty / 'libghostty-vt.a') } else { 'false' }
cargo := if bundled == 'true' { 'GHOSTTY_VT_LIB_DIR=' + quote(env('GHOSTTY_VT_LIB_DIR', ghostty)) + ' cargo' } else { 'cargo' }

# List available commands.
default:
    @just --list --unsorted

# Install development tools and native packages (Homebrew or APT).
deps: _system-deps
    mise install

[macos]
[private]
_system-deps:
    brew install qtdeclarative

[linux]
[private]
_system-deps:
    sudo apt-get update
    sudo apt-get install build-essential pkg-config curl libssl-dev fonts-dejavu-core \
        qt6-base-dev qt6-declarative-dev qml6-module-qtqml qml6-module-qtqml-workerscript \
        qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts \
        qml6-module-qtquick-templates qml6-module-qtquick-window qml6-module-qtquick-dialogs

# Build the release CLI, server and desktop for this platform.
build:
    sh scripts/build-{{ os() }}.sh

# Build only the release CLI and server, without Qt.
cli:
    {{ cargo }} build --locked --release

# Build and launch the desktop (start `just serve` separately on Linux).
run: build gui

# Launch the existing desktop build in the foreground.
gui:
    {{ desktop }}

# Run the development server in the foreground.
serve:
    PATH={{ quote(target / 'debug') }}:"$PATH" {{ cargo }} run --locked -- serve

# Run a CLI command, e.g. `just mw list --json`.
mw +args:
    @{{ cargo }} run --quiet --locked -- "$@"

# Build and run an isolated workspace. Closing the GUI ends its sessions.
dev: build
    #!/bin/sh
    set -eu
    dir=$(mktemp -d "${TMPDIR:-/tmp}/mw.XXXXXXXX")
    export MW_SOCKET="$dir/server.sock"
    export PATH={{ quote(target / 'release') }}:"$PATH"
    mw serve &
    server=$!
    cleanup() {
        kill "$server" 2>/dev/null || true
        wait "$server" || true
        rm -rf "$dir"
    }
    trap cleanup EXIT
    {{ desktop }}

# Format Rust sources.
fmt:
    cargo fmt --all

# Check formatting, Rust warnings and shell scripts.
lint:
    cargo fmt --all --check
    {{ cargo }} clippy --locked --all-targets -- -D warnings
    shellcheck scripts/*.sh

# Run Rust tests, optionally passing a test name or Cargo test flags.
test *args:
    {{ cargo }} test --locked "$@"

# Run all lints and tests.
check: lint test

# Clean Rust and Qt build products, keeping downloaded dependencies.
clean:
    if [ -f {{ cmake_dir }}/CMakeCache.txt ]; then cmake --build {{ cmake_dir }} --target clean; fi
    cargo clean
