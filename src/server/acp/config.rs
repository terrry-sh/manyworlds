use serde::Serialize;
use serde_json::{Value, json};

const MAX_CHOICES: usize = 4096;

#[derive(Serialize)]
pub(super) struct Select {
    pub id: String,
    name: String,
    pub current: String,
    choices: Vec<Choice>,
    #[serde(skip)]
    pub legacy: bool,
}

#[derive(Serialize)]
struct Choice {
    name: String,
    value: String,
}

fn choice(item: &Value, field: &str, group: Option<&str>) -> Option<Choice> {
    let value = item[field].as_str()?;
    let name = item["name"].as_str().unwrap_or(value);
    Some(Choice {
        name: match group {
            Some(group) => format!("{group} · {name}"),
            None => name.to_owned(),
        },
        value: value.to_owned(),
    })
}

impl Select {
    fn parse(item: &Value) -> Option<Self> {
        if item["type"] != "select" {
            return None;
        }
        let mut choices = Vec::new();
        for entry in item["options"].as_array()? {
            if choices.len() == MAX_CHOICES {
                break;
            }
            if let Some(group) = entry["options"].as_array() {
                let name = entry["name"].as_str().filter(|s| s.len() <= 128);
                choices.extend(
                    group
                        .iter()
                        .filter_map(|v| choice(v, "value", name))
                        .take(MAX_CHOICES - choices.len()),
                );
            } else if let Some(option) = choice(entry, "value", None) {
                choices.push(option);
            }
        }
        let id = item["id"].as_str()?;
        Some(Self {
            id: id.to_owned(),
            name: item["name"].as_str().unwrap_or(id).to_owned(),
            current: item["currentValue"].as_str()?.to_owned(),
            choices,
            legacy: false,
        })
    }

    pub fn allows(&self, value: &str) -> bool {
        self.choices.iter().any(|choice| choice.value == value)
    }

    pub fn request(&self, session: &str, value: &str, id: u64) -> Value {
        let (method, params) = match (self.legacy, self.id.as_str()) {
            (true, "mode") => (
                "session/set_mode",
                json!({"sessionId":session,"modeId":value}),
            ),
            (true, "model") => (
                "session/set_model",
                json!({"sessionId":session,"modelId":value}),
            ),
            _ => (
                "session/set_config_option",
                json!({"sessionId":session,"configId":self.id,"value":value}),
            ),
        };
        json!({"jsonrpc":"2.0","id":id,"method":method,"params":params})
    }
}

pub(super) fn options(state: &Value) -> Vec<Select> {
    if let Some(options) = state["configOptions"].as_array() {
        return options
            .iter()
            .filter_map(Select::parse)
            .filter(|s| !s.choices.is_empty())
            .take(32)
            .collect();
    }
    // Older agents return modes and models as separate session fields.
    let mut options = Vec::new();
    for (id, name, current, available, key) in [
        ("mode", "Mode", "currentModeId", "availableModes", "id"),
        (
            "model",
            "Model",
            "currentModelId",
            "availableModels",
            "modelId",
        ),
    ] {
        let section = &state[format!("{id}s")];
        if let (Some(current), Some(values)) =
            (section[current].as_str(), section[available].as_array())
        {
            let choices: Vec<_> = values
                .iter()
                .filter_map(|v| choice(v, key, None))
                .take(MAX_CHOICES)
                .collect();
            if !choices.is_empty() {
                options.push(Select {
                    id: id.to_owned(),
                    name: name.to_owned(),
                    current: current.to_owned(),
                    choices,
                    legacy: true,
                });
            }
        }
    }
    options
}
