use std::time::{Duration, Instant};

use serde::Serialize;
use serde_json::Value;
use similar::{ChangeTag, TextDiff};

const FIELD_LIMIT: usize = 8192;
const PATCH_LIMIT: usize = 32 * 1024;

#[derive(Default, Serialize)]
pub(super) struct Tool {
    kind: String,
    input: String,
    output: String,
    result: String,
    diffs: Vec<Edit>,
}

#[derive(Serialize)]
struct Edit {
    path: String,
    patch: String,
    added: usize,
    removed: usize,
    created: bool,
    truncated: bool,
}

fn clip(mut text: String, limit: usize) -> String {
    if text.len() > limit {
        text.truncate(text.floor_char_boundary(limit));
        text.push_str("\n… truncated");
        text.shrink_to_fit();
    }
    text
}

fn display(value: &Value) -> String {
    if let Value::String(text) = value {
        return clip(text.clone(), FIELD_LIMIT);
    }
    // Pretty-print only as far as the preview. A deeply nested input can
    // otherwise grow far larger than the wire message through indentation.
    let mut bytes = [0; FIELD_LIMIT + 1];
    let mut writer = &mut bytes[..];
    let _ = serde_json::to_writer_pretty(&mut writer, value);
    let size = FIELD_LIMIT + 1 - writer.len();
    clip(
        String::from_utf8_lossy(&bytes[..size]).into_owned(),
        FIELD_LIMIT,
    )
}

impl Tool {
    // ACP tool updates are partial. A status-only update must leave previous
    // inputs and content intact. A new content array replaces that content.
    pub fn update(&mut self, update: &Value) {
        if let Some(kind) = update["kind"].as_str() {
            self.kind = kind.chars().take(48).collect();
        }
        if !update["rawInput"].is_null() {
            self.input = display(&update["rawInput"]);
        }
        if !update["rawOutput"].is_null() {
            self.output = display(&update["rawOutput"]);
        }
        let Some(content) = update["content"].as_array() else {
            return;
        };
        self.result.clear();
        self.diffs.clear();
        // Bound both the diff work on the server loop and the replay size.
        let deadline = Instant::now() + Duration::from_millis(10);
        let mut remaining = PATCH_LIMIT;
        let mut source_budget = 256 * 1024;
        for item in content {
            match item["type"].as_str() {
                Some("content") if item["content"]["type"] == "text" => {
                    if self.result.len() < FIELD_LIMIT
                        && let Some(text) = item["content"]["text"].as_str()
                    {
                        if !self.result.is_empty() {
                            self.result.push('\n');
                        }
                        self.result
                            .push_str(&text[..text.floor_char_boundary(FIELD_LIMIT + 4)]);
                    }
                }
                Some("diff") => {
                    let (Some(path), Some(new)) = (item["path"].as_str(), item["newText"].as_str())
                    else {
                        continue;
                    };
                    if self.diffs.len() >= 16 || remaining == 0 {
                        self.result = format!("Further diffs omitted.\n{}", self.result);
                        break;
                    }
                    let old = item["oldText"].as_str();
                    let before = old.unwrap_or_default();
                    let mut edit = Edit {
                        path: clip(path.to_owned(), 1024),
                        patch: String::new(),
                        added: 0,
                        removed: 0,
                        created: old.is_none(),
                        truncated: false,
                    };
                    let size = before.len() + new.len();
                    if size > source_budget || Instant::now() >= deadline {
                        edit.truncated = true;
                    } else {
                        source_budget -= size;
                        let diff = TextDiff::configure()
                            .deadline(deadline)
                            .diff_lines(before, new);
                        for change in diff.iter_all_changes() {
                            match change.tag() {
                                ChangeTag::Insert => edit.added += 1,
                                ChangeTag::Delete => edit.removed += 1,
                                ChangeTag::Equal => {}
                            }
                        }
                        edit.patch = diff.unified_diff().to_string();
                        edit.truncated = edit.patch.len() > remaining;
                        edit.patch
                            .truncate(edit.patch.floor_char_boundary(remaining));
                        edit.patch.shrink_to_fit();
                        remaining -= edit.patch.len();
                    }
                    self.diffs.push(edit);
                }
                _ => {}
            }
        }
        self.result = clip(std::mem::take(&mut self.result), FIELD_LIMIT);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn mixed_content_and_large_edits_have_bounded_previews() {
        let mut tool = Tool::default();
        tool.update(&json!({
            "rawInput": {"name": "é".repeat(FIELD_LIMIT)},
            "content": [
                {"type":"content", "content":{"type":"text", "text":"Created file"}},
                {"type":"diff","path":"new.rs","newText":"fn main() {}\n"},
                {"type":"diff","path":"large.rs","newText":"€".repeat(PATCH_LIMIT)}
            ]
        }));
        assert!(tool.input.ends_with("… truncated"));
        assert_eq!(tool.result, "Created file");
        assert!(tool.diffs[0].created);
        assert_eq!(tool.diffs[0].added, 1);
        assert!(tool.diffs[1].truncated);
        assert!(
            tool.diffs
                .iter()
                .map(|edit| edit.patch.len())
                .sum::<usize>()
                <= PATCH_LIMIT
        );
        tool.update(&json!({"content":[]}));
        assert!(tool.result.is_empty() && tool.diffs.is_empty());
    }
}
