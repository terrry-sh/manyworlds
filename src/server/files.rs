use std::{
    fmt::Write,
    fs::{self, File},
    io::Read,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
};

use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde_json::{Value, json};
use tokio::task::spawn_blocking;

use super::{Content, Reply, Shared, Tile, WorkspaceBox, validate_labels};

const MAX_ENTRIES: usize = 2000;
const TEXT_LIMIT: usize = 128 * 1024;
const IMAGE_LIMIT: usize = 2 * 1024 * 1024;
const HEX_LIMIT: usize = 4096;

fn file(path: &Path) -> Result<File> {
    ensure!(path.metadata()?.is_file(), "not a regular file");
    // Recheck the opened handle: a file may have been replaced since listing.
    let file = File::options()
        .read(true)
        .custom_flags(nix::libc::O_NONBLOCK | nix::libc::O_NOCTTY | nix::libc::O_NOFOLLOW)
        .open(path)?;
    ensure!(file.metadata()?.is_file(), "not a regular file");
    Ok(file)
}

async fn resolve(path: PathBuf) -> Result<(PathBuf, bool)> {
    ensure!(path.is_absolute(), "path must be absolute");
    spawn_blocking(move || {
        let path = path.canonicalize().context("cannot resolve path")?;
        ensure!(path.to_str().is_some(), "path is not UTF-8");
        let directory = path.metadata()?.is_dir();
        if directory {
            fs::read_dir(&path)?;
        } else {
            file(&path)?;
        }
        Ok((path, directory))
    })
    .await?
}

pub(super) async fn create(
    state: &Shared,
    session: String,
    window: String,
    name: Option<String>,
    path: PathBuf,
) -> Result<Reply> {
    let (path, directory) = resolve(path).await?;
    let name = name.unwrap_or_else(|| if directory { "Files" } else { "Preview" }.into());
    validate_labels(&session, &window, &name)?;
    let (cwd, content) = if directory {
        (path, Content::Directory)
    } else {
        (
            path.parent().unwrap().to_owned(),
            Content::Preview { path, source: None },
        )
    };
    let mut server = state.borrow_mut();
    let tile = Tile::column(server.next_id);
    let id = server.insert(WorkspaceBox {
        tile,
        session,
        window,
        name,
        cwd,
        content,
    });
    server.changed();
    Ok(Reply::Once(json!({"ok": true, "id": id})))
}

pub(super) async fn open(state: &Shared, id: u32, path: PathBuf) -> Result<Reply> {
    let cwd = {
        let server = state.borrow();
        let browser = server.boxes.get(&id).context("unknown box")?;
        ensure!(
            matches!(browser.content, Content::Directory),
            "not a browser"
        );
        browser.cwd.clone()
    };
    let (path, directory) = resolve(cwd.join(path)).await?;
    let mut server = state.borrow_mut();
    let browser = server.boxes.get_mut(&id).context("browser closed")?;
    ensure!(browser.cwd == cwd, "browser moved; try again");
    let target = if directory {
        browser.cwd = path;
        id
    } else {
        // Each browser reuses its own adjacent preview. Both boxes can be
        // closed independently, and opening another file never starts a PTY.
        let mut tile = Tile::column(id);
        tile.column += 1; // reserve the slot immediately after the browser
        let preview = WorkspaceBox {
            tile,
            session: browser.session.clone(),
            window: browser.window.clone(),
            name: "Preview".into(),
            cwd: path.parent().unwrap().to_owned(),
            content: Content::Preview {
                path,
                source: Some(id),
            },
        };
        if let Some((&target, item)) = server.boxes.iter_mut().find(|(_, b)| {
            matches!(b.content, Content::Preview { source: Some(owner), .. } if owner == id)
        }) {
            item.cwd = preview.cwd;
            item.content = preview.content;
            target
        } else {
            server.insert(preview)
        }
    };
    server.changed();
    Ok(Reply::Once(json!({"ok": true, "id": target})))
}

pub(super) async fn read(state: &Shared, id: u32, hidden: bool, filter: String) -> Result<Reply> {
    let (path, directory) = {
        let server = state.borrow();
        let item = server.boxes.get(&id).context("unknown box")?;
        match &item.content {
            Content::Directory => (item.cwd.clone(), true),
            Content::Preview { path, .. } => (path.clone(), false),
            Content::Terminal(_) | Content::Acp(_) => bail!("not a file box"),
        }
    };
    let view = spawn_blocking(move || -> Result<Value> {
        let mut view = if directory {
            listing(&path, hidden, &filter)?
        } else {
            preview(&path)?
        };
        view["path"] = json!(path);
        Ok(view)
    })
    .await??;
    Ok(Reply::Once(view))
}

fn listing(path: &Path, hidden: bool, filter: &str) -> Result<Value> {
    let filter = filter.to_lowercase();
    let mut entries = Vec::new();
    let mut truncated = false;
    let mut skipped = 0;
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        let Ok(name) = entry.file_name().into_string() else {
            skipped += 1;
            continue;
        };
        if (!hidden && name.starts_with('.')) || !name.to_lowercase().contains(&filter) {
            continue;
        }
        if entries.len() == MAX_ENTRIES {
            truncated = true;
            break;
        }
        let metadata = entry.path().metadata().ok();
        let directory = metadata.as_ref().is_some_and(fs::Metadata::is_dir);
        let size = metadata.filter(fs::Metadata::is_file).map(|m| m.len());
        let link = entry.file_type().is_ok_and(|t| t.is_symlink());
        entries.push((!directory, name, size, link));
    }
    entries.sort_by_cached_key(|(file, name, ..)| (*file, name.to_lowercase()));
    let entries: Vec<_> = entries.into_iter().map(|(file, name, size, link)| {
        json!({"name": name, "directory": !file, "size": size, "link": link})
    }).collect();
    Ok(json!({"entries": entries, "truncated": truncated, "skipped": skipped}))
}

fn preview(path: &Path) -> Result<Value> {
    let file = file(path)?;
    let size = file.metadata()?.len();
    let mut bytes = Vec::new();
    file.take((IMAGE_LIMIT + 1) as u64)
        .read_to_end(&mut bytes)?;
    let image = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("png")
    } else if bytes.starts_with(b"\xff\xd8\xff") {
        Some("jpeg")
    } else {
        None
    };
    if let Some(format) = image
        && bytes.len() <= IMAGE_LIMIT
    {
        return Ok(json!({"format": format, "data": BASE64_STANDARD.encode(bytes), "size": size}));
    }

    let truncated = bytes.len() > TEXT_LIMIT;
    bytes.truncate(TEXT_LIMIT);
    let text = match std::str::from_utf8(&bytes) {
        Ok(s) => Some(s),
        Err(e) if truncated && e.error_len().is_none() => {
            std::str::from_utf8(&bytes[..e.valid_up_to()]).ok()
        }
        Err(_) => None,
    };
    if let Some(text) = text.filter(|s| !s.contains('\0')) {
        if !truncated
            && path
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("json"))
            && let Ok(value) = serde_json::from_str::<Value>(text)
            && let Ok(pretty) = serde_json::to_string_pretty(&value)
            && pretty.len() <= TEXT_LIMIT
        {
            return Ok(json!({"format":"json", "text":pretty, "size":size, "truncated":false}));
        }
        return Ok(json!({"format":"text", "text":text, "size":size, "truncated":truncated}));
    }
    let mut hex = String::new();
    for (i, chunk) in bytes[..bytes.len().min(HEX_LIMIT)].chunks(16).enumerate() {
        write!(hex, "{:08x}  ", i * 16)?;
        for byte in chunk {
            write!(hex, "{byte:02x} ")?;
        }
        hex.push('\n');
    }
    Ok(json!({"format":"hex", "text":hex, "size":size, "truncated":bytes.len() > HEX_LIMIT}))
}
