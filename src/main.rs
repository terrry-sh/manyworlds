mod protocol;
mod pty;
mod server;

use std::{env, path::PathBuf};

use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, prelude::BASE64_STANDARD};
use clap::{Parser, Subcommand};
use protocol::{Direction, Launch, Request, Split, Status};
use serde_json::Value;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::UnixStream,
};

#[derive(Parser)]
#[command(version, about = "Manyworlds terminal server and control CLI")]
struct Cli {
    #[arg(long, env = "MW_SOCKET", global = true)]
    socket: Option<PathBuf>,
    #[arg(long, global = true, help = "Print the protocol response as JSON")]
    json: bool,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Run the per-user server in the foreground.
    Serve,
    /// Start a box in the current directory. Defaults to the server's shell.
    New {
        #[arg(long, default_value = "Main")]
        session: String,
        #[arg(long, default_value = "Terminal")]
        window: String,
        #[arg(long)]
        name: Option<String>,
        /// Give the command a dedicated, box-bound JSON socket via MW_AGENT_FD.
        #[arg(long, requires = "argv")]
        agent: bool,
        /// Open a native chat with an Agent Client Protocol command over stdio.
        #[arg(long, requires = "argv", conflicts_with = "agent")]
        acp: bool,
        /// Split an existing box in the same window to the right.
        #[arg(long, group = "placement")]
        right_of: Option<u32>,
        /// Split an existing box in the same window to the left.
        #[arg(long, group = "placement")]
        left_of: Option<u32>,
        /// Split an existing box in the same window downward.
        #[arg(long, group = "placement")]
        below: Option<u32>,
        /// Split an existing box in the same window upward.
        #[arg(long, group = "placement")]
        above: Option<u32>,
        #[arg(last = true)]
        argv: Vec<String>,
    },
    /// Open a folder browser or a read-only file preview in a new box.
    Files {
        #[arg(default_value = ".")]
        path: PathBuf,
        #[arg(long, default_value = "Main")]
        session: String,
        #[arg(long, default_value = "Terminal")]
        window: String,
        #[arg(long)]
        name: Option<String>,
    },
    /// Navigate a browser, or open a file beside it. Paths are relative to the browser.
    Open { id: u32, path: PathBuf },
    /// List sessions, windows and boxes.
    List,
    /// Start a turn in an ACP chat.
    Prompt {
        id: u32,
        text: String,
        /// Attach a local file as an ACP resource link. May be repeated.
        #[arg(long = "file")]
        files: Vec<PathBuf>,
    },
    /// Stop the current ACP turn.
    Cancel { id: u32 },
    /// Read a terminal as plain text.
    Capture { id: u32 },
    /// Send literal text to a terminal.
    Send {
        id: u32,
        text: String,
        #[arg(long)]
        enter: bool,
    },
    /// Terminate and remove a box.
    Close { id: u32 },
    /// Publish agent activity from inside a box.
    Status {
        #[arg(long, env = "MW_BOX_ID")]
        id: u32,
        status: Status,
        #[arg(default_value = "")]
        message: String,
    },
    /// Ask the operator a question and wait for a reply on stdout.
    Ask {
        #[arg(long, env = "MW_BOX_ID")]
        id: u32,
        question: String,
    },
    /// Answer a pending question using the token from `mw list`.
    Answer { id: u32, token: u32, text: String },
}

fn socket_path(path: Option<PathBuf>) -> Result<PathBuf> {
    let path = match path {
        Some(path) => path,
        None => env::var_os("XDG_RUNTIME_DIR")
            .map(PathBuf::from)
            .or_else(|| env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/state")))
            .context("set XDG_RUNTIME_DIR or MW_SOCKET")?
            .join("manyworlds/server.sock"),
    };
    ensure!(path.is_absolute(), "socket path must be absolute");
    Ok(path)
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    let cli = Cli::parse();
    let socket = socket_path(cli.socket)?;
    let request = match cli.command {
        Command::Serve => {
            return tokio::task::LocalSet::new()
                .run_until(server::serve(socket))
                .await;
        }
        Command::New {
            session,
            window,
            name,
            agent,
            acp,
            right_of,
            left_of,
            below,
            above,
            argv,
        } => {
            let launch = Launch {
                session,
                window,
                name,
                agent,
                split: [
                    (right_of, Direction::Right),
                    (left_of, Direction::Left),
                    (below, Direction::Down),
                    (above, Direction::Up),
                ]
                .into_iter()
                .find_map(|(id, direction)| id.map(|target| Split { target, direction })),
                argv,
                cwd: Some(env::current_dir()?),
            };
            if acp {
                Request::Acp(launch)
            } else {
                Request::New(launch)
            }
        }
        Command::Files {
            path,
            session,
            window,
            name,
        } => Request::Files {
            path: env::current_dir()?.join(path),
            session,
            window,
            name,
        },
        Command::Open { id, path } => Request::OpenPath { id, path },
        Command::List => Request::List,
        Command::Prompt { id, text, files } => {
            let cwd = env::current_dir()?;
            Request::Prompt {
                id,
                text,
                files: files.into_iter().map(|path| cwd.join(path)).collect(),
            }
        }
        Command::Cancel { id } => Request::Cancel { id },
        Command::Capture { id } => Request::Capture { id },
        Command::Send {
            id,
            mut text,
            enter,
        } => {
            if enter {
                text.push('\r');
            }
            Request::Input {
                id,
                data: BASE64_STANDARD.encode(text),
            }
        }
        Command::Close { id } => Request::Close { id },
        Command::Status {
            id,
            status,
            message,
        } => Request::Status {
            id,
            status,
            message,
        },
        Command::Ask { id, question } => Request::Ask { id, question },
        Command::Answer { id, token, text } => Request::Answer { id, token, text },
    };
    let mut stream = UnixStream::connect(&socket)
        .await
        .with_context(|| format!("connect to {} (start `mw serve` first)", socket.display()))?;
    let frame = protocol::frame(serde_json::to_value(request)?);
    stream.write_all(&frame).await?;
    let mut reply = String::new();
    BufReader::new(stream).read_line(&mut reply).await?;
    let result: Value =
        serde_json::from_str(&reply).context("invalid or missing server response")?;
    ensure!(result["v"] == 1, "unsupported server version");
    if cli.json {
        print!("{reply}");
    }
    if let Some(error) = result["error"].as_str() {
        bail!("{error}");
    }
    if cli.json {
        return Ok(());
    }
    if let Some(boxes) = result["boxes"].as_array() {
        for b in boxes {
            let field = |k: &str| b[k].as_str().unwrap_or("");
            if let Some(path) = b["path"].as_str() {
                println!(
                    "{}\t{} / {} / {}\t{}  {}",
                    b["id"],
                    field("session"),
                    field("window"),
                    field("name"),
                    field("kind"),
                    path.escape_debug()
                );
                continue;
            }
            let token = b["token"]
                .as_u64()
                .map(|n| format!(" [question {n}]"))
                .unwrap_or_default();
            println!(
                "{}\t{} / {} / {}\t{}{}  {}",
                b["id"],
                field("session"),
                field("window"),
                field("name"),
                field("status"),
                token,
                if field("kind") == "acp" {
                    field("message").escape_debug().to_string()
                } else {
                    field("message").to_owned()
                }
            );
        }
    } else if let Some(text) = result["text"].as_str() {
        println!("{text}");
    } else if let Some(id) = result["id"].as_u64() {
        println!("{id}");
    }
    Ok(())
}
