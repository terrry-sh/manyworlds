use std::{
    fs,
    io::{BufRead, BufReader, Write},
    os::unix::net::UnixStream,
    process::{Child, Command, Stdio},
    time::Duration,
};

use base64::{Engine, prelude::BASE64_STANDARD};
use ghostty_vt::{
    fmt::{Formatter, FormatterOptions},
    snapshot,
};
use serde_json::{Value, json};

const MW: &str = env!("CARGO_BIN_EXE_mw");

struct Server {
    process: Child,
    dir: tempfile::TempDir,
}

#[test]
fn splits_survive_reconnect_and_promote_the_remaining_subtree() {
    let server = Server::start();
    server.cli(&["new", "--", "cat"]);
    let mut split = json!({"op":"new","session":"Main","window":"Other",
                           "split":{"target":1,"direction":"right"},"argv":["cat"]});
    assert!(server.call(split.clone())["error"].is_string());
    split["window"] = "Terminal".into();
    split["argv"] = json!(["/nonexistent/mw-test"]);
    assert!(server.call(split)["error"].is_string());
    let initial = server.call(json!({"op":"list"}));
    assert_eq!(initial["boxes"][0]["tile"], "");
    assert_eq!(initial["boxes"].as_array().unwrap().len(), 1);

    server.cli(&["new", "--right-of", "1", "--", "cat"]);
    server.cli(&["new", "--below", "2", "--", "cat"]);
    let mut watch = server.connect(json!({"op":"watch"}));
    let boxes = &read(&mut watch)["boxes"];
    assert_eq!(boxes[0]["tile"], "l");
    assert_eq!(boxes[1]["tile"], "rt");
    assert_eq!(boxes[2]["tile"], "rb");
    assert_eq!(boxes[0]["column"], boxes[2]["column"]);
    server.cli(&["close", "1"]);
    let boxes = &read(&mut watch)["boxes"];
    assert_eq!(boxes[0]["tile"], "t");
    assert_eq!(boxes[1]["tile"], "b");
    server.cli(&["close", "2"]);
    assert_eq!(read(&mut watch)["boxes"][0]["tile"], "");
    server.cli(&["new", "--left-of", "3", "--", "cat"]);
    server.cli(&["new", "--above", "4", "--", "cat"]);
    let boxes = &server.call(json!({"op":"list"}))["boxes"];
    assert_eq!(boxes[0]["tile"], "r");
    assert_eq!(boxes[1]["tile"], "lb");
    assert_eq!(boxes[2]["tile"], "lt");
}

#[test]
fn reopening_a_split_preview_never_overlaps_a_surviving_shell() {
    let server = Server::start();
    let folder = server.dir.path();
    fs::write(folder.join("one"), "first").unwrap();
    fs::write(folder.join("two"), "second").unwrap();
    server.cli(&["files", folder.to_str().unwrap()]);
    server.cli(&["open", "1", "one"]);
    server.cli(&["new", "--below", "2", "--", "cat"]);
    server.cli(&["open", "1", "two"]);
    let boxes = &server.call(json!({"op":"list"}))["boxes"];
    assert_eq!(boxes[1]["tile"], "t");
    assert_eq!(boxes[2]["tile"], "b");
    assert_eq!(boxes[1]["column"], boxes[2]["column"]);
    server.cli(&["close", "2"]);
    server.cli(&["open", "1", "one"]);
    let after = &server.call(json!({"op":"list"}))["boxes"];
    assert_eq!(after[1]["tile"], "");
    assert_eq!(after[2]["column"], boxes[1]["column"]);
    assert_ne!(after[1]["column"], after[2]["column"]);
}

#[test]
fn file_boxes_keep_their_paths_and_reuse_a_preview_without_a_terminal() {
    let server = Server::start();
    let root = server.dir.path().join("project");
    let sub = root.join("src");
    fs::create_dir_all(&sub).unwrap();
    fs::write(root.join(".secret"), "private").unwrap();
    fs::write(root.join("README.md"), "hello").unwrap();
    fs::write(sub.join("demo.json"), "{\"ok\":true}").unwrap();
    fs::write(sub.join("raw"), [0, 1, 2, 255]).unwrap();
    assert_eq!(server.cli(&["files", root.to_str().unwrap()]), "1\n");
    let mut watch = server.connect(json!({"op":"watch"}));
    let browser = &read(&mut watch)["boxes"][0];
    assert_eq!(browser["kind"], "files");
    assert_eq!(browser["running"], false);
    let listing = server.call(json!({"op":"read_box","id":1}));
    let entries = listing["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    assert_eq!(entries[0]["name"], "src");
    assert_eq!(entries[1]["size"], 5);
    let hidden = server.call(json!({"op":"read_box","id":1,"hidden":true,"filter":"SEC"}));
    assert_eq!(hidden["entries"][0]["name"], ".secret");

    assert_eq!(server.cli(&["open", "1", "src"]), "1\n");
    assert_eq!(
        read(&mut watch)["boxes"][0]["path"],
        json!(sub.canonicalize().unwrap())
    );
    drop(watch);
    assert_eq!(server.cli(&["open", "1", "demo.json"]), "2\n");
    let mut watch = server.connect(json!({"op":"watch"}));
    let boxes = &read(&mut watch)["boxes"];
    assert_eq!(boxes[1]["kind"], "preview");
    assert_eq!(boxes[1]["source"], 1);
    assert_eq!(boxes[1]["window"], boxes[0]["window"]);
    let preview = server.call(json!({"op":"read_box","id":2}));
    assert_eq!(preview["format"], "json");
    assert_eq!(preview["text"], "{\n  \"ok\": true\n}");
    assert_eq!(server.cli(&["open", "1", "raw"]), "2\n");
    assert_eq!(read(&mut watch)["boxes"].as_array().unwrap().len(), 2);
    for request in [
        json!({"op":"attach","id":1}),
        json!({"op":"input","id":1,"data":"YQ=="}),
        json!({"op":"ask","id":2,"question":"Run?"}),
        json!({"op":"capture","id":2}),
        json!({"op":"open_path","id":1,"path":"missing"}),
    ] {
        assert!(
            server.call(request.clone())["error"].is_string(),
            "{request}"
        );
    }
    server.cli(&["close", "1"]);
    let binary = server.call(json!({"op":"read_box","id":2}));
    assert_eq!(binary["format"], "hex");
    assert!(binary["text"].as_str().unwrap().contains("00 01 02 ff"));
}

#[test]
fn previews_are_bounded_and_special_files_are_rejected() {
    let server = Server::start();
    let path = server.dir.path().join("long.txt");
    fs::write(&path, "a".repeat(128 * 1024 - 1) + "€").unwrap();
    server.cli(&["files", path.to_str().unwrap()]);
    let view = server.call(json!({"op":"read_box","id":1}));
    assert_eq!(view["truncated"], true);
    assert_eq!(view["format"], "text");
    assert_eq!(view["text"].as_str().unwrap().len(), 128 * 1024 - 1);
    fs::remove_file(&path).unwrap();
    std::os::unix::fs::symlink("/dev/null", &path).unwrap();
    assert!(server.call(json!({"op":"read_box","id":1}))["error"].is_string());
    let rejected = server.call(json!({"op":"files","session":"s","window":"w","path":path}));
    assert!(rejected["error"].is_string());
    assert_eq!(
        server.call(json!({"op":"list"}))["boxes"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

type Stream = BufReader<UnixStream>;

fn read(stream: &mut Stream) -> Value {
    let mut line = String::new();
    assert_ne!(
        stream.read_line(&mut line).unwrap(),
        0,
        "server disconnected"
    );
    let result: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(result["v"], 1);
    result
}

impl Server {
    fn start() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let mut process = Command::new(MW)
            .args(["--socket", dir.path().join("mw").to_str().unwrap(), "serve"])
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut ready = String::new();
        BufReader::new(process.stderr.take().unwrap())
            .read_line(&mut ready)
            .unwrap();
        assert!(ready.contains("listening"), "{ready}");
        Self { process, dir }
    }

    fn connect(&self, mut request: Value) -> Stream {
        let mut socket = UnixStream::connect(self.dir.path().join("mw")).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        request["v"] = 1.into();
        writeln!(socket, "{request}").unwrap();
        BufReader::new(socket)
    }

    fn call(&self, request: Value) -> Value {
        read(&mut self.connect(request))
    }

    fn cli(&self, args: &[&str]) -> String {
        let output = Command::new(MW)
            .env("MW_SOCKET", self.dir.path().join("mw"))
            .args(args)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8(output.stdout).unwrap()
    }
}

#[test]
fn acp_chat_streams_without_a_terminal_and_keeps_its_session() {
    let server = Server::start();
    assert_eq!(
        server.cli(&["new", "--acp", "--", "python3", "tests/acp_agent.py"]),
        "1\n"
    );
    let mut watch = server.connect(json!({"op":"watch"}));
    let mut until = |status: &str| loop {
        let info = read(&mut watch)["boxes"][0].clone();
        assert_eq!(info["kind"], "acp");
        assert_eq!(info["running"], true, "{info}");
        if info["status"] == status {
            break info;
        }
    };
    assert_eq!(until("idle")["ready"], true);
    for request in [
        json!({"op":"attach","id":1}),
        json!({"op":"input","id":1,"data":"YQ=="}),
        json!({"op":"read_box","id":1}),
        json!({"op":"prompt","id":1,"text":" \n"}),
        json!({"op":"cancel","id":1}),
    ] {
        assert!(server.call(request)["error"].is_string());
    }
    let mut chat = server.connect(json!({"op":"chat","id":1}));
    assert_eq!(read(&mut chat)["messages"], json!([]));
    server.cli(&["prompt", "1", "Read\nthis"]);
    assert_eq!(read(&mut chat)["message"]["text"], "Read\nthis");
    assert_eq!(read(&mut chat)["message"]["text"], "I’ll check ");
    let delta = read(&mut chat);
    assert_eq!(delta["event"], "append");
    assert_eq!(delta["text"], "the project files.");
    assert_eq!(read(&mut chat)["message"]["status"], "pending");
    let info = until("waiting");
    assert_eq!(info["options"][0]["optionId"], "yes");
    let token = &info["token"];
    assert!(server.call(json!({"op":"prompt","id":1,"text":"another"}))["error"].is_string());
    let answer = json!({"op":"answer","id":1,"token":token,"text":"yes"});
    assert!(
        server.call(json!({"op":"answer","id":1,"token":token,"text":"other"}))["error"]
            .is_string()
    );
    drop(chat);
    assert_eq!(server.call(answer.clone())["ok"], true);
    until("idle");
    let snapshot = server.call(json!({"op":"chat","id":1}));
    assert_eq!(
        snapshot["messages"][1]["text"],
        "I’ll check the project files."
    );
    assert_eq!(snapshot["messages"][2]["status"], "completed");
    assert_eq!(snapshot["messages"][4]["text"], "Permission granted.");

    server.cli(&["prompt", "1", "error"]);
    until("idle");
    server.cli(&["prompt", "1", "stop"]);
    assert_ne!(until("waiting")["token"], *token);
    assert!(server.call(answer)["error"].is_string());
    server.cli(&["cancel", "1"]);
    assert!(until("idle")["token"].is_null());
    let mut chat = server.connect(json!({"op":"chat","id":1}));
    let history = read(&mut chat);
    let rows = history["messages"].as_array().unwrap();
    assert_eq!(rows[6]["text"], "Try again");
    assert_eq!(rows[rows.len() - 2]["status"], "cancelled");
    assert_eq!(rows.last().unwrap()["text"], "Stopped");
    server.cli(&["close", "1"]);
    assert_eq!(chat.read_line(&mut String::new()).unwrap(), 0);
}

#[test]
fn acp_proposed_diff_is_reviewable_before_permission_and_survives_updates() {
    let server = Server::start();
    server.cli(&["new", "--acp", "--", "python3", "tests/acp_agent.py"]);
    let mut watch = server.connect(json!({"op":"watch"}));
    while read(&mut watch)["boxes"][0]["ready"] != true {}
    let mut chat = server.connect(json!({"op":"chat","id":1}));
    let settings = read(&mut chat);
    assert_eq!(
        settings["options"][0]["choices"][1]["name"],
        "Local · Thorough"
    );
    let change = json!({"op":"configure","id":1,"option":"model","value":"thorough"});
    assert!(
        server.call(json!({"op":"configure","id":1,"option":"model","value":"invalid"}))["error"]
            .is_string()
    );
    assert_eq!(server.call(change.clone())["ok"], true);
    let confirmed = read(&mut chat);
    assert_eq!(confirmed["event"], "config");
    assert_eq!(confirmed["options"][0]["current"], "thorough");
    while read(&mut watch)["boxes"][0]["ready"] != true {}
    server.cli(&["prompt", "1", "Add a greeting"]);
    assert_eq!(read(&mut chat)["message"]["role"], "user");
    let plan = read(&mut chat);
    assert_eq!(plan["event"], "plan");
    assert_eq!(plan["plan"][1]["status"], "in_progress");
    let token = loop {
        let info = read(&mut watch)["boxes"][0].clone();
        assert_eq!(info["running"], true);
        if info["status"] == "waiting" {
            break info["token"].clone();
        }
    };
    let snapshot = server.call(json!({"op":"chat","id":1}));
    assert_eq!(snapshot["plan"], plan["plan"]);
    assert_eq!(snapshot["options"], confirmed["options"]);
    assert!(server.call(change)["error"].is_string());
    let tool = &snapshot["messages"][2];
    assert!(
        snapshot["messages"][1]["text"]
            .as_str()
            .unwrap()
            .contains("```python\n")
    );
    assert_eq!(tool["status"], "pending");
    assert_eq!(tool["kind"], "edit");
    assert!(tool["input"].as_str().unwrap().contains("hello.py"));
    let edit = &tool["diffs"][0];
    assert_eq!(edit["path"], "hello.py");
    assert_eq!(edit["added"], 1);
    assert_eq!(edit["removed"], 1);
    assert_eq!(edit["truncated"], false);
    let patch = edit["patch"].as_str().unwrap();
    assert!(patch.contains("-    return \"Hello!\"\n+    return f\"Hello, {name}!\""));
    server.cli(&["answer", "1", &token.to_string(), "no"]);
    while read(&mut watch)["boxes"][0]["ready"] != true {}
    let after = server.call(json!({"op":"chat","id":1}));
    assert_eq!(after["plan"][1]["status"], "pending");
    let updated = &after["messages"][2];
    assert_eq!(updated["diffs"], tool["diffs"]);
    assert_eq!(updated["input"], tool["input"]);
    assert_eq!(updated["status"], "failed");
    assert_eq!(updated["output"], "Edit declined.");
}

#[test]
fn acp_file_context_sends_encoded_resource_links_and_preserves_history() {
    let server = Server::start();
    server.cli(&["new", "--acp", "--", "python3", "tests/acp_agent.py"]);
    let mut watch = server.connect(json!({"op":"watch"}));
    while read(&mut watch)["boxes"][0]["ready"] != true {}
    let root = server.dir.path();
    for bad in [root.to_owned(), root.join("missing"), "relative".into()] {
        let denied = server.call(json!({"op":"prompt","id":1,"text":"review","files":[bad]}));
        assert!(denied["error"].is_string(), "{denied}");
    }
    let path = root.join("report #1 %?.md");
    fs::write(&path, "this file body should not be transmitted").unwrap();
    let mut chat = server.connect(json!({"op":"chat","id":1}));
    assert_eq!(read(&mut chat)["messages"], json!([]));
    server.cli(&[
        "prompt",
        "1",
        "Compare these",
        "--file",
        path.to_str().unwrap(),
        "--file",
        "README.md",
    ]);
    assert_eq!(read(&mut chat)["message"]["text"], "Compare these");
    let context = read(&mut chat)["message"].clone();
    assert_eq!(context["role"], "context");
    assert!(
        context["text"]
            .as_str()
            .unwrap()
            .contains("report #1 %?.md")
    );
    let result = read(&mut chat);
    let links: Value = serde_json::from_str(result["message"]["text"].as_str().unwrap()).unwrap();
    let links = links.as_array().unwrap();
    assert_eq!(links.len(), 2);
    let readme = std::env::current_dir().unwrap().join("README.md");
    for (link, file) in links.iter().zip([path, readme]) {
        let uri = link["uri"].as_str().unwrap();
        assert_eq!(
            link,
            &json!({"type":"resource_link", "name":file.file_name().unwrap().to_str().unwrap(), "uri":uri})
        );
        let decoded = percent_encoding::percent_decode_str(uri.strip_prefix("file://").unwrap())
            .decode_utf8()
            .unwrap();
        assert_eq!(decoded, file.to_str().unwrap());
    }
    assert!(
        links[0]["uri"]
            .as_str()
            .unwrap()
            .ends_with("/report%20%231%20%25%3F.md")
    );
    let restored = server.call(json!({"op":"chat","id":1}));
    assert_eq!(restored["messages"][1], context);
}

#[test]
fn acp_startup_errors_are_visible_and_do_not_affect_other_boxes() {
    let server = Server::start();
    let mut new = json!({"op":"acp","session":"Main","window":"Terminal"});
    assert!(server.call(new.clone())["error"].is_string());
    new["argv"] = json!(["cat"]);
    new["agent"] = json!(true);
    assert!(server.call(new)["error"].is_string());
    server.cli(&[
        "new",
        "--acp",
        "--",
        "sh",
        "-c",
        r#"read line; echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":2}}'"#,
    ]);
    let mut watch = server.connect(json!({"op":"watch"}));
    while read(&mut watch)["boxes"][0]["running"] == true {}
    let chat = server.call(json!({"op":"chat","id":1}));
    assert_eq!(chat["messages"][0]["text"], "unsupported ACP version");
    server.cli(&["new", "--right-of", "1", "--", "cat"]);
    assert!(server.call(json!({"op":"prompt","id":2,"text":"test"}))["error"].is_string());
    assert_eq!(server.call(json!({"op":"list"}))["boxes"][1]["tile"], "r");
}

#[test]
fn disconnected_terminal_restores_screen_and_keeps_running() {
    let server = Server::start();
    let script = r#"
        printf 'before\033[2K\r\033[32mafter\033[0m'
        "$1" status working ready
        read -r line
        printf '\r\n%s:%s:%s:' "$MW_BOX_ID" "$MW_PROTOCOL" "$line"
        stty size
    "#;
    assert_eq!(
        server.cli(&["new", "--", "sh", "-c", script, "sh", MW]),
        "1\n"
    );
    let mut watch = server.connect(json!({"op":"watch"}));
    while read(&mut watch)["boxes"][0]["message"] != "ready" {}
    drop(watch);
    let mut stream = server.connect(json!({"op":"attach","id":1}));
    let snapshot = read(&mut stream);
    let bytes = BASE64_STANDARD
        .decode(snapshot["data"].as_str().unwrap())
        .unwrap();
    let terminal = snapshot::Decoder::from_slice(&bytes).decode().unwrap();
    let screen = Formatter::new(&terminal, FormatterOptions::new())
        .unwrap()
        .format_alloc()
        .unwrap();
    let text = std::str::from_utf8(&screen).unwrap();
    assert!(text.contains("after") && !text.contains("before"), "{text}");
    assert!(server.call(json!({"op":"resize","id":1,"cols":0,"rows":5}))["error"].is_string());
    assert_eq!(
        server.call(json!({"op":"resize","id":1,"cols":72,"rows":18}))["ok"],
        true
    );
    assert_eq!(read(&mut stream)["event"], "resize");
    drop(stream);
    server.cli(&["send", "1", "hello", "--enter"]);
    let mut watch = server.connect(json!({"op":"watch"}));
    while read(&mut watch)["boxes"][0]["running"] == true {}
    let text = server.cli(&["capture", "1"]);
    assert!(text.contains("1:1:hello:18 72"), "{text}");
    server.cli(&["close", "1"]);
    assert_eq!(read(&mut watch)["boxes"], json!([]));
}

#[test]
fn only_the_current_question_can_receive_a_reply() {
    let server = Server::start();
    server.cli(&["new", "--", "cat"]);
    let mut watch = server.connect(json!({"op":"watch"}));
    assert_eq!(read(&mut watch)["boxes"][0]["status"], "idle");
    let ask = json!({"op":"ask","id":1,"question":"Run tests?"});
    let first = server.connect(ask.clone());
    let old = read(&mut watch)["boxes"][0]["token"].clone();
    assert!(old.is_number());
    assert!(server.call(ask.clone())["error"].is_string());
    drop(first);
    assert_eq!(read(&mut watch)["boxes"][0]["status"], "idle");
    let mut agent = server.connect(ask);
    let current = read(&mut watch)["boxes"][0].clone();
    assert_eq!(current["status"], "waiting");
    assert!(
        server.call(json!({"op":"answer","id":1,"token":old,"text":"stale"}))["error"].is_string()
    );
    server.cli(&["answer", "1", &current["token"].to_string(), "yes"]);
    assert_eq!(read(&mut agent)["text"], "yes");
    assert_eq!(read(&mut watch)["boxes"][0]["status"], "working");
    assert!(!server.cli(&["capture", "1"]).contains("yes"));
}

#[test]
fn agent_channel_is_box_bound_and_reusable_without_terminal_io() {
    let server = Server::start();
    server.cli(&["new", "--", "cat"]);
    let script = r#"
        set -eu
        fd=$MW_AGENT_FD
        test -z "${MW_SOCKET+x}"
        exchange() {
            printf '%s\n' "$1" >&"$fd"
            IFS= read -r -u "$fd" response
            [[ $response == *"$2"* ]]
        }
        exchange '{"v":1,"op":"close","id":1}' '"error"'
        exchange '{"v":1,"op":"status","id":1,"status":"failed"}' '"error"'
        exchange '{"v":1,"op":"list"}' '"error"'
        exchange '{"v":1,"op":"files","session":"Main","window":"Files","path":"/"}' '"error"'
        exchange '{"v":1,"op":"status","status":"working"}' '"ok":true'
        exchange '{"v":1,"op":"ask","question":"First?"}' '"text":"alpha"'
        exchange '{"v":1,"op":"ask","question":"Second?"}' '"text":"beta"'
        exchange '{"v":1,"op":"status","status":"done"}' '"ok":true'
    "#;
    server.cli(&["new", "--agent", "--", "bash", "-c", script]);
    let mut watch = server.connect(json!({"op":"watch"}));
    for (question, answer) in [("First?", "alpha"), ("Second?", "beta")] {
        loop {
            let snapshot = read(&mut watch);
            assert_eq!(snapshot["boxes"][0]["status"], "idle");
            let agent = &snapshot["boxes"][1];
            assert_eq!(agent["running"], true, "{snapshot}");
            if agent["message"] == question {
                assert_eq!(agent["status"], "waiting");
                server.cli(&["answer", "2", &agent["token"].to_string(), answer]);
                break;
            }
        }
    }
    loop {
        let snapshot = read(&mut watch);
        let agent = &snapshot["boxes"][1];
        if agent["running"] == false {
            assert_eq!(agent["status"], "done", "{snapshot}");
            break;
        }
    }
    assert!(server.cli(&["capture", "2"]).trim().is_empty());
}
