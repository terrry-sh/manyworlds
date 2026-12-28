# Manyworlds

A Linux and macOS terminal multiplexer for shells and coding agents. One Rust
executable, `mw`, runs the server and provides the CLI. Manyworlds is a Qt 6 desktop
client built with **Qt Quick and QML**. Both use **libghostty-vt** for
terminal state.

A **session** groups named **windows**. Each window displays one or more
resizable **boxes** in horizontal and vertical splits. A box can be a terminal,
an ACP chat, a folder browser, or a file preview. The server owns agent sessions,
open paths and each terminal's process,
screen, scrollback and split placement. Quit the GUI and reconnect later,
even from another GUI on the same account.
Stopping the server ends the sessions; state is in memory.

![Manyworlds on macOS with a shell beside stacked build and test boxes](docs/macos.png)

## Build on macOS

Install the Xcode Command Line Tools and Rust 1.96+ with Cargo. Then:

```sh
brew install cmake qtdeclarative
sh scripts/build-macos.sh
export PATH="$PWD/target/release:$PATH"
open build/macos/Manyworlds.app
```

The script uses Python 3 and Cargo's verified libghostty-vt XCFramework.
The ad-hoc signed app includes `mw` and uses Homebrew Qt (6.9+ for the
expanded title bar) at runtime. It starts a per-user server if needed.
If you set `MW_SOCKET`, start the server on that socket yourself.
Click **Start shell** or run `mw new` in a project directory.

To install the built app and CLI for your account:

```sh
cmake --install build/macos --prefix "$HOME/Applications"
mkdir -p "$HOME/.local/bin"
ln -s "$HOME/Applications/Manyworlds.app/Contents/MacOS/mw" "$HOME/.local/bin/mw"
open "$HOME/Applications/Manyworlds.app"
```

Keep `~/.local/bin` on your `PATH`. To update, quit the app, rebuild and
repeat the `cmake --install` command.

## Build on Linux

Install Rust 1.96+ with Cargo, Zig 0.17.x, a C++20 compiler, CMake 3.21+,
pkg-config, curl, and Qt 6.2+ development files. For example, on Debian with
Rust and Zig already on `PATH`:

```sh
sudo apt install build-essential cmake pkg-config curl libssl-dev fonts-dejavu-core \
    qt6-base-dev qt6-declarative-dev qml6-module-qtqml qml6-module-qtqml-workerscript \
    qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts \
    qml6-module-qtquick-templates qml6-module-qtquick-window qml6-module-qtquick-dialogs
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

On Linux, leave `mw serve` running and launch `manyworlds` in another
terminal with the same `PATH`. On either platform, try this layout:

```sh
shell=$(mw new --name Shell)
build=$(mw new --right-of "$shell" --name Build)
mw new --below "$build" --name Tests -- cargo test
mw list
```

`mw new` prints a box ID and starts in the caller's directory. The default
command is the server's `$SHELL` or `/bin/sh`. After `--`, pass a program and
its arguments directly. For shell syntax use `-- sh -c '…'`.
Use `--left-of`, `--right-of`, `--above` or `--below` with a box ID in
the same `--session` and `--window` (defaults: `Main` and `Terminal`).

```sh
mw send 1 'git status' --enter
mw capture 1
mw list --json
mw close 2
```

Commands that exit leave their final screen available until closed. Closing
a live box stops its process. Closing the **app** just disconnects. With
multiple clients the last resize determines the shared box dimensions.

![Manyworlds on Linux with a shell and a test agent awaiting an inline reply](docs/desktop.png)

| macOS | Linux | Action |
| --- | --- | --- |
| ⌘N | Ctrl+Shift+N | New session |
| ⌘T | Ctrl+Shift+T | New window |
| ⌘D | Ctrl+Shift+D | Split right |
| ⇧⌘D | Ctrl+Shift+S | Split down |
| ⇧⌘ + arrow | Command palette | Split in the given direction |
| ⌘Return | Command palette | Split to fit |
| ⌥⌘ + arrow | Click a box | Move focus |
| ⇧⌘Return | Ctrl+Shift+Return | Zoom or restore a box |
| ⇧⌘P | Ctrl+Shift+P | Search commands and windows |
| ⇧⌘A | Ctrl+Shift+A | New ACP chat |
| ⇧⌘E | Ctrl+Shift+E | Browse files in the focused box's directory |
| ⌘/ | Ctrl+Shift+B | Toggle the sidebar |
| ⌘C / ⌘V | Ctrl+Shift+C / V | Copy selection / paste |
| Mouse wheel | Mouse wheel | Scroll terminal history |

Drag a divider to resize boxes. Double-click a box header to zoom or
restore it. Choose **Balance splits** in the command palette to reset sizes.
Focus, zoom and divider positions are local to the client.

## Files and previews

Click the folder icon or press **⇧⌘E** (Linux: **Ctrl+Shift+E**). From a terminal this starts in
its launch directory. From a browser, **New box** opens a shell in the
folder you're viewing. You can also start without any terminals:

```sh
browser=$(mw files --session Demo --window Development .)
mw open "$browser" src            # Navigate into src
mw open "$browser" main.rs        # Preview alongside the browser
mw files README.md                # Independent preview in Main / Terminal
```

![Folder browser and linked file preview in Manyworlds](docs/files.png)

Double-click or press **Enter** to open a folder or file. Each browser
reuses its own preview. Both are read-only and keep their paths while the
GUI is disconnected. The server reads regular files directly, without a
shell or PTY. Previews show text, formatted JSON, PNG/JPEG images or hex.
[Size limits](docs/protocol.md#file-boxes) keep large files bounded.

| Files shortcut | Action |
| --- | --- |
| ↑ / ↓ | Select an entry |
| Backspace / ← | Go up one directory |
| ⌘L / Ctrl+L | Enter a relative or absolute path |
| / or ⌘F / Ctrl+F | Filter names; Esc clears the filter |
| ⇧⌘. / Ctrl+H | Toggle hidden entries |
| Y | Copy the selected path from the list |
| F5 | Refresh the browser or preview |
| Esc in a linked preview | Return to its browser |

## Coding agents

### ACP chat boxes

Click the chat icon or choose **New ACP chat** in the command palette.
Enter the command for an installed, authenticated
[Agent Client Protocol](https://agentclientprotocol.com/) agent and select
its working directory. For example, enter `opencode acp` or launch from
your project directory:

```sh
mw new --acp --name Review -- opencode acp
```

The server runs the command directly over stdin/stdout, without a shell or
terminal. Use an absolute executable path if the server's `PATH` differs
from your shell's, especially when launching from Finder. In the dialog,
double-quote paths with spaces.

Press **Enter** to send or **Shift+Enter** for a new line. Replies render
as Markdown. Use **Copy** on a highlighted code block to copy its source.
Click a tool card to inspect the input, output and any file changes. When
the agent supplies a proposed edit, its diff opens automatically so you
can review it before answering a permission request. Requests also appear
under **Needs attention**. Click **Stop** to cancel a turn.

Use the sliders button beside the paperclip to change the model, mode or
other settings offered by the agent between turns. If the agent publishes
a plan, the checklist above the chat tracks its progress. Click its header
to collapse it.

Switching windows or quitting the GUI keeps the session and recent messages
on the server. Closing the box stops the agent.

Click the paperclip or drop up to 16 files onto the chat to
[add context](docs/acp-context.png).
Remove a file with its **×** before sending. Each attachment becomes a local
ACP resource link, so the agent can read the file using its own tools.
From the CLI, use `mw prompt BOX_ID 'Explain the setup' --file README.md`
and repeat `--file` for more files.

![ACP chat with a live plan, Python snippet and proposed edit](docs/acp.png)

To try it without an account, launch the local test agent from this repository:
`mw new --acp -- python3 tests/acp_agent.py`. Send `Add a greeting` to
simulate an edit and permission request without changing a file.

### Terminal integrations

For the Manyworlds direct channel, launch `mw new --agent -- your-agent`. The agent
gets a connected Unix socket in `MW_AGENT_FD`. Send `status` and `ask` as
newline-delimited JSON on that socket. The server knows which box owns it.
No terminal output, keystrokes or CLI subprocesses carry the conversation.
See the [direct protocol and Python example](docs/protocol.md#direct-agent-channel).

For ordinary shells and scripts, `mw new` still exports `MW_SOCKET`,
`MW_BOX_ID`, and `MW_PROTOCOL`. These programs can use the full
[v1 control socket](docs/protocol.md) or call the CLI on `PATH`:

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

The **Needs attention** section of the sidebar shows waiting boxes across
all sessions. Select a question to jump to its reply field, or a waiting
status to focus that terminal.

See [design decisions](docs/design.md) for the boundaries between agent
messages, terminal streams, and the desktop client.

## Development

Install [mise](https://mise.jdx.dev/getting-started.html). On macOS, install
Homebrew and the Xcode Command Line Tools first (`xcode-select --install`).
From the repository root:

```sh
mise trust
mise install just
mise exec -- just deps
mise exec -- just dev
```

`just deps` installs the tools in `mise.toml` and the native packages via
Homebrew on macOS or APT on Debian and Ubuntu. On other Linux distributions,
install the native equivalents from [Build on Linux](#build-on-linux) with
your package manager, then run `mise install`.

If mise is activated in your shell, run `just` directly instead of
`mise exec -- just`. You can also use your own toolchain and run `just`
without mise. Run `just` to list commands.
`just build` uses the platform build script above. For an isolated workspace,
run `just dev`: it builds the app, starts a temporary server and opens the
desktop. Closing that desktop ends only the temporary sessions.

| Command | Purpose |
| --- | --- |
| `just deps` | Install development tools and native packages. |
| `just run` | Build and launch the desktop. On Linux, start `just serve` in another terminal first. |
| `just gui` | Launch the existing desktop build. |
| `just cli` | Build the release server and CLI without Qt. |
| `just mw list --json` | Run the CLI against the default server or `MW_SOCKET`. |
| `just test` | Run all Rust tests, or pass a filter such as `just test splits`. |
| `just fmt` | Format Rust sources. |
| `just check` | Check formatting, run Clippy and ShellCheck, then run the tests. |
| `just clean` | Clean Cargo and CMake build products. |

The recipes reuse the bundled Linux Ghostty library when present. To run
the Rust checks directly:

```sh
# Linux only: when using the bundled build, reuse its static library:
export GHOSTTY_VT_LIB_DIR="$PWD/build/ghostty/lib"
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
```

For a system Ghostty install, set `GHOSTTY_VT_LIB_DIR` to the directory
containing `libghostty-vt.a` instead. The integration tests start isolated
servers and real PTYs, decode snapshots, and exercise agent request lifetimes.
The ACP integration test uses Python 3.
