mod acp;
mod files;

use std::{
    cell::RefCell,
    collections::BTreeMap,
    fs::{self, OpenOptions, Permissions},
    os::unix::fs::{DirBuilderExt, FileTypeExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    rc::Rc,
};

use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, prelude::BASE64_STANDARD};
use ghostty_vt::{
    Event, Terminal, TerminalOptions,
    fmt::{Formatter, FormatterOptions},
    snapshot,
    style::RgbColor,
    terminal::ColorScheme,
};
use serde_json::{Value, json};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::{UnixListener, UnixStream},
    signal::unix::{SignalKind, signal},
    sync::{broadcast, oneshot, watch},
    task::spawn_local,
};

use crate::{
    protocol::{Direction, Launch, Request, Status, frame},
    pty::{self, Integration, Pty},
};

struct Question {
    token: u32,
    answer: oneshot::Sender<String>,
}

struct WorkspaceBox {
    session: String,
    window: String,
    name: String,
    cwd: PathBuf,
    content: Content,
    tile: Tile,
}

// Independent columns retain the original side-by-side layout. Within a
// column, each letter selects a child of a horizontal (l/r) or vertical
// (t/b) split. Only leaves need storage; clients choose their own ratios.
#[derive(Clone)]
struct Tile {
    column: u64,
    path: String,
}

impl Tile {
    fn column(id: u32) -> Self {
        Self {
            column: u64::from(id) * 2,
            path: String::new(),
        }
    }
}

enum Content {
    Terminal(Box<TerminalBox>),
    Acp(Box<acp::Chat>),
    Directory,
    Preview { path: PathBuf, source: Option<u32> },
}

struct TerminalBox {
    terminal: Terminal,
    pty: Option<Pty>,
    output: broadcast::Sender<Rc<Vec<u8>>>,
    status: Status,
    message: String,
    pending: Option<Question>,
}

impl TerminalBox {
    fn running(&self) -> Result<&Pty> {
        self.pty.as_ref().context("box has exited")
    }

    fn output(&mut self, bytes: &[u8]) {
        self.terminal.vt_write(bytes);
        for event in self.terminal.events() {
            if let Event::PtyWrite(reply) = event
                && let Some(pty) = &self.pty
            {
                let _ = pty.send(reply);
            }
        }
        if self.output.receiver_count() > 0 {
            let _ = self.output.send(Rc::new(frame(json!({
                "event": "output", "data": BASE64_STANDARD.encode(bytes)
            }))));
        }
    }
}

// All Ghostty handles and PTY callbacks live on one LocalSet. No borrow is
// held across socket I/O, including writes to clients that stop reading.
type Shared = Rc<RefCell<Server>>;

struct Server {
    socket: PathBuf,
    boxes: BTreeMap<u32, WorkspaceBox>,
    next_id: u32,
    next_token: u32,
    changed: watch::Sender<()>,
}

impl Server {
    fn chat(&mut self, id: u32) -> Result<&mut acp::Chat> {
        match &mut self.boxes.get_mut(&id).context("unknown box")?.content {
            Content::Acp(chat) => Ok(chat),
            _ => bail!("not an ACP box"),
        }
    }

    fn terminal(&mut self, id: u32) -> Result<&mut TerminalBox> {
        match &mut self.boxes.get_mut(&id).context("unknown box")?.content {
            Content::Terminal(terminal) => Ok(terminal),
            _ => bail!("not a terminal box"),
        }
    }

    fn insert(&mut self, item: WorkspaceBox) -> u32 {
        let id = self.next_id;
        self.boxes.insert(id, item);
        self.next_id += 1;
        id
    }

    fn close(&mut self, id: u32) -> Result<()> {
        let removed = self.boxes.remove(&id).context("unknown box")?;
        let mut tile = removed.tile;
        // A linked preview borrows the column beside its browser. Free that
        // slot for the next preview even if other boxes survive in the column.
        let column = match removed.content {
            Content::Preview {
                source: Some(_), ..
            } => Tile::column(id).column,
            _ => tile.column,
        };
        if tile.path.pop().is_some() {
            // Promote the sibling subtree into the parent, keeping its splits.
            for item in self.boxes.values_mut() {
                if item.tile.column == tile.column {
                    item.tile.column = column;
                    if item.tile.path.starts_with(&tile.path) {
                        item.tile.path.remove(tile.path.len());
                    }
                }
            }
        }
        Ok(())
    }

    fn list(&self) -> Value {
        let boxes: Vec<_> = self
            .boxes
            .iter()
            .map(|(id, b)| {
                let mut info = json!({
                    "id": id, "session": b.session, "window": b.window, "name": b.name,
                    "column": b.tile.column, "tile": b.tile.path,
                    "cwd": b.cwd, "running": false, "status": "idle", "message": "", "token": null,
                });
                match &b.content {
                    Content::Acp(chat) => chat.describe(&mut info),
                    Content::Terminal(t) => {
                        info["kind"] = "terminal".into();
                        info["running"] = t.pty.is_some().into();
                        info["status"] = json!(t.status);
                        info["message"] = json!(t.message);
                        info["token"] = json!(t.pending.as_ref().map(|q| q.token));
                    }
                    Content::Directory => {
                        info["kind"] = "files".into();
                        info["path"] = json!(b.cwd);
                    }
                    Content::Preview { path, source } => {
                        info["kind"] = "preview".into();
                        info["path"] = json!(path);
                        info["source"] = json!(source);
                    }
                }
                info
            })
            .collect();
        json!({"boxes": boxes})
    }

    fn changed(&self) {
        self.changed.send_replace(());
    }

    fn cancel(&mut self, id: u32, token: u32) {
        if let Ok(b) = self.terminal(id)
            && b.pending.as_ref().is_some_and(|q| q.token == token)
        {
            b.pending = None;
            b.status = Status::Idle;
            b.message.clear();
            self.changed();
        }
    }
}

enum Reply {
    Once(Value),
    Watch(watch::Receiver<()>),
    Attach(Value, broadcast::Receiver<Rc<Vec<u8>>>),
    Wait(u32, u32, oneshot::Receiver<String>),
}

fn validate(s: &str, max: usize) -> Result<()> {
    ensure!(
        s.len() <= max && !s.chars().any(char::is_control),
        "invalid text or length"
    );
    Ok(())
}

fn validate_labels(session: &str, window: &str, name: &str) -> Result<()> {
    for label in [session, window, name] {
        validate(label, 128)?;
        ensure!(!label.trim().is_empty(), "empty label");
    }
    Ok(())
}

#[derive(Clone, Copy)]
enum Peer {
    Control,
    Agent(u32),
}

async fn request(state: &Shared, peer: Peer, line: &[u8]) -> Result<Reply> {
    let mut data: Value = serde_json::from_slice(line)?;
    ensure!(data["v"] == 1, "expected protocol v1");
    if let Peer::Agent(id) = peer {
        ensure!(
            matches!(data["op"].as_str(), Some("status" | "ask")),
            "agent channel accepts only status and ask"
        );
        ensure!(data.get("id").is_none(), "agent channel has a fixed box");
        data["id"] = id.into();
    }
    // File I/O can stall on a mount. Resolve paths and read on the blocking
    // pool without holding the workspace borrow or delaying PTY callbacks.
    let mut result = json!({"ok": true});
    let request = serde_json::from_value(data)?;
    let acp = matches!(request, Request::Acp(_));
    match request {
        Request::Files {
            session,
            window,
            name,
            path,
        } => return files::create(state, session, window, name, path).await,
        Request::OpenPath { id, path } => return files::open(state, id, path).await,
        Request::ReadBox { id, hidden, filter } => {
            return files::read(state, id, hidden, filter).await;
        }
        Request::List => return Ok(Reply::Once(state.borrow().list())),
        Request::Watch => return Ok(Reply::Watch(state.borrow().changed.subscribe())),
        Request::Chat { id } => return Ok(state.borrow_mut().chat(id)?.subscribe()),
        Request::Prompt { id, text, files } => {
            let files = acp::check_files(files).await?;
            state.borrow_mut().chat(id)?.prompt(text, &files)?;
        }
        Request::Cancel { id } => state.borrow_mut().chat(id)?.cancel()?,
        Request::Configure { id, option, value } => {
            state.borrow_mut().chat(id)?.configure(option, value)?;
        }
        Request::New(launch) | Request::Acp(launch) => {
            let Launch {
                session,
                window,
                name,
                cwd,
                argv,
                agent,
                split,
            } = launch;
            let mut server = state.borrow_mut();
            let id = server.next_id;
            let name = name.unwrap_or_else(|| {
                if acp {
                    format!("ACP chat {id}")
                } else {
                    format!("Box {id}")
                }
            });
            validate_labels(&session, &window, &name)?;
            if let Some(split) = &split {
                let target = server
                    .boxes
                    .get(&split.target)
                    .context("unknown split target")?;
                ensure!(
                    target.window == window && target.session == session,
                    "split target is in another window"
                );
                ensure!(target.tile.path.len() < 16, "split depth limit reached");
            }
            let cwd = cwd.unwrap_or(std::env::current_dir()?);
            ensure!(cwd.is_absolute(), "cwd must be absolute");
            let content = if acp {
                ensure!(
                    !agent,
                    "ACP and terminal agent modes are mutually exclusive"
                );
                Content::Acp(Box::new(acp::Chat::spawn(state, id, &cwd, &argv)?))
            } else {
                launch_terminal(state, &server.socket, id, &cwd, &argv, agent)?
            };
            // Mutate the layout only after the child was successfully spawned.
            let tile = if let Some(split) = split {
                let target = &mut server.boxes.get_mut(&split.target).unwrap().tile;
                let mut next = target.clone();
                let (first, second) = match split.direction {
                    Direction::Left => ('r', 'l'),
                    Direction::Right => ('l', 'r'),
                    Direction::Up => ('b', 't'),
                    Direction::Down => ('t', 'b'),
                };
                target.path.push(first);
                next.path.push(second);
                next
            } else {
                Tile::column(id)
            };
            server.insert(WorkspaceBox {
                tile,
                session,
                window,
                name,
                cwd,
                content,
            });
            result["id"] = id.into();
        }
        Request::Close { id } => {
            state.borrow_mut().close(id)?;
        }
        Request::Capture { id } => {
            let mut server = state.borrow_mut();
            let mut fmt = Formatter::new(
                &server.terminal(id)?.terminal,
                FormatterOptions::new().with_trim(true),
            )?;
            let bytes = fmt.format_alloc()?;
            return Ok(Reply::Once(json!({"text": std::str::from_utf8(&bytes)?})));
        }
        Request::Attach { id } => {
            let mut server = state.borrow_mut();
            let b = server.terminal(id)?;
            // No await between taking the snapshot and subscribing: the first
            // live byte is exactly the one after the snapshot.
            let bytes = snapshot::encode(&b.terminal)?;
            let snapshot = json!({"event": "snapshot", "data": BASE64_STANDARD.encode(bytes)});
            return Ok(Reply::Attach(snapshot, b.output.subscribe()));
        }
        Request::Input { id, data } => {
            state
                .borrow_mut()
                .terminal(id)?
                .running()?
                .send(BASE64_STANDARD.decode(data)?)?;
            return Ok(Reply::Once(result));
        }
        Request::Resize { id, cols, rows } => {
            let mut server = state.borrow_mut();
            let b = server.terminal(id)?;
            b.running()?.resize(cols, rows)?;
            b.terminal.resize(cols, rows, 0, 0)?;
            let _ = b.output.send(Rc::new(frame(
                json!({"event": "resize", "cols": cols, "rows": rows}),
            )));
            return Ok(Reply::Once(result));
        }
        Request::Status {
            id,
            status,
            message,
        } => {
            validate(&message, 2048)?;
            let mut server = state.borrow_mut();
            let b = server.terminal(id)?;
            b.running()?;
            ensure!(b.pending.is_none(), "question pending");
            b.status = status;
            b.message = message;
        }
        Request::Ask { id, question } => {
            validate(&question, 2048)?;
            ensure!(!question.trim().is_empty(), "empty question");
            let mut server = state.borrow_mut();
            let token = server.next_token;
            server.next_token += 1;
            let b = server.terminal(id)?;
            b.running()?;
            ensure!(b.pending.is_none(), "question pending");
            let (answer, rx) = oneshot::channel();
            b.pending = Some(Question { token, answer });
            b.status = Status::Waiting;
            b.message = question;
            server.changed();
            return Ok(Reply::Wait(id, token, rx));
        }
        Request::Answer { id, token, text } => {
            validate(&text, 4096)?;
            let mut server = state.borrow_mut();
            if let Ok(chat) = server.chat(id) {
                chat.answer(token, &text)?;
                server.changed();
                return Ok(Reply::Once(result));
            }
            let b = server.terminal(id)?;
            ensure!(
                b.pending.as_ref().is_some_and(|q| q.token == token),
                "stale question"
            );
            let q = b.pending.take().unwrap();
            b.status = Status::Working;
            b.message.clear();
            server.changed();
            ensure!(q.answer.send(text).is_ok(), "agent disconnected");
            return Ok(Reply::Once(result));
        }
    }
    state.borrow().changed();
    Ok(Reply::Once(result))
}

fn launch_terminal(
    state: &Shared,
    socket: &Path,
    id: u32,
    cwd: &Path,
    argv: &[String],
    agent: bool,
) -> Result<Content> {
    let mut terminal = Terminal::new(TerminalOptions {
        cols: pty::COLS,
        rows: pty::ROWS,
        max_scrollback: 4_000_000,
    })?;
    terminal.set_continuation_max_bytes(1024 * 1024)?;
    let background = if cfg!(target_os = "macos") {
        "#0e1115"
    } else {
        "#10141c"
    };
    terminal.set_default_bg_color(Some(RgbColor::parse(background)?))?;
    terminal.set_default_fg_color(Some(RgbColor::parse("#dce4ef")?))?;
    terminal.set_color_scheme(Some(ColorScheme::Dark));
    let (integration, channel) = if agent {
        ensure!(!argv.is_empty(), "agent mode requires an explicit command");
        let (host, child) = std::os::unix::net::UnixStream::pair()?;
        host.set_nonblocking(true)?;
        (Integration::Agent(child), Some(UnixStream::from_std(host)?))
    } else {
        (Integration::Control(socket), None)
    };
    let reader = Rc::downgrade(state);
    let exit = reader.clone();
    let mut pty = Pty::spawn(
        id,
        integration,
        cwd,
        argv,
        move |bytes| {
            if let Some(state) = reader.upgrade()
                && let Ok(b) = state.borrow_mut().terminal(id)
            {
                b.output(bytes);
            }
        },
        move |ok, message| {
            if let Some(state) = exit.upgrade() {
                let mut server = state.borrow_mut();
                if let Ok(b) = server.terminal(id) {
                    b.pty = None;
                    b.pending = None;
                    b.status = if ok { Status::Done } else { Status::Failed };
                    b.message = message;
                    server.changed();
                }
            }
        },
    )?;
    if let Some(channel) = channel {
        let state = state.clone();
        pty.run_agent_channel(async move {
            let _ = client(channel, state, Peer::Agent(id)).await;
        });
    }
    Ok(Content::Terminal(Box::new(TerminalBox {
        terminal,
        pty: Some(pty),
        output: broadcast::channel(256).0,
        status: Status::Idle,
        message: String::new(),
        pending: None,
    })))
}

async fn client(stream: UnixStream, state: Shared, peer: Peer) -> Result<()> {
    let (read, mut write) = stream.into_split();
    let mut read = BufReader::new(read);
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = (&mut read).take(65536).read_until(b'\n', &mut line).await?;
        if n == 0 {
            return Ok(());
        }
        if !line.ends_with(b"\n") {
            write
                .write_all(&frame(json!({"error": "incomplete or oversized request"})))
                .await?;
            return Ok(());
        }
        let response = request(&state, peer, &line)
            .await
            .unwrap_or_else(|e| Reply::Once(json!({"error": format!("{e:#}")})));
        match response {
            Reply::Once(value) => write.write_all(&frame(value)).await?,
            Reply::Wait(id, token, rx) => {
                let result = tokio::select! {
                    _ = read.fill_buf() => {
                        state.borrow_mut().cancel(id, token);
                        return Ok(());
                    }
                    answer = rx => match answer {
                        Ok(text) => json!({"text": text}),
                        Err(_) => json!({"error": "box stopped"}),
                    }
                };
                write.write_all(&frame(result)).await?;
                if matches!(peer, Peer::Control) {
                    return Ok(());
                }
            }
            Reply::Watch(mut changes) => loop {
                changes.borrow_and_update();
                let data = frame(state.borrow().list());
                write.write_all(&data).await?;
                tokio::select! {
                    _ = read.fill_buf() => return Ok(()),
                    _ = changes.changed() => {}
                }
            },
            Reply::Attach(snapshot, mut events) => {
                write.write_all(&frame(snapshot)).await?;
                loop {
                    tokio::select! {
                        _ = read.fill_buf() => return Ok(()),
                        data = events.recv() => match data {
                            Ok(bytes) => write.write_all(&bytes).await?,
                            Err(_) => return Ok(()), // Closed or lagged: reconnect for a fresh snapshot.
                        }
                    }
                }
            }
        }
    }
}

fn bind(path: &Path) -> Result<(UnixListener, fs::File)> {
    let dir = path.parent().context("missing socket directory")?;
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)?;
    let mut lock_name = path.as_os_str().to_owned();
    lock_name.push(".lock");
    let lock = OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(lock_name)?;
    lock.try_lock().context("server already running")?;
    if let Ok(meta) = path.symlink_metadata() {
        if !meta.file_type().is_socket() || std::os::unix::net::UnixStream::connect(path).is_ok() {
            bail!("socket path already in use");
        }
        fs::remove_file(path)?;
    }
    let listener = UnixListener::bind(path)?;
    fs::set_permissions(path, Permissions::from_mode(0o600))?;
    Ok((listener, lock))
}

pub async fn serve(socket: PathBuf) -> Result<()> {
    let (listener, _lock) = bind(&socket)?;
    let state = Rc::new(RefCell::new(Server {
        socket: socket.clone(),
        boxes: BTreeMap::new(),
        next_id: 1,
        next_token: 1,
        changed: watch::channel(()).0,
    }));
    let mut terminate = signal(SignalKind::terminate())?;
    eprintln!("Manyworlds listening on {}", socket.display());
    loop {
        tokio::select! {
            _ = terminate.recv() => break,
            _ = tokio::signal::ctrl_c() => break,
            accepted = listener.accept() => {
                let (stream, _) = accepted?;
                if stream.peer_cred()?.uid() == nix::unistd::Uid::effective().as_raw() {
                    spawn_local(client(stream, state.clone(), Peer::Control));
                }
            }
        }
    }
    fs::remove_file(socket)?;
    Ok(())
}
