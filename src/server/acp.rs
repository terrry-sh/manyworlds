//! One ACP v1 stdio session per chat. The process and history belong to the
//! workspace; GUI subscribers can come and go independently of a prompt.
mod config;
mod tool;

use std::{
    collections::VecDeque,
    path::{Path, PathBuf},
    process::Stdio,
    rc::Rc,
    time::Duration,
};

use anyhow::{Context, Result, bail, ensure};
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    process::Command,
    sync::{broadcast, mpsc},
    task::JoinSet,
    time::{Instant, timeout_at},
};

use super::{Reply, Shared, frame, validate};

// Check metadata off the server loop. ACP resource links identify files;
// the client doesn't read or embed their contents.
pub(super) async fn check_files(files: Vec<PathBuf>) -> Result<Vec<PathBuf>> {
    if files.is_empty() {
        return Ok(files);
    }
    ensure!(files.len() <= 16, "attach at most 16 files");
    tokio::task::spawn_blocking(move || {
        for path in &files {
            ensure!(path.is_absolute(), "attachment path must be absolute");
            ensure!(path.is_file(), "not a regular file: {}", path.display());
        }
        Ok(files)
    })
    .await?
}

#[derive(PartialEq)]
enum Phase {
    Starting,
    Ready,
    Configuring { option: String, value: String },
    Prompting,
    Stopping,
    Exited,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Choice {
    option_id: String,
    name: String,
    kind: String,
}

struct Permission {
    id: Value,
    token: u32,
    title: String,
    options: Vec<Choice>,
}

#[derive(Serialize)]
struct Message {
    role: &'static str,
    text: String,
    status: String,
    #[serde(flatten)]
    tool: Option<tool::Tool>,
    #[serde(skip)]
    key: Option<String>,
}

pub(super) struct Chat {
    phase: Phase,
    session: String,
    request_id: u64,
    permissions: VecDeque<Permission>,
    options: Vec<config::Select>,
    plan: Vec<Value>,
    history: VecDeque<Message>,
    output: broadcast::Sender<Rc<Vec<u8>>>,
    input: mpsc::Sender<Value>,
    tasks: JoinSet<()>,
}

impl Chat {
    pub fn spawn(state: &Shared, id: u32, cwd: &Path, argv: &[String]) -> Result<Self> {
        let (program, args) = argv
            .split_first()
            .context("ACP requires an explicit command")?;
        let mut child = Command::new(program)
            .args(args)
            .current_dir(cwd)
            .env_remove("MW_AGENT_FD")
            .env_remove("MW_SOCKET")
            .env_remove("MW_BOX_ID")
            .env_remove("MW_PROTOCOL")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .with_context(|| format!("launch ACP agent {program}"))?;
        let mut stdin = child.stdin.take().unwrap();
        let mut stdout = BufReader::new(child.stdout.take().unwrap());
        let (input, mut rx) = mpsc::channel::<Value>(32);
        let mut chat = Self {
            phase: Phase::Starting,
            session: String::new(),
            request_id: 1,
            permissions: VecDeque::new(),
            options: Vec::new(),
            plan: Vec::new(),
            history: VecDeque::new(),
            output: broadcast::channel(128).0,
            input,
            tasks: JoinSet::new(),
        };
        chat.send(
            json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{
                "protocolVersion":1, "clientCapabilities":{},
                "clientInfo":{"name":"manyworlds","version":env!("CARGO_PKG_VERSION")}
            }}),
        )?;
        let state = Rc::downgrade(state);
        let cwd = cwd.to_owned();
        chat.tasks.spawn_local(async move {
            let write = async {
                while let Some(packet) = rx.recv().await {
                    let mut bytes = serde_json::to_vec(&packet)?;
                    bytes.push(b'\n');
                    stdin
                        .write_all(&bytes)
                        .await
                        .context("write to ACP agent")?;
                }
                Ok::<_, anyhow::Error>(())
            };
            let read = async {
                let deadline = Instant::now() + Duration::from_secs(60);
                let mut starting = true;
                let mut line = Vec::new();
                loop {
                    line.clear();
                    let mut limited = (&mut stdout).take(4 * 1024 * 1024);
                    let next = limited.read_until(b'\n', &mut line);
                    if starting {
                        timeout_at(deadline, next)
                            .await
                            .context("ACP startup timed out")??;
                    } else {
                        next.await?;
                    }
                    ensure!(!line.is_empty(), "ACP agent disconnected");
                    ensure!(line.ends_with(b"\n"), "incomplete or oversized ACP message");
                    let packet: Value =
                        serde_json::from_slice(&line).context("invalid ACP JSON")?;
                    ensure!(packet["jsonrpc"] == "2.0", "expected ACP JSON-RPC 2.0");
                    let Some(state) = state.upgrade() else {
                        return Ok(());
                    };
                    let mut server = state.borrow_mut();
                    let mut next_token = server.next_token;
                    let chat = server.chat(id)?;
                    let changed = chat.receive(&packet, &cwd, &mut next_token)?;
                    starting = chat.phase == Phase::Starting;
                    server.next_token = next_token;
                    if changed {
                        server.changed();
                    }
                }
            };
            let result = tokio::select! { result = read => result, result = write => result };
            drop(child);
            if let Some(state) = state.upgrade() {
                let mut server = state.borrow_mut();
                if let Ok(chat) = server.chat(id) {
                    chat.finish_tools("failed");
                    chat.phase = Phase::Exited;
                    chat.permissions.clear();
                    if let Err(error) = result {
                        chat.message("error", &format!("{error:#}"), None);
                    }
                    server.changed();
                }
            }
        });
        Ok(chat)
    }

    pub fn describe(&self, info: &mut Value) {
        info["kind"] = "acp".into();
        info["running"] = (self.phase != Phase::Exited).into();
        info["ready"] = (self.phase == Phase::Ready).into();
        info["canCancel"] = (self.phase == Phase::Prompting).into();
        info["status"] = match self.phase {
            Phase::Ready => "idle",
            Phase::Exited => "failed",
            _ => "working",
        }
        .into();
        if let Some(p) = self.permissions.front() {
            info["status"] = "waiting".into();
            info["message"] = json!(p.title);
            info["token"] = p.token.into();
            info["options"] = json!(p.options);
        }
    }

    pub fn subscribe(&self) -> Reply {
        Reply::Attach(
            json!({"event":"history","messages":self.history,"options":self.options,"plan":self.plan}),
            self.output.subscribe(),
        )
    }

    fn send(&self, packet: Value) -> Result<()> {
        self.input.try_send(packet).context("ACP input unavailable")
    }

    pub fn configure(&mut self, option: String, value: String) -> Result<()> {
        ensure!(self.phase == Phase::Ready, "ACP agent is not ready");
        let select = self
            .options
            .iter()
            .find(|s| s.id == option)
            .context("unknown ACP setting")?;
        ensure!(select.allows(&value), "unknown ACP setting value");
        self.request_id += 1;
        self.send(select.request(&self.session, &value, self.request_id))?;
        self.phase = Phase::Configuring { option, value };
        Ok(())
    }

    fn publish_options(&self) {
        self.emit(json!({"event":"config", "options":self.options}));
    }

    pub fn prompt(&mut self, text: String, files: &[PathBuf]) -> Result<()> {
        ensure!(self.phase == Phase::Ready, "ACP agent is not ready");
        ensure!(!text.trim().is_empty(), "empty prompt");
        let mut prompt = vec![json!({"type":"text","text":text})];
        let mut paths = Vec::new();
        for path in files {
            let file = path.to_str().context("attachment path is not UTF-8")?;
            let name = path.file_name().context("missing attachment name")?;
            const ESCAPE: percent_encoding::AsciiSet = NON_ALPHANUMERIC
                .remove(b'/')
                .remove(b'-')
                .remove(b'_')
                .remove(b'.')
                .remove(b'~');
            let uri = format!("file://{}", utf8_percent_encode(file, &ESCAPE));
            prompt.push(json!({"type":"resource_link", "name":name.to_string_lossy(), "uri":uri}));
            paths.push(file);
        }
        self.request_id += 1;
        self.send(
            json!({"jsonrpc":"2.0","id":self.request_id,"method":"session/prompt",
            "params":{"sessionId":self.session,"prompt":prompt}}),
        )?;
        self.phase = Phase::Prompting;
        self.message("user", &text, None);
        if !paths.is_empty() {
            self.message("context", &paths.join("\n"), None);
        }
        Ok(())
    }

    pub fn cancel(&mut self) -> Result<()> {
        ensure!(self.phase == Phase::Prompting, "no active ACP turn");
        ensure!(
            self.input.capacity() > self.permissions.len(),
            "ACP input busy"
        );
        self.send(
            json!({"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":self.session}}),
        )?;
        self.phase = Phase::Stopping;
        self.finish_tools("cancelled");
        self.dismiss_permissions()
    }

    fn dismiss_permissions(&mut self) -> Result<()> {
        while let Some(p) = self.permissions.front() {
            self.send(cancelled(&p.id))?;
            self.permissions.pop_front();
        }
        Ok(())
    }

    pub fn answer(&mut self, token: u32, choice: &str) -> Result<()> {
        let p = self
            .permissions
            .front()
            .filter(|p| p.token == token)
            .context("stale permission")?;
        let selected = p
            .options
            .iter()
            .find(|o| o.option_id == choice)
            .context("unknown permission option")?;
        self.send(json!({"jsonrpc":"2.0","id":p.id,"result":{
            "outcome":{"outcome":"selected","optionId":choice}
        }}))?;
        let label = format!("{} · {}", p.title, selected.name);
        self.permissions.pop_front();
        self.message("permission", &label, None);
        Ok(())
    }

    // Only metadata changes wake workspace watchers. Text deltas travel on
    // the chat stream, including when another GUI submitted the prompt.
    fn receive(&mut self, packet: &Value, cwd: &Path, next_token: &mut u32) -> Result<bool> {
        let id = &packet["id"];
        if let Some(method) = packet["method"].as_str() {
            let params = &packet["params"];
            let ours = !self.session.is_empty() && params["sessionId"] == self.session;
            if id.is_null() {
                if ours && method == "session/update" {
                    self.update(&params["update"]);
                }
            } else if method == "session/request_permission" {
                if ours
                    && self.phase == Phase::Prompting
                    && self.permissions.len() < 8
                    && let Ok(permission) = permission(id, params, *next_token)
                {
                    *next_token += 1;
                    // Some agents only send the proposed edit with the
                    // permission request. Make it reviewable before answering.
                    self.tool_update(&params["toolCall"]);
                    self.permissions.push_back(permission);
                    return Ok(true);
                }
                self.send(cancelled(id))?;
            } else {
                self.send(json!({"jsonrpc":"2.0","id":id,"error":{"code":-32601,"message":"Method not found"}}))?;
            }
            return Ok(false);
        }
        ensure!(
            id == self.request_id && self.phase != Phase::Ready,
            "unexpected ACP response"
        );
        let result = &packet["result"];
        let error = packet["error"]["message"].as_str();
        if self.phase == Phase::Starting {
            if let Some(error) = error {
                bail!("ACP startup: {error}");
            }
            if self.request_id == 1 {
                ensure!(result["protocolVersion"] == 1, "unsupported ACP version");
                self.request_id = 2;
                self.send(json!({"jsonrpc":"2.0","id":2,"method":"session/new",
                    "params":{"cwd":cwd,"mcpServers":[]}}))?;
                return Ok(false);
            }
            self.session = result["sessionId"]
                .as_str()
                .filter(|s| !s.is_empty())
                .context("missing ACP session ID")?
                .to_owned();
            self.options = config::options(result);
            self.publish_options();
        } else if let Phase::Configuring { option, value } = &self.phase {
            if let Some(error) = error {
                self.message("error", error, None);
            } else if result["configOptions"].is_array() {
                self.options = config::options(result);
            } else if let Some(select) = self
                .options
                .iter_mut()
                .find(|s| s.legacy && s.id == *option)
            {
                select.current.clone_from(value);
            } else {
                self.message("error", "Agent did not confirm its settings", None);
            }
            self.publish_options();
        } else {
            self.dismiss_permissions()?;
            if let Some(error) = error {
                self.finish_tools("failed");
                self.message("error", error, None);
            } else {
                match result["stopReason"].as_str() {
                    Some("end_turn") => {}
                    Some("cancelled") => {
                        self.finish_tools("cancelled");
                        self.message("notice", "Stopped", None);
                    }
                    Some(reason) => self.message("notice", &format!("Turn ended: {reason}"), None),
                    None => bail!("missing ACP stop reason"),
                }
            }
        }
        self.phase = Phase::Ready;
        Ok(true)
    }

    fn finish_tools(&mut self, status: &str) {
        for index in (0..self.history.len()).rev() {
            let row = &mut self.history[index];
            if row.role == "user" {
                break;
            }
            if row.role == "tool" && matches!(row.status.as_str(), "" | "pending" | "in_progress") {
                row.status = status.to_owned();
                self.publish(index);
            }
        }
    }

    fn update(&mut self, update: &Value) {
        match update["sessionUpdate"].as_str() {
            Some("config_option_update") if update["configOptions"].is_array() => {
                self.options = config::options(update);
                self.publish_options();
            }
            Some("current_mode_update") => {
                if let Some(mode) = self.options.iter_mut().find(|s| s.legacy && s.id == "mode")
                    && let Some(value) = update["currentModeId"].as_str()
                {
                    mode.current = value.to_owned();
                    self.publish_options();
                }
            }
            Some("plan") => {
                if let Some(entries) = update["entries"].as_array() {
                    self.plan = entries
                        .iter()
                        .take(128)
                        .filter_map(|step| {
                            let content = step["content"].as_str()?;
                            let status = step["status"].as_str().unwrap_or("pending");
                            Some(
                                json!({"text":content.chars().take(1024).collect::<String>(),
                            "status":status.chars().take(32).collect::<String>()}),
                            )
                        })
                        .collect();
                    self.emit(json!({"event":"plan","plan":self.plan}));
                }
            }
            Some("agent_message_chunk") if update["content"]["type"] == "text" => {
                if let Some(text) = update["content"]["text"].as_str() {
                    self.message("agent", text, update["messageId"].as_str());
                }
            }
            Some("tool_call" | "tool_call_update") => self.tool_update(update),
            _ => {}
        }
    }

    fn tool_update(&mut self, update: &Value) {
        let Some(key) = update["toolCallId"].as_str() else {
            return;
        };
        if key.len() > 1024 {
            return;
        }
        let index = self
            .history
            .iter()
            .rposition(|m| m.role == "tool" && m.key.as_deref() == Some(key))
            .unwrap_or_else(|| self.push("tool", Some(key)));
        let row = &mut self.history[index];
        if let Some(title) = update["title"].as_str() {
            row.text = title.chars().take(2048).collect();
        }
        if row.text.is_empty() {
            row.text = "Tool call".into();
        }
        if let Some(status) = update["status"].as_str() {
            row.status = status.chars().take(48).collect();
        }
        row.tool.get_or_insert_default().update(update);
        self.publish(index);
    }

    fn push(&mut self, role: &'static str, key: Option<&str>) -> usize {
        if self.history.len() == 256 {
            self.history.pop_front();
            self.emit(json!({"event":"remove"}));
        }
        self.history.push_back(Message {
            role,
            text: String::new(),
            status: String::new(),
            tool: None,
            key: key.map(String::from),
        });
        self.history.len() - 1
    }

    fn message(&mut self, role: &'static str, mut text: &str, key: Option<&str>) {
        // Split very long responses on UTF-8 boundaries. Bounded rows also
        // limit the work of re-laying out a growing message in Qt.
        const LIMIT: usize = 16 * 1024;
        let key = key.filter(|s| s.len() <= 1024);
        while !text.is_empty() {
            let end = text.floor_char_boundary(LIMIT);
            let (chunk, rest) = text.split_at(end);
            if role == "agent"
                && let Some(last) = self.history.back_mut()
                && last.role == role
                && last.key.as_deref() == key
                && last.text.len() + end <= LIMIT
            {
                last.text.push_str(chunk);
                self.emit(json!({"event":"append","text":chunk}));
            } else {
                let index = self.push(role, key);
                self.history[index].text = chunk.to_owned();
                self.publish(index);
            }
            text = rest;
        }
    }

    fn publish(&self, index: usize) {
        self.emit(json!({"event":"message","index":index,"message":self.history[index]}));
    }

    fn emit(&self, event: Value) {
        if self.output.receiver_count() > 0 {
            let _ = self.output.send(Rc::new(frame(event)));
        }
    }
}

fn permission(id: &Value, params: &Value, token: u32) -> Result<Permission> {
    let options: Vec<Choice> = serde_json::from_value(params["options"].clone())?;
    ensure!(
        (1..=16).contains(&options.len()),
        "invalid permission options"
    );
    for choice in &options {
        validate(&choice.option_id, 4096)?;
        validate(&choice.name, 128)?;
        validate(&choice.kind, 64)?;
        ensure!(!choice.name.trim().is_empty(), "empty permission option");
    }
    let tool = &params["toolCall"];
    let mut title = tool["title"]
        .as_str()
        .unwrap_or("Tool permission")
        .to_owned();
    if !tool["rawInput"].is_null() {
        title.push('\n');
        title.push_str(&tool["rawInput"].to_string());
    }
    ensure!(title.len() <= 32 * 1024, "oversized permission request");
    Ok(Permission {
        id: id.clone(),
        token,
        title,
        options,
    })
}

fn cancelled(id: &Value) -> Value {
    json!({"jsonrpc":"2.0","id":id,"result":{"outcome":{"outcome":"cancelled"}}})
}
