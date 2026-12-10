//! The agent's markdown, as blocks of text with their marks, and code
//! blocks with their syntax colours. No GPUI here: ui/markdown.rs draws it.

use std::{ops::Range, sync::OnceLock};

use pulldown_cmark::{CodeBlockKind, Event, HeadingLevel, Options, Parser, Tag, TagEnd};
use syntect::parsing::{ParseState, ScopeStack, SyntaxReference, SyntaxSet};

use crate::theme::*;

#[derive(Debug, PartialEq)]
pub enum Block {
    Text { kind: Kind, text: String, marks: Vec<(Range<usize>, Mark)> },
    /// A fenced or indented code block; a table is one too, laid out in
    /// columns, with no language.
    Code { lang: String, text: String, colors: Vec<(Range<usize>, u32)> },
    Rule,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Paragraph,
    Heading(u8),
    Quote,
    /// A list item, `depth` lists deep; its bullet or number starts the text.
    Item { depth: usize },
}

#[derive(Clone, Debug, PartialEq)]
pub enum Mark {
    Strong,
    Emphasis,
    Code,
    Strike,
    Link(String),
}

pub fn parse(markdown: &str) -> Vec<Block> {
    let options = Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TABLES | Options::ENABLE_TASKLISTS;
    let mut b = Builder::default();
    for event in Parser::new_ext(markdown, options) {
        b.event(event);
    }
    b.flush();
    b.blocks
}

#[derive(Default)]
struct Builder {
    blocks: Vec<Block>,
    /// The text block being written.
    text: Option<(Kind, String, Vec<(Range<usize>, Mark)>)>,
    /// Marks opened and not yet closed: where they start, and what.
    open: Vec<(usize, Mark)>,
    /// The code block being written: language, code.
    code: Option<(String, String)>,
    /// Each list being written: the next number, or None for bullets.
    lists: Vec<Option<u64>>,
    quotes: usize,
    /// The table being written: rows of cells.
    table: Option<Vec<Vec<String>>>,
}

impl Builder {
    fn event(&mut self, event: Event) {
        match event {
            Event::Start(tag) => self.start(tag),
            Event::End(tag) => self.end(tag),
            Event::Text(t) => self.push(&t),
            Event::Code(t) => {
                let at = self.len();
                self.push(&t);
                let end = self.len();
                self.mark(at..end, Mark::Code);
            }
            Event::SoftBreak => self.push(" "),
            Event::HardBreak => self.push("\n"),
            Event::Rule => {
                self.flush();
                self.blocks.push(Block::Rule);
            }
            Event::TaskListMarker(done) => self.push(if done { "☑ " } else { "☐ " }),
            Event::Html(t) | Event::InlineHtml(t) => self.push(&t),
            _ => {}
        }
    }

    fn start(&mut self, tag: Tag) {
        match tag {
            Tag::Paragraph => {
                // A loose list's item holds paragraphs: the first goes on its bullet's line.
                let bullet_only = matches!(&self.text, Some((Kind::Item { .. }, t, _)) if t.ends_with(' ') && t.trim_end().chars().count() <= 4);
                if !bullet_only {
                    self.begin(self.context());
                }
            }
            Tag::Heading { level, .. } => self.begin(Kind::Heading(heading(level))),
            Tag::BlockQuote(_) => {
                self.flush();
                self.quotes += 1;
            }
            Tag::CodeBlock(kind) => {
                self.flush();
                let lang = match kind {
                    CodeBlockKind::Fenced(info) => info.split_whitespace().next().unwrap_or("").to_string(),
                    CodeBlockKind::Indented => String::new(),
                };
                self.code = Some((lang, String::new()));
            }
            Tag::List(first) => {
                self.flush();
                self.lists.push(first);
            }
            Tag::Item => {
                let depth = self.lists.len();
                let bullet = match self.lists.last_mut() {
                    Some(Some(n)) => {
                        *n += 1;
                        format!("{}. ", *n - 1)
                    }
                    _ => "• ".to_string(),
                };
                self.begin(Kind::Item { depth });
                self.push(&bullet);
            }
            Tag::Table(_) => {
                self.flush();
                self.table = Some(Vec::new());
            }
            Tag::TableHead | Tag::TableRow => {
                if let Some(rows) = &mut self.table {
                    rows.push(Vec::new());
                }
            }
            Tag::TableCell => {
                if let Some(row) = self.table.as_mut().and_then(|rows| rows.last_mut()) {
                    row.push(String::new());
                }
            }
            Tag::Emphasis => self.open(Mark::Emphasis),
            Tag::Strong => self.open(Mark::Strong),
            Tag::Strikethrough => self.open(Mark::Strike),
            Tag::Link { dest_url, .. } | Tag::Image { dest_url, .. } => self.open(Mark::Link(dest_url.to_string())),
            _ => {}
        }
    }

    fn end(&mut self, tag: TagEnd) {
        match tag {
            TagEnd::Paragraph | TagEnd::Heading(_) | TagEnd::Item => self.flush(),
            TagEnd::BlockQuote(_) => {
                self.flush();
                self.quotes = self.quotes.saturating_sub(1);
            }
            TagEnd::CodeBlock => {
                if let Some((lang, mut text)) = self.code.take() {
                    if text.ends_with('\n') {
                        text.pop();
                    }
                    let colors = highlight(&lang, &text);
                    self.blocks.push(Block::Code { lang, text, colors });
                }
            }
            TagEnd::List(_) => {
                self.flush();
                self.lists.pop();
            }
            TagEnd::Table => {
                if let Some(rows) = self.table.take() {
                    self.blocks.push(Block::Code { lang: String::new(), text: columns(&rows), colors: Vec::new() });
                }
            }
            TagEnd::Emphasis | TagEnd::Strong | TagEnd::Strikethrough | TagEnd::Link | TagEnd::Image => {
                if let Some((at, mark)) = self.open.pop() {
                    let end = self.len();
                    self.mark(at..end, mark);
                }
            }
            _ => {}
        }
    }

    /// What a new paragraph is, given where it is.
    fn context(&self) -> Kind {
        if self.quotes > 0 { Kind::Quote } else { Kind::Paragraph }
    }

    fn begin(&mut self, kind: Kind) {
        self.flush();
        self.text = Some((kind, String::new(), Vec::new()));
    }

    fn flush(&mut self) {
        if let Some((kind, text, marks)) = self.text.take()
            && !text.trim().is_empty()
        {
            self.blocks.push(Block::Text { kind, text, marks });
        }
    }

    fn push(&mut self, s: &str) {
        if let Some((_, code)) = &mut self.code {
            return code.push_str(s);
        }
        if let Some(cell) = self.table.as_mut().and_then(|rows| rows.last_mut()).and_then(|row| row.last_mut()) {
            return cell.push_str(s);
        }
        let context = self.context();
        self.text.get_or_insert_with(|| (context, String::new(), Vec::new())).1.push_str(s);
    }

    fn len(&self) -> usize {
        self.text.as_ref().map_or(0, |(_, t, _)| t.len())
    }

    fn open(&mut self, mark: Mark) {
        let at = self.len();
        self.open.push((at, mark));
    }

    fn mark(&mut self, range: Range<usize>, mark: Mark) {
        if let Some((_, _, marks)) = &mut self.text
            && !range.is_empty()
        {
            marks.push((range, mark));
        }
    }
}

fn heading(level: HeadingLevel) -> u8 {
    match level {
        HeadingLevel::H1 => 1,
        HeadingLevel::H2 => 2,
        HeadingLevel::H3 => 3,
        HeadingLevel::H4 => 4,
        HeadingLevel::H5 => 5,
        HeadingLevel::H6 => 6,
    }
}

/// A table's rows as text, its columns padded to line up, the header
/// ruled off.
fn columns(rows: &[Vec<String>]) -> String {
    let n = rows.iter().map(Vec::len).max().unwrap_or(0);
    let widths: Vec<usize> =
        (0..n).map(|c| rows.iter().filter_map(|r| r.get(c)).map(|s| s.chars().count()).max().unwrap_or(0)).collect();
    let line = |row: &Vec<String>| {
        let cells = (0..n).map(|c| {
            let cell = row.get(c).map_or("", String::as_str);
            format!("{cell}{}", " ".repeat(widths[c] - cell.chars().count()))
        });
        cells.collect::<Vec<_>>().join("  │  ").trim_end().to_string()
    };
    let mut lines: Vec<String> = rows.iter().map(line).collect();
    if lines.len() > 1 {
        let rule = widths.iter().map(|w| "─".repeat(*w)).collect::<Vec<_>>().join("──┼──");
        lines.insert(1, rule);
    }
    lines.join("\n")
}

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

    fn kinds(blocks: &[Block]) -> Vec<String> {
        blocks
            .iter()
            .map(|b| match b {
                Block::Text { kind, text, .. } => format!("{kind:?}:{text}"),
                Block::Code { lang, text, .. } => format!("code[{lang}]:{text}"),
                Block::Rule => "rule".into(),
            })
            .collect()
    }

    #[test]
    fn blocks_and_lists() {
        let md = "# Title\n\nSome **bold** and `code`.\n\n- one\n- two\n  1. deep\n\n> quoted\n\n---\n\n```rust\nfn main() {}\n```\n";
        assert_eq!(
            kinds(&parse(md)),
            [
                "Heading(1):Title",
                "Paragraph:Some bold and code.",
                "Item { depth: 1 }:• one",
                "Item { depth: 1 }:• two",
                "Item { depth: 2 }:1. deep",
                "Quote:quoted",
                "rule",
                "code[rust]:fn main() {}",
            ]
        );
        let Block::Text { marks, .. } = &parse("Some **bold** and [a link](https://x.io).")[0] else { panic!() };
        assert_eq!(marks, &[(5..9, Mark::Strong), (14..20, Mark::Link("https://x.io".into()))]);
    }

    #[test]
    fn tables_line_up() {
        let blocks = parse("| a | bb |\n|---|---|\n| ccc | d |\n");
        assert_eq!(kinds(&blocks), ["code[]:a    │  bb\n─────┼────\nccc  │  d"]);
    }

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
