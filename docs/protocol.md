# Manyworlds protocol v1

## Transport

Connect to the Unix stream socket at `MW_SOCKET` (absolute path). The server
exports the resolved path to each child. Default:
`$XDG_RUNTIME_DIR/manyworlds/server.sock`, or
`$HOME/.local/state/manyworlds/server.sock` without `XDG_RUNTIME_DIR`. The
socket is mode `0600` and accepts only the server's effective UID. This is a
per-user control interface: clients can launch commands and control all boxes
on that server. A box ID identifies a terminal, not a permission boundary.

Send one UTF-8 JSON object per line, terminated with LF, at most 65,536 bytes
including LF. Each object in either direction has `"v":1`. Request `op`
selects the operation. Ordinary requests receive one response each, in order;
the connection can be reused. Errors have `{"v":1,"error":"reason"}`.
Unknown operations and versions are errors. Ignore unknown response fields.
The server closes connections on oversized or incomplete lines. Responses,
particularly snapshots, may be larger than requests.

## Agent contract

An agent launched in a box inherits `MW_PROTOCOL=1` and `MW_BOX_ID` (decimal
integer). Use that ID and `MW_SOCKET`; no terminal escape sequences or output
parsing are needed. All examples show individual lines on the wire.

Report activity using `status`. `message` is optional and replaces the previous
message. Status is one of `idle`, `working`, `waiting`, `done`, `failed`.
`waiting` by itself indicates that the program wants the operator's attention.

```json
{"v":1,"op":"status","id":7,"status":"working","message":"Running tests"}
{"v":1,"ok":true}
```

For a response **open a dedicated connection**, send `ask`, and keep both
directions open without sending more bytes. The server marks the box `waiting`
and publishes a non-null question token to watchers. It allows one outstanding
question per box and rejects other `ask` and `status` requests while pending.

```json
{"v":1,"op":"ask","id":7,"question":"Which suite?"}
```

On another connection an operator reads `list` or `watch` and answers with
the exact token (e.g. `12`). Only the first matching answer succeeds.

```json
{"v":1,"op":"answer","id":7,"token":12,"text":"integration"}
{"v":1,"ok":true}
```

The box returns to `working`. The original `ask` receives the following
response, followed by EOF:

```json
{"v":1,"text":"integration"}
```

Disconnecting the requester cancels its question and restores `idle`. Closing
or exiting the box cancels its question with an error. If the connection drops
before a reply arrives, treat the question as unanswered. No reply is written
to the PTY. Questions must be nonblank. Questions and messages are limited to
2,048 UTF-8 bytes, answers to 4,096 bytes. These fields cannot contain control
characters. IDs and tokens are scoped to one server lifetime.

## Session control

| `op` | Fields | Result in addition to `v` |
| --- | --- | --- |
| `new` | `session`, `window`, optional `name`, absolute `cwd`, `argv` string array | `ok:true`, numeric `id` |
| `list` | none | `boxes` array |
| `watch` | none | initial list and replacement lists on changes |
| `capture` | `id` | `text` from Ghostty's plain text formatter |
| `input` | `id`, `data` (standard padded base64 PTY bytes) | `ok:true` when queued |
| `resize` | `id`, `cols` (2–500), `rows` (1–300) | `ok:true` |
| `attach` | `id` | terminal stream described below |
| `close` | `id` | `ok:true` |

`session` and `window` are names. A new pair creates a window; reusing a pair
adds a box. Groups disappear with their last box. Labels are nonblank, at most
128 UTF-8 bytes without control characters. Defaults: `Box ID`, server working
directory, server shell. All boxes initially have 100 columns and 30 rows.
An exited box has `running:false`, a final `done` or `failed` status and an
exit description. It remains readable until `close`.

Example `list` or `watch` response:

```json
{"v":1,"boxes":[{"id":7,"session":"Main","window":"Development","name":"Agent","cwd":"/project","running":true,"status":"waiting","message":"Which suite?","token":12}]}
```

The `token` field is `null` unless `ask` is pending. `watch` is a stream of
current state, not a log; intermediate changes may be coalesced.

## Terminal stream

Use dedicated connections for `watch` and each `attach`. Send no further
requests on them. Send `input` and `resize` over an ordinary connection.
`attach` sends the following ordered events, each with `v:1`:

1. `event:"snapshot"` with `data`: standard base64 libghostty-vt **1.0.1**
   binary snapshot. Decode it with `ghostty_snapshot_decoder_new_buf` and
   `ghostty_snapshot_decoder_decode`. This supplies the screen, scrollback,
   terminal modes and parser continuation.
2. `event:"output"` with `data`: standard base64 raw PTY output since the
   previous event. Pass decoded bytes to `ghostty_terminal_vt_write`.
3. `event:"resize"` with numeric `cols` and `rows`: apply
   `ghostty_terminal_resize` with zero pixel sizes at this point in the stream.

Output and resize events can repeat in any order. The server handles terminal
query replies even with no GUI connected. Clients must not echo those replies
back. If a subscriber falls behind the bounded live buffer or the box is
removed, the stream closes. Check `watch` and reattach to remaining boxes
for a fresh snapshot.
