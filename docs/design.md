# Manyworlds design decisions

Manyworlds is a Linux terminal multiplexer with a direct interface for coding
agents. A shell and an agent should both work with no GUI attached. An agent
should be able to ask a question even if its terminal is printing a build log,
running an editor, or showing nothing.

## Implemented

| Owner | Responsibility |
| --- | --- |
| Rust server | Boxes, PTYs, authoritative libghostty state, question lifetime and replies |
| Qt 6 client | Rendering, selection, focus, window navigation and inline replies |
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

## What to borrow, and where to diverge

These are independent design directions, not additional v1 guarantees.

| Reference | Useful idea | Manyworlds decision |
| --- | --- | --- |
| [rexweb: Linux service](https://github.com/rcarmo/rexweb/blob/main/SPEC.md) | Validate server identity and layout revision before acting on stale state. | Bind agent calls to their originating box now. Add a server instance ID for GUI reconnects before supporting remote hosts. Retain native Ghostty snapshots rather than replaying terminal history in a browser. |
| [Nex: split geometry](https://github.com/huacnlee/nex/blob/main/crates/nex-core/src/layout.rs) | The server owns split structure and relative sizes. | Move the current flat Qt split into a revisioned window tree. Keep keyboard focus and temporary zoom local to each client. A move should preserve the box, PTY and pending question. |
| [Rex Rune: activity list](https://github.com/shuv1337/rex-rune/blob/master/src/app/terminal_list.rs) | Find work by state across sessions. | Build a Qt attention list from `watch` without attaching to hidden terminals. A pending question gets a reply action; a plain `waiting` report just opens its box. |
| [Rex Rune: terminal search](https://github.com/shuv1337/rex-rune/blob/master/src/terminal/search.rs) | Search scrollback with libghostty and highlight matches in the view. | Keep search, scroll position and selection local. Searching must not change the shared PTY or generate agent events. |
| [rexweb: WebKit panes](https://github.com/acoyfellow/rexweb) | A preview can sit alongside the shell it belongs to. | Defer browser embedding. A read-only diff or file preview is a smaller first non-terminal box for Linux. |

## Next checks, in order

1. **Reconnect safely.** Box IDs and question tokens restart at one. A stale
   client must not answer a different question after a server restart, even
   if both numbers match. Verify the server instance before sending input.
2. **Surface decisions.** Show outstanding questions across windows without
   stealing focus. If another client answers first, retire the old reply UI.
3. **Share layout, not focus.** Two clients should see the same split after
   a move, retain their own selected boxes and reject stale drag operations.
   Until then, split ratios are local and the last PTY resize wins.

Keep the custom protocol small. Add typed choices or child tasks when an
integration needs them. A compatibility CLI, terminal-based status reporting
and a plugin marketplace are unnecessary for the direct agent workflow.
