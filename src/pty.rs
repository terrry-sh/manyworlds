use std::{
    env,
    fs::File,
    io::{self, Read, Write},
    os::{fd::AsRawFd, unix::net::UnixStream},
    path::Path,
    rc::Rc,
};

use anyhow::{Context, Result, ensure};
use nix::{
    fcntl::{FcntlArg, FdFlag, OFlag, fcntl},
    libc,
    pty::{Winsize, openpty},
};
use tokio::{
    io::{Interest, unix::AsyncFd},
    process::{Child, Command},
    sync::mpsc,
    task::JoinSet,
};

pub const COLS: u16 = 100;
pub const ROWS: u16 = 30;

fn size(cols: u16, rows: u16) -> Winsize {
    Winsize {
        ws_col: cols,
        ws_row: rows,
        ws_xpixel: 0,
        ws_ypixel: 0,
    }
}

pub enum Integration<'a> {
    Control(&'a Path),
    Agent(UnixStream),
}

pub struct Pty {
    master: Rc<AsyncFd<File>>,
    input: mpsc::Sender<Vec<u8>>,
    // Dropping the PTY aborts its I/O and any agent connection, even if a
    // descendant kept a copy of the socket open.
    tasks: JoinSet<()>,
}

impl Pty {
    pub fn spawn(
        id: u32,
        integration: Integration<'_>,
        cwd: &Path,
        argv: &[String],
        on_output: impl Fn(&[u8]) + 'static,
        on_exit: impl FnOnce(bool, String) + 'static,
    ) -> Result<Self> {
        let pair = openpty(Some(&size(COLS, ROWS)), None)?;
        for fd in [&pair.master, &pair.slave] {
            fcntl(fd, FcntlArg::F_SETFD(FdFlag::FD_CLOEXEC))?;
        }
        fcntl(&pair.master, FcntlArg::F_SETFL(OFlag::O_NONBLOCK))?;
        // The owned File keeps the same open descriptor until AsyncFd drops it.
        let master = Rc::new(unsafe { AsyncFd::register(File::from(pair.master))? });
        let mut cmd = match argv.split_first() {
            Some((program, args)) => {
                let mut cmd = Command::new(program);
                cmd.args(args);
                cmd
            }
            None => {
                let shell = env::var_os("SHELL").unwrap_or_else(|| "/bin/sh".into());
                let mut cmd = Command::new(&shell);
                // Finder launches the app with a minimal PATH. Load the user's
                // login profile just as a new macOS terminal window would.
                if cfg!(target_os = "macos") && (shell == "/bin/zsh" || shell == "/bin/bash") {
                    cmd.arg("-l");
                }
                cmd
            }
        };
        cmd.env_remove("MW_AGENT_FD");
        let agent = match integration {
            Integration::Control(path) => {
                cmd.env("MW_SOCKET", path);
                None
            }
            Integration::Agent(stream) => {
                cmd.env_remove("MW_SOCKET")
                    .env("MW_AGENT_FD", stream.as_raw_fd().to_string());
                Some(stream)
            }
        };
        cmd.current_dir(cwd)
            .env("TERM", "xterm-256color")
            .env("COLORTERM", "truecolor")
            .env("MW_BOX_ID", id.to_string())
            .env("MW_PROTOCOL", "1")
            .stdin(pair.slave.try_clone()?)
            .stdout(pair.slave.try_clone()?)
            .stderr(pair.slave)
            .kill_on_drop(true);
        // The child has the slave on stdin by this point. Only async-signal-safe
        // syscalls are allowed between fork and exec.
        unsafe {
            cmd.pre_exec(move || {
                // Clear close-on-exec only in this child. The closure owns
                // the socket through fork; the server's other FDs stay private.
                if let Some(stream) = &agent
                    && libc::fcntl(stream.as_raw_fd(), libc::F_SETFD, 0) < 0
                {
                    return Err(io::Error::last_os_error());
                }
                if libc::setsid() < 0 || libc::ioctl(0, libc::TIOCSCTTY as _, 0) < 0 {
                    return Err(io::Error::last_os_error());
                }
                Ok(())
            });
        }
        let child = cmd.spawn().context("launch box command")?;
        let mut tasks = JoinSet::new();
        tasks.spawn_local(read_output(master.clone(), child, on_output, on_exit));
        let (input, mut rx) = mpsc::channel::<Vec<u8>>(64);
        let fd = master.clone();
        tasks.spawn_local(async move {
            while let Some(bytes) = rx.recv().await {
                let mut rest = &bytes[..];
                while !rest.is_empty() {
                    match fd
                        .async_io(Interest::WRITABLE, |mut file| file.write(rest))
                        .await
                    {
                        Ok(0) | Err(_) => return,
                        Ok(n) => rest = &rest[n..],
                    }
                }
            }
        });
        Ok(Self {
            master,
            input,
            tasks,
        })
    }

    pub fn run_agent_channel(&mut self, task: impl Future<Output = ()> + 'static) {
        self.tasks.spawn_local(task);
    }

    pub fn send(&self, data: Vec<u8>) -> Result<()> {
        self.input
            .try_send(data)
            .context("terminal input unavailable")
    }

    pub fn resize(&self, cols: u16, rows: u16) -> Result<()> {
        ensure!(
            (2..=500).contains(&cols) && (1..=300).contains(&rows),
            "invalid terminal size"
        );
        // TIOCSWINSZ reads the winsize synchronously and notifies the foreground job.
        if unsafe { libc::ioctl(self.master.as_raw_fd(), libc::TIOCSWINSZ, &size(cols, rows)) } < 0
        {
            return Err(io::Error::last_os_error().into());
        }
        Ok(())
    }
}

async fn read_output(
    fd: Rc<AsyncFd<File>>,
    mut child: Child,
    on_output: impl Fn(&[u8]),
    on_exit: impl FnOnce(bool, String),
) {
    let drain = async {
        let mut buf = [0; 16384];
        loop {
            match fd
                .async_io(Interest::READABLE, |mut file| file.read(&mut buf))
                .await
            {
                Ok(0) | Err(_) => break,
                Ok(n) => on_output(&buf[..n]),
            }
        }
    };
    tokio::pin!(drain);
    let result = tokio::select! {
        () = &mut drain => child.wait().await,
        status = child.wait() => {
            // Drain final output even if wait won the race, but don't let a
            // descendant holding the slave open keep a dead box running.
            let _ = tokio::time::timeout(std::time::Duration::from_millis(200), drain).await;
            status
        }
    };
    match result {
        Ok(status) => on_exit(status.success(), status.to_string()),
        Err(error) => on_exit(false, error.to_string()),
    }
}
