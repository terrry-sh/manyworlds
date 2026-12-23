# Manyworlds

A Linux terminal multiplexer for shells and coding agents. One Rust executable,
`mw`, runs the server and provides the CLI. `manyworlds` is a Qt 6 desktop
client. Both use **libghostty-vt** for terminal state.

A **session** groups named **windows**. Each window displays one or more
resizable **boxes** side by side. Each box runs a command or shell on its own
pseudoterminal. The server owns the processes, screen, and scrollback. Quit
the GUI and reconnect later, even from another GUI on the same account.
Stopping the server ends the sessions; state is in memory.

## Build on Linux

Install Rust 1.96+ with Cargo, Zig 0.17.x, a C++20 compiler, CMake 3.21+,
pkg-config, curl, and Qt 6.2+ development files. For example, on Debian with
Rust and Zig already on `PATH`:

```sh
sudo apt install build-essential cmake pkg-config curl libssl-dev qt6-base-dev fonts-dejavu-core
sh scripts/build-linux.sh
export PATH="$PWD/target/release:$PWD/build:$PATH"
mw serve
```

The build uses an installed libghostty-vt 1.0.1 (including the static archive)
if available. Otherwise it downloads and verifies the pinned release and its
Zig dependencies and installs them under `build/ghostty`. Keep that directory
with the build. A CLI-only build needs no Qt: `cargo build --release --locked`
builds Ghostty through the Rust bindings.

## Use

Leave `mw serve` running. In another terminal with the same `PATH`:

```sh
mw new --session Demo --window Development --name Shell
mw new --session Demo --window Development --name Tests -- cargo test
mw list
manyworlds
```

`mw new` prints a box ID and starts in the caller's directory. The default
command is the server's `$SHELL` or `/bin/sh`. After `--`, pass a program and
its arguments directly. For shell syntax use `-- sh -c '…'`.

```sh
mw send 1 'git status' --enter
mw capture 1
mw list --json
mw close 2
```

Commands that exit leave their final screen available until closed. Closing
a live box stops its process. Closing the **app** just disconnects. With
multiple clients the last resize determines the shared box dimensions.

| Qt shortcut | Action |
| --- | --- |
| Ctrl+Shift+N | New session |
| Ctrl+Shift+T | New window |
| Ctrl+Shift+D | New box in this window |
| Ctrl+Shift+C / V | Copy selection / paste |
| Mouse wheel | Scroll terminal history |

## Coding agents

Launch an agent with `mw new --name Agent -- your-agent`. Programs inside a
box inherit `MW_SOCKET`, `MW_BOX_ID`, and `MW_PROTOCOL`. They can use the
[v1 socket protocol](docs/protocol.md) directly or call the CLI on `PATH`:

```sh
mw status working 'Checking the project'
reply=$(mw ask 'Which test suite should I run?')
mw status working "Running $reply"
mw status done 'Tests complete'
```

`mw ask` waits for an inline GUI reply or `mw answer BOX_ID TOKEN 'reply'`.
`mw list` shows the pending token. The reply goes to the requesting agent,
separately from terminal input. A program that just wants attention can use
`mw status waiting 'Review the diff in this box'` and continue using its TUI.

## Development

```sh
# When using the bundled build, reuse its static library:
export GHOSTTY_VT_LIB_DIR="$PWD/build/ghostty/lib"
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
```

For a system Ghostty install, set `GHOSTTY_VT_LIB_DIR` to the directory
containing `libghostty-vt.a` instead. The integration tests start isolated
servers and real PTYs, decode snapshots, and exercise agent request lifetimes.
