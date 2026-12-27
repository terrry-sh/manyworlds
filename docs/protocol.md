# Manyworlds protocol v1

## Transport

The control API uses the Unix stream socket at `MW_SOCKET` (absolute path).
The server exports the resolved path to ordinary boxes. Default:
`$XDG_RUNTIME_DIR/manyworlds/server.sock`, or
`$HOME/.local/state/manyworlds/server.sock` without `XDG_RUNTIME_DIR`. The
socket is mode `0600` and accepts only the server's effective UID. This is a
per-user control interface: clients can launch commands and control all boxes
on that server. A box ID identifies a workspace item, not a permission boundary.

Send one UTF-8 JSON object per line, terminated with LF, at most 65,536 bytes
including LF. Each object in either direction has `"v":1`. Request `op`
selects the operation. Ordinary requests receive one response each, in order;
the connection can be reused. Errors have `{"v":1,"error":"reason"}`.
Unknown operations and versions are errors. Ignore unknown response fields.
The server closes connections on oversized or incomplete lines. Responses,
particularly snapshots, may be larger than requests.

## Direct agent channel

Use `mw new --agent -- your-agent` or set `"agent":true` on `new` with an
explicit command. The server creates a Unix socket pair before launch. The
agent inherits one connected, blocking, full-duplex socket and receives its
decimal file descriptor as `MW_AGENT_FD`, plus `MW_PROTOCOL=1` and `MW_BOX_ID`.
`MW_SOCKET` is omitted. Fail explicitly if the descriptor is missing; do not
fall back to terminal I/O. Mark the descriptor non-inheritable before spawning
helpers so they cannot accidentally consume a reply.

The framing above applies. Only `status` and `ask` are accepted. **Omit `id`**:
the server binds the channel to the launched box and rejects explicit IDs.
Send one request at a time. An `ask` blocks until answered; sending more data
while it is pending cancels the question and ends the channel. After a reply,
reuse the same socket. EOF means the channel has ended. Closing the channel
cancels a pending question; closing the box or exiting the process ends the
channel. Disconnecting the GUI does neither.

This limits the API available on the inherited descriptor. It is not an OS
sandbox: a process with the user's privileges may separately be able to open
the control socket.

Example using only Python's standard library:

```python
import json
import os
import socket

fd = int(os.environ["MW_AGENT_FD"])
os.set_inheritable(fd, False)
channel = socket.socket(fileno=fd)
replies = channel.makefile("rb")

def request(op, **fields):
    data = json.dumps({"v": 1, "op": op, **fields}).encode() + b"\n"
    channel.sendall(data)
    line = replies.readline()
    if not line:
        raise ConnectionError("agent channel closed")
    reply = json.loads(line)
    if reply.get("v") != 1 or "error" in reply:
        raise RuntimeError(reply.get("error", "unexpected protocol version"))
    return reply

request("status", status="working", message="Checking project")
suite = request("ask", question="Which suite?")["text"]
request("status", status="working", message="Preparing tests")
```

## Status and question semantics

These apply to both transports. The wire examples below use the **control**
socket, where the box `id` is required. Ordinary programs get it from
`MW_BOX_ID`. The CLI and Qt client answer questions on this socket regardless
of how the question was asked.

Report activity using `status`. `message` is optional and replaces the previous
message. Status is one of `idle`, `working`, `waiting`, `done`, `failed`.
`waiting` by itself indicates that the program wants the operator's attention.

```json
{"v":1,"op":"status","id":7,"status":"working","message":"Running tests"}
{"v":1,"ok":true}
```

On the control socket **open a dedicated connection**, send `ask`, and keep both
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
response, followed by EOF on the control socket only:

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
| `new` | `session`, `window`, optional `name`, absolute `cwd`, `argv` string array, `agent` boolean (default false), `split` object | `ok:true`, numeric `id` |
| `acp` | same placement fields as `new`, required nonempty `argv`, no `agent:true` | `ok:true`, numeric `id` |
| `chat` | ACP box `id` | history and live chat stream described below |
| `prompt` | ACP box `id`, nonblank `text`, optional `files` array of absolute paths | `ok:true` when queued |
| `configure` | ACP box `id`, `option` ID, `value` ID | `ok:true` when queued |
| `cancel` | ACP box `id` | `ok:true` when cancellation is queued |
| `files` | `session`, `window`, absolute `path`, optional `name` | `ok:true`, new browser or preview `id` |
| `open_path` | browser `id`, `path` relative to the browser or absolute | `ok:true`, browser or linked preview `id` |
| `read_box` | file box `id`, optional `filter` string and `hidden` boolean | listing or preview described below |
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
directory, server shell. Terminal boxes initially have 100 columns and 30 rows.
An exited box has `running:false`, a final `done` or `failed` status and an
exit description. It remains readable until `close`.

Example `list` or `watch` response:

```json
{"v":1,"boxes":[{"id":7,"kind":"terminal","session":"Main","window":"Development","name":"Agent","cwd":"/project","column":14,"tile":"","running":true,"status":"waiting","message":"Which suite?","token":12}]}
```

The `token` field is `null` unless `ask` or an ACP permission is pending. `watch` is a stream of
current state, not a log; intermediate changes may be coalesced.

### Layout

Without `split`, `new` adds an independent column. To split a box, provide
its ID in the same session and window and a direction (`left`, `right`,
`up` or `down`). The new terminal or ACP chat occupies the requested side.

```json
{"v":1,"op":"new","session":"Main","window":"Development","cwd":"/project","split":{"target":7,"direction":"right"}}
{"v":1,"ok":true,"id":8}
```

Group the current window's boxes by numeric `column`, in ascending order.
Within each column, `tile` is the path from the root to a leaf: `l`/`r`
for left/right and `t`/`b` for top/bottom. An unsplit root has path `""`.
Splitting the right box above again, downward, yields `l`, `rt`, `rb`.
At most 16 nested splits are allowed. Closing a leaf promotes its sibling
subtree. Read the whole replacement list after changes; column numbers
and paths can change while IDs stay stable. Divider ratios and zoom are
client-local. A linked file preview gets a column just after its browser.

## ACP chat boxes

`acp` launches an Agent Client Protocol v1 process with pipes. A successful
launch returns the ID immediately. `list` and `watch` show `kind:"acp"`,
`running`, `ready` (accepts a prompt) and `canCancel` (turn in progress).
The server performs `initialize` and `session/new` with the box's absolute
working directory, no MCP servers and no optional client capabilities.
Use an agent configured for authentication outside the client. Startup
has a 60-second deadline. ACP messages are limited to 4 MiB per line.

```json
{"v":1,"op":"acp","session":"Main","window":"Chat","cwd":"/project","argv":["opencode","acp"]}
{"v":1,"ok":true,"id":9}
```

Subscribe on a dedicated connection. `history` replaces the local transcript.
`message` sets a zero-based index (append at the end); `append` adds text to
the last row; `remove` drops the first row. Reconnect for a fresh snapshot
if the stream drops. The server retains up to 256 rows, splitting long
messages at 16 KiB UTF-8 boundaries.

```json
{"v":1,"op":"chat","id":9}
{"v":1,"event":"history","messages":[]}
{"v":1,"event":"message","index":0,"message":{"role":"user","text":"Hello","status":""}}
{"v":1,"event":"message","index":1,"message":{"role":"agent","text":"Hi","status":""}}
{"v":1,"event":"append","text":"!"}
```

`history` also contains `options` and `plan`. Subsequent `config` and
`plan` events replace the corresponding arrays. Each plan step has
`text` and `status`. Each select option has `id`, `name`, `current` and
`choices` (`name`, `value`). Use `configure` while ready, for example
`{"v":1,"op":"configure","id":9,"option":"model","value":"fast"}`.
The server accepts only advertised values and publishes the confirmed
configuration, including any dependent settings. Errors appear in the
transcript. Modern `configOptions` take precedence over legacy modes
and models.

Tool rows include `kind`, `input`, `output`, textual `result` and `diffs`.
Each diff contains `path`, unified `patch`, `added` and `removed` counts,
`created` and `truncated`. A status-only update preserves prior details;
new ACP `content` replaces the result and diffs. Per tool, each text field
has an 8 KiB preview, and up to 16 edits share a 256 KiB source budget
and 32 KiB of patches. The preview compares the agent's supplied texts;
it does not read or modify the target path.

On a separate connection, send `{"v":1,"op":"prompt","id":9,"text":"Hello"}`.
Supply `files` to include up to 16 local regular files. For example,
`"files":["/project/plan v2.md"]` adds a `resource_link` block with
`name:"plan v2.md"` and `uri:"file:///project/plan%20v2.md"` after the
text block. File contents are not embedded. A `context` row records the
paths in the transcript. Invalid attachments reject the entire prompt.

Only one turn runs at a time. The server forwards text, tracks tool
titles and statuses, and reports errors in the transcript. For a permission
request `watch` shows `status:"waiting"`, `message`, `token` and `options`
with `name`, `kind` and `optionId`. Send `answer` with that token and the
exact `optionId` as `text`. Pending requests are shown one at a time.
`cancel` sends `session/cancel` and dismisses pending permissions; wait
for `ready:true` before prompting again. The agent session lasts until
the process exits or the box closes. Terminal operations reject ACP IDs.

## File boxes

`list` and `watch` include `kind`: `terminal` (also the default if absent),
`files` (directory), or `preview` (regular file). File boxes have `path`,
`running:false`, `status:"idle"`, an empty message and no question. Their
`cwd` is the directory being browsed or the file's parent. They reject
terminal and agent operations. All three file operations use the control
socket, never `MW_AGENT_FD`.

```json
{"v":1,"op":"files","session":"Main","window":"Development","path":"/project"}
{"v":1,"ok":true,"id":8}
{"v":1,"op":"read_box","id":8,"filter":"main"}
{"v":1,"path":"/project","entries":[{"name":"main.rs","directory":false,"link":false,"size":12}],"truncated":false,"skipped":0}
{"v":1,"op":"open_path","id":8,"path":"main.rs"}
{"v":1,"ok":true,"id":9}
{"v":1,"op":"read_box","id":9}
{"v":1,"path":"/project/main.rs","format":"text","size":12,"text":"fn main() {}","truncated":false}
```

Paths are UTF-8 on the server host. Opening a path resolves symlinks.
`open_path` changes the browser directory in place or creates/reuses its
linked preview. A preview's `source` is the browser ID or `null` for an
independent preview. Closing either leaves the other open. These paths
are shared workspace state; filters and selections are local to a client.

`read_box` is a one-shot read. File contents are never part of `watch`.
Directory listings hide dotfiles unless `hidden:true`, match `filter` as a
case-insensitive substring, and sort folders first. `size` is in bytes or
`null` for non-regular entries. `skipped` counts non-UTF-8 names encountered.
At most 2,000 matching entries are returned; narrow the filter if `truncated`.

Previews include `size` in bytes and `format`. `text`, `json` and `hex`
return a `text` string and a `truncated` flag. Text is limited to 128 KiB
on a UTF-8 boundary. Valid `.json` files are pretty-printed if they fit.
`png` and `jpeg` return standard base64 `data` for images up to 2 MiB.
Other binary files and larger images show up to 4 KiB as hex.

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
