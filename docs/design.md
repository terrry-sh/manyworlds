# Manyworlds design decisions

Manyworlds is a Linux and macOS terminal multiplexer with a direct interface for coding
agents. A shell and an agent should both work with no GUI attached. An agent
should be able to ask a question even if its terminal is printing a build log,
running an editor, or showing nothing.

## Implemented

| Owner | Responsibility |
| --- | --- |
| Rust server | Boxes, split structure, filesystem paths and reads, PTYs, authoritative libghostty state, question lifetime and replies |
| Qt Quick / QML | Split geometry, focus, zoom, command palette, window navigation, attention list and inline replies |
| Qt C++ | Socket connections, workspace model, terminal rendering, selection and input |
| `mw` CLI | Start the server and operate the same boxes as the GUI |
| Agent | Declare activity and ask questions over a connected, box-bound socket |

The terminal stream is for the program's display and interactive input. **No
agent messages travel over the terminal.** A log line or escape sequence
cannot request a decision. `mw send` is ordinary keyboard input, never an
answer. A question is answered once, by token, through the server. Native
agents can reuse the same socket for multiple questions.

The agent connection deliberately exposes fewer operations than the user's
control API. Shell scripts can still use `mw status` and `mw ask` through
that API. Both paths update the same state; the GUI observes it via `watch`.

## Desktop rendering

The executable embeds the QML files. `Workspace` exposes the selected
window as a list model and updates existing rows by box ID. A status change
doesn't recreate a terminal or erase an in-progress reply. The sidebar uses
the same workspace snapshot, so it can show questions from other windows
without opening their terminal streams.

The server sends the column and split path of each box. `Tiles.js` builds
a tree from that snapshot and assigns rectangles to the existing delegates.
Splitting, dragging a divider and zooming keep their streams attached.
Each client chooses its own divider ratios. Closing a box promotes its
sibling subtree; a failed process launch leaves the layout intact.

On macOS the Qt client uses a unified title bar, compact sidebar and
Command shortcuts. The app bundle starts a detached `mw serve` on demand.
The CLI and desktop share the same socket and session lifetime.

Each `Terminal` is a `QQuickItem`. On the GUI thread it decodes the initial
snapshot, applies output to libghostty and coalesces updates once per frame.
`QPainter` rasterizes dirty rows using cached text. During scene graph sync,
the item replaces only the changed row textures. Qt Quick composites the
rows and the QML cursor using the selected graphics backend.

The box loader selects a terminal, ACP chat or native file view. An ACP
box runs one child process with piped stdin/stdout. The server owns the
JSON-RPC session, prompt lifetime and bounded transcript. The `chat`
subscription carries text and tool updates independently of `watch`, so
streaming tokens don't refresh the entire workspace. Permission choices
use the same box and token checks as direct agent questions.

For file boxes, the server resolves paths and performs bounded reads on
Tokio's blocking pool.
Each visible file view uses its own connection for `read_box` and watches
its local path for changes. The UI coalesces refreshes and drops superseded
responses. Browser navigation and the linked preview survive client
disconnects without allocating a PTY or a Ghostty terminal.

## What to borrow, and where to diverge

These are independent design directions, not additional v1 guarantees.

| Reference | Useful idea | Manyworlds decision |
| --- | --- | --- |
| [rexweb: Linux service](https://github.com/rcarmo/rexweb/blob/main/SPEC.md) | Validate server identity and layout revision before acting on stale state. | Bind agent calls to their originating box now. Add a server instance ID for GUI reconnects before supporting remote hosts. Retain native Ghostty snapshots rather than replaying terminal history in a browser. |
| [Nex: split geometry](https://github.com/huacnlee/nex/blob/main/crates/nex-core/src/layout.rs) | The server owns split structure and relative sizes. | Share the structure and let clients fit it to their own displays. A future move should preserve the box, PTY and pending question. |
| [Rex Rune: activity list](https://github.com/shuv1337/rex-rune/blob/master/src/app/terminal_list.rs) | Find work by state across sessions. | The sidebar opens a pending question in its reply field; a plain `waiting` report just opens its box. |
| [Rex Rune: terminal search](https://github.com/shuv1337/rex-rune/blob/master/src/terminal/search.rs) | Search scrollback with libghostty and highlight matches in the view. | Keep search, scroll position and selection local. Searching must not change the shared PTY or generate agent events. |
| [rexweb: WebKit panes](https://github.com/acoyfellow/rexweb) | A preview can sit alongside the shell it belongs to. | Defer web embedding. The first non-terminal boxes are a folder browser and a read-only file preview. |

## Next checks, in order

1. **Reconnect safely.** Box IDs and question tokens restart at one. A stale
   client must not answer a different question after a server restart, even
   if both numbers match. Verify the server instance before sending input.
2. **Share layout, not focus.** Two clients should see the same split after
   a move, retain their own selected boxes and reject stale drag operations.
   Until then, split ratios are local and the last PTY resize wins.

Keep the custom protocol small. Add typed choices or child tasks when an
integration needs them. A compatibility CLI, terminal-based status reporting
and a plugin marketplace are unnecessary for the direct agent workflow.
