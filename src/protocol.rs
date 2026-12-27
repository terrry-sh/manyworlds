use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Clone, Copy, Debug, Deserialize, Serialize, clap::ValueEnum)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Idle,
    Working,
    Waiting,
    Done,
    Failed,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Direction {
    Left,
    Right,
    Up,
    Down,
}

#[derive(Deserialize, Serialize)]
pub struct Split {
    pub target: u32,
    pub direction: Direction,
}

#[derive(Deserialize, Serialize)]
pub struct Launch {
    pub session: String,
    pub window: String,
    pub name: Option<String>,
    pub cwd: Option<PathBuf>,
    #[serde(default)]
    pub argv: Vec<String>,
    #[serde(default)]
    pub agent: bool,
    pub split: Option<Split>,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Request {
    List,
    Watch,
    New(Launch),
    Acp(Launch),
    Chat {
        id: u32,
    },
    Prompt {
        id: u32,
        text: String,
        #[serde(default)]
        files: Vec<PathBuf>,
    },
    Cancel {
        id: u32,
    },
    Configure {
        id: u32,
        option: String,
        value: String,
    },
    Files {
        session: String,
        window: String,
        name: Option<String>,
        path: PathBuf,
    },
    OpenPath {
        id: u32,
        path: PathBuf,
    },
    ReadBox {
        id: u32,
        #[serde(default)]
        hidden: bool,
        #[serde(default)]
        filter: String,
    },
    Close {
        id: u32,
    },
    Attach {
        id: u32,
    },
    Capture {
        id: u32,
    },
    Input {
        id: u32,
        data: String,
    },
    Resize {
        id: u32,
        cols: u16,
        rows: u16,
    },
    Status {
        id: u32,
        status: Status,
        #[serde(default)]
        message: String,
    },
    Ask {
        id: u32,
        question: String,
    },
    Answer {
        id: u32,
        token: u32,
        text: String,
    },
}

pub fn frame(mut message: Value) -> Vec<u8> {
    message["v"] = 1.into();
    let mut line = serde_json::to_vec(&message).expect("JSON value");
    line.push(b'\n');
    line
}
