//! The control API's reference, generated from the code so it cannot go
//! stale: the JSON Schema of every query and action (schemars, with their
//! doc comments as descriptions), and markdown tables made from it for
//! agents (`drawer api`, and each chat's prompt).

use serde_json::{Value, json};

use super::action::Action;
use super::query::Query;

/// Where the drawer skill's body takes the generated tables.
pub const MARK: &str = "<!-- drawer api -->";

/// The JSON Schema of every request: `queries` and `actions`.
pub fn schema() -> Value {
    json!({
        "queries": schemars::schema_for!(Query),
        "actions": schemars::schema_for!(Action),
    })
}

/// One query or action, as its schema describes it.
struct Variant {
    name: String,
    fields: Vec<String>,
    description: String,
    group: Option<String>,
    /// The fields it must be given.
    required: Vec<String>,
}

/// The requests of one kind, `tag` being "query" or "action".
fn variants(schema: &Value, tag: &str) -> Vec<Variant> {
    let defs = &schema["$defs"];
    let variants = schema["oneOf"].as_array().map(Vec::as_slice).unwrap_or_default();
    variants
        .iter()
        .map(|v| {
            let tagged = &v["properties"][tag];
            let name = tagged["const"].as_str().or_else(|| tagged["enum"][0].as_str()).unwrap_or_default().to_string();
            let required: Vec<&str> = v["required"].as_array().map_or(Vec::new(), |r| r.iter().filter_map(Value::as_str).collect());
            let fields = v["properties"]
                .as_object()
                .map(|props| {
                    props
                        .iter()
                        .filter(|(field, _)| *field != tag)
                        .map(|(field, prop)| {
                            let optional = if required.contains(&field.as_str()) { "" } else { "?" };
                            let values = choices(prop, defs);
                            let values = if values.is_empty() { String::new() } else { format!(" ({})", values.join(", ")) };
                            format!("`{field}{optional}`{values}")
                        })
                        .collect()
                })
                .unwrap_or_default();
            let description = v["description"].as_str().unwrap_or_default().split_whitespace().collect::<Vec<_>>().join(" ");
            let required = required.iter().filter(|f| **f != tag).map(|f| f.to_string()).collect();
            Variant { name, fields, description, group: v["x-group"].as_str().map(String::from), required }
        })
        .collect()
}

/// The values a field takes, when it is one of a few words (`left`, `right`…).
fn choices(prop: &Value, defs: &Value) -> Vec<String> {
    let prop = prop["anyOf"].as_array().and_then(|any| any.iter().find(|p| p["type"] != "null")).unwrap_or(prop);
    let def = prop["$ref"].as_str().and_then(|r| r.strip_prefix("#/$defs/")).map_or(prop, |name| &defs[name]);
    let words = def["enum"].as_array().cloned().unwrap_or_else(|| {
        def["oneOf"].as_array().map_or(Vec::new(), |one| one.iter().filter_map(|o| o.get("const").cloned()).collect())
    });
    words.iter().filter_map(Value::as_str).map(|w| format!("`{w}`")).collect()
}

fn row(v: &Variant) -> String {
    // A bar in a cell would end it.
    format!("| `{}` | {} | {} |\n", v.name, v.fields.join(", "), v.description.replace('|', "\\|"))
}

/// Every action: its name, what it does, and the fields it must be given
/// (the finder's command palette).
pub fn actions() -> Vec<(String, String, Vec<String>)> {
    variants(&schema()["actions"], "action").into_iter().map(|v| (v.name, v.description, v.required)).collect()
}

/// Markdown tables of every query and action, for agents.
pub fn reference() -> String {
    let schema = schema();
    let mut out = String::from("## Queries\n\n| Query | Fields | Answer |\n|---|---|---|\n");
    for v in variants(&schema["queries"], "query") {
        out += &row(&v);
    }
    out += "\n## Actions\n\n`chat` is optional where shown as `chat?`: it defaults to the chat on screen. \
            Actions marked *on screen* work on the chat on screen only (`open` it first). Actions that make \
            a chat answer with its id: `{\"ok\":true,\"chat\":5}`.\n";
    for v in variants(&schema["actions"], "action") {
        if let Some(group) = &v.group {
            out += &format!("\n**{group}**\n\n| Action | Fields | Does |\n|---|---|---|\n");
        }
        out += &row(&v);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_request_is_documented() {
        let schema = schema();
        for (kind, tag) in [("queries", "query"), ("actions", "action")] {
            let found = variants(&schema[kind], tag);
            assert!(found.len() > 3, "{kind}: {}", found.len());
            for v in found {
                assert!(!v.name.is_empty(), "a {tag} without a name");
                assert!(!v.description.is_empty(), "{tag} `{}` has no doc comment", v.name);
            }
        }
        let text = reference();
        assert!(text.contains("| `send` | `chat?`"), "{text}");
        assert!(text.contains("`side` (`right`, `left`, `all`)"), "{text}");
        assert!(text.contains("**Panes**"));
    }
}
