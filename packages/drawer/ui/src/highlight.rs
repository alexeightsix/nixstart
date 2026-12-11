//! Code's syntax colours, by what each stretch is (Rosé Pine's own
//! choices), for markdown's code blocks and the drawer's diffs.

use std::{ops::Range, sync::OnceLock};

use syntect::parsing::{ParseState, ScopeStack, SyntaxReference, SyntaxSet};

use crate::theme::*;

/// The grammars: syntect's and bat's extras (TypeScript, Nix, TOML, …).
fn syntaxes() -> &'static SyntaxSet {
    static SET: OnceLock<SyntaxSet> = OnceLock::new();
    SET.get_or_init(two_face::syntax::extra_newlines)
}

fn syntax<'a>(set: &'a SyntaxSet, lang: &str, code: &str) -> Option<&'a SyntaxReference> {
    let lang = lang.to_ascii_lowercase();
    let token = match lang.as_str() {
        // PHP's grammar starts in HTML until `<?php`; a snippet without it is PHP throughout.
        "php" if !code.contains("<?") => return set.find_syntax_by_name("PHP Source"),
        "shell" | "console" | "zsh" => "bash",
        "golang" => "go",
        "typescript" => "ts",
        "javascript" | "node" => "js",
        "python3" => "py",
        "c++" => "cpp",
        "c#" | "csharp" => "cs",
        other => other,
    };
    (!token.is_empty()).then(|| set.find_syntax_by_token(token)).flatten()
}

/// The code's colours, by what each stretch is (Rosé Pine's own choices).
pub fn highlight(lang: &str, code: &str) -> Vec<(Range<usize>, u32)> {
    let set = syntaxes();
    let Some(syntax) = syntax(set, lang, code) else { return Vec::new() };
    let mut state = ParseState::new(syntax);
    let mut stack = ScopeStack::new();
    let mut colors: Vec<(Range<usize>, u32)> = Vec::new();
    let mut paint = |range: Range<usize>, stack: &ScopeStack| {
        if let Some(color) = color(stack).filter(|_| !range.is_empty()) {
            match colors.last_mut() {
                Some((last, c)) if last.end == range.start && *c == color => last.end = range.end,
                _ => colors.push((range, color)),
            }
        }
    };
    let mut offset = 0;
    for line in code.split_inclusive('\n') {
        let Ok(ops) = state.parse_line(line, set) else { break };
        let mut at = 0;
        for (i, op) in ops {
            paint(offset + at..offset + i, &stack);
            at = i;
            stack.apply(&op).ok();
        }
        paint(offset + at..offset + line.len(), &stack);
        offset += line.len();
    }
    colors
}

fn color(stack: &ScopeStack) -> Option<u32> {
    for scope in stack.as_slice().iter().rev() {
        let name = scope.build_string();
        let is = |prefix: &str| name.starts_with(prefix);
        let color = if is("comment") {
            MUTED
        } else if is("string") || is("constant.character.escape") {
            GOLD
        } else if is("constant") {
            ROSE
        } else if is("entity.name.function") || is("support.function") || is("meta.function-call") || is("variable.function") {
            ROSE
        } else if is("entity.name.type") || is("entity.name.class") || is("support.type") || is("support.class") || is("entity.name.tag") {
            FOAM
        } else if is("storage") || is("keyword") {
            PINE
        } else if is("variable.parameter") || is("entity.other.attribute-name") || is("variable.language") {
            IRIS
        } else if is("punctuation") {
            SUBTLE
        } else if is("markup.heading") || is("invalid") {
            LOVE
        } else {
            continue;
        };
        return Some(color);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn popular_languages_are_highlighted() {
        let samples = [
            ("rust", "fn main() { let x = 1; }"),
            ("ts", "const x: number = 1;"),
            ("typescript", "interface A { b: string }"),
            ("js", "function f() { return 'a'; }"),
            ("php", "function f($a) { return $a; }"),
            ("go", "func main() { fmt.Println(\"hi\") }"),
            ("python", "def f():\n    return 1"),
            ("bash", "echo \"$HOME\" # home"),
            ("nix", "{ pkgs, ... }: { x = 1; }"),
            ("toml", "[a]\nb = \"c\""),
            ("json", "{\"a\": 1}"),
            ("java", "class A { int b; }"),
            ("c", "int main(void) { return 0; }"),
            ("cpp", "int main() { std::cout << 1; }"),
            ("ruby", "def f; end"),
            ("sql", "SELECT a FROM b;"),
            ("yaml", "a: 1"),
            ("lua", "local a = 1"),
            ("kotlin", "fun main() {}"),
            ("swift", "func f() {}"),
            ("html", "<div class=\"a\"></div>"),
            ("css", "a { color: red; }"),
            ("diff", "+added\n-removed"),
        ];
        for (lang, code) in samples {
            assert!(!highlight(lang, code).is_empty(), "{lang} was not highlighted");
        }
        assert!(highlight("", "plain").is_empty());
    }
}
