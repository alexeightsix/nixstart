//! The answer card: the questions an agent's reply asks, read from its
//! text, and the user's answer to each, sent back as one message.

/// One question of a reply.
#[derive(Clone, Debug, PartialEq)]
pub struct Row {
    /// "Q1", as the reply numbers it, or as the card does.
    pub id: String,
    pub title: String,
    pub text: String,
    /// Answers to click: the options its body lists, then Yes and No for a yes/no question.
    pub options: Vec<String>,
    /// What the agent recommends (the line after ➡️).
    pub recommended: Option<String>,
}

/// The card of reply `message`: its questions and what is answered so far.
#[derive(Clone, Debug, PartialEq)]
pub struct Card {
    pub message: usize,
    pub rows: Vec<Row>,
    /// The answers, by row; empty while unanswered.
    pub answers: Vec<String>,
    /// Shown whole, rather than behind its "Answer" button.
    pub open: bool,
    /// The reply numbered its questions (❓ **Qn**): answered `Qn: …` even when there is one.
    numbered: bool,
}

impl Card {
    /// The card for reply `message`, when its text asks something.
    pub fn parse(message: usize, reply: &str) -> Option<Card> {
        let (rows, numbered) = match quest_rows(reply) {
            rows if !rows.is_empty() => (rows, true),
            _ => (plain_rows(reply), false),
        };
        if rows.is_empty() {
            return None;
        }
        // A quest round is open at once, and so is one question with answers to
        // click that ends the reply (not one the reply goes on to answer itself).
        let ends_asking = reply.trim_end().trim_end_matches('*').ends_with('?');
        let open = numbered || (rows.len() == 1 && !rows[0].options.is_empty() && ends_asking);
        Some(Card { message, answers: vec![String::new(); rows.len()], rows, open, numbered })
    }

    /// One plain question: its answer is the whole reply, and a click sends it.
    pub fn single(&self) -> bool {
        !self.numbered && self.rows.len() == 1
    }

    /// Fills every empty row that has a recommended answer with it.
    pub fn use_recommended(&mut self) {
        for (answer, row) in self.answers.iter_mut().zip(&self.rows) {
            if let Some(recommended) = row.recommended.as_ref().filter(|_| answer.trim().is_empty()) {
                *answer = recommended.clone();
            }
        }
    }

    /// The message that answers: `Qn: answer` a line, "no answer" for an
    /// empty row; one plain question's answer alone.
    pub fn reply(&self) -> Result<String, String> {
        if self.answers.iter().all(|a| a.trim().is_empty()) {
            return Err("no row is answered yet".into());
        }
        // One line per question: an answer of several lines is joined.
        let line = |a: &str| a.split_whitespace().collect::<Vec<_>>().join(" ");
        if self.single() {
            return Ok(line(&self.answers[0]));
        }
        let lines = self.rows.iter().zip(&self.answers).map(|(row, a)| {
            let a = line(a);
            format!("{}: {}", row.id, if a.is_empty() { "no answer" } else { &a })
        });
        Ok(lines.collect::<Vec<_>>().join("\n"))
    }
}

/// Rows of the quest format: `❓ **Qn** - **title**: body`, then `➡️ recommended`.
fn quest_rows(reply: &str) -> Vec<Row> {
    let mut rows: Vec<Row> = Vec::new();
    // Which part of the last row the lines go to: its body, or its recommendation.
    let mut recommending = false;
    for line in reply.lines() {
        let trimmed = line.trim();
        if let Some(head) = trimmed.strip_prefix('❓') {
            let (id, rest) = bold(head.trim());
            let id = id.unwrap_or_else(|| format!("Q{}", rows.len() + 1));
            let rest = rest.trim_start().trim_start_matches(['-', '–', '—']).trim_start();
            let (title, rest) = bold(rest);
            let (mut title, mut body) = (title.unwrap_or_default(), rest.trim());
            // `**title** (chat 72): body`: what follows the title, up to the colon, is the title's.
            match body.strip_prefix(':') {
                Some(after) => body = after.trim(),
                None => {
                    if let Some((extra, after)) = body.split_once(": ").filter(|(extra, _)| extra.chars().count() <= 30) {
                        title = format!("{title} {}", extra.trim()).trim().to_string();
                        body = after.trim();
                    }
                }
            }
            rows.push(Row { id, title, text: body.to_string(), options: Vec::new(), recommended: None });
            recommending = false;
            continue;
        }
        let Some(row) = rows.last_mut() else { continue };
        if trimmed == "---" {
            recommending = true;
            continue;
        }
        if let Some(recommended) = trimmed.strip_prefix("➡️").or_else(|| trimmed.strip_prefix('➡')) {
            row.recommended = Some(recommended.trim().to_string());
            recommending = true;
            continue;
        }
        // What follows the recommendation, or a ---, belongs to no question.
        if recommending {
            continue;
        }
        match list_item(trimmed) {
            Some(option) => row.options.push(option),
            None => append(&mut row.text, trimmed),
        }
    }
    for row in &mut rows {
        row.recommended = row.recommended.take().filter(|r| !r.is_empty());
        if questions(&row.text).last().is_some_and(|q| yes_no(q)) {
            row.options.extend(["Yes".to_string(), "No".to_string()]);
        }
    }
    rows
}

/// Rows of the questions (sentences ending in "?") in a reply's closing paragraphs.
fn plain_rows(reply: &str) -> Vec<Row> {
    // Code is not asking anything.
    let mut prose = String::new();
    let mut fenced = false;
    for line in reply.lines() {
        if line.trim_start().starts_with("```") {
            fenced = !fenced;
        } else if !fenced {
            prose.push_str(line);
            prose.push('\n');
        }
    }
    let paragraphs: Vec<&str> = prose.split("\n\n").map(str::trim).filter(|p| !p.is_empty()).collect();
    // shortcut: "closing paragraphs" are the last three; a question further up gets no row.
    let closing = &paragraphs[paragraphs.len().saturating_sub(3)..];
    let found = closing.iter().flat_map(|p| p.lines()).flat_map(|line| {
        let line = line.trim();
        questions(&unmarked(line).unwrap_or(line).trim_start_matches('#').replace("**", ""))
    });
    found
        .enumerate()
        .map(|(n, q)| Row {
            id: format!("Q{}", n + 1),
            title: String::new(),
            options: if yes_no(&q) { vec!["Yes".into(), "No".into()] } else { Vec::new() },
            text: q,
            recommended: None,
        })
        .collect()
}

/// `**bold** rest` as (bold, rest); (None, text) without it.
fn bold(text: &str) -> (Option<String>, &str) {
    text.strip_prefix("**")
        .and_then(|t| t.split_once("**"))
        .map_or((None, text), |(bold, rest)| (Some(bold.trim().to_string()), rest))
}

/// A list item's text, without its marker: `- a`, `* a`, `1. a`, `2) a`, `(b) a`, `b) a`.
fn unmarked(line: &str) -> Option<&str> {
    ["- ", "* ", "• "].iter().find_map(|m| line.strip_prefix(m)).or_else(|| {
        let marker = line.split_once(' ')?.0;
        let inner = marker.trim_start_matches('(').trim_end_matches(['.', ')']);
        let short = (inner.len() <= 2 && inner.chars().all(|c| c.is_ascii_digit())) || (inner.len() == 1 && inner.chars().all(|c| c.is_ascii_alphabetic()));
        (short && marker.len() > inner.len()).then(|| &line[marker.len() + 1..])
    })
}

/// A list item as an answer to click: `- **Rust**: fast` offers "Rust".
fn list_item(line: &str) -> Option<String> {
    let (label, rest) = bold(unmarked(line)?.trim());
    let label = label.unwrap_or_else(|| rest.replace("**", ""));
    (!label.is_empty()).then_some(label)
}

fn append(text: &mut String, line: &str) {
    if !line.is_empty() {
        if !text.is_empty() {
            text.push(' ');
        }
        text.push_str(line);
    }
}

/// The sentences of `text` that end in "?".
fn questions(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut start = 0;
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    for (n, &(at, c)) in chars.iter().enumerate() {
        let end = chars.get(n + 1).is_none_or(|(_, next)| next.is_whitespace());
        if matches!(c, '.' | '!' | '?') && end {
            let sentence = text[start..at + c.len_utf8()].trim();
            if c == '?' && sentence.len() > 1 {
                found.push(sentence.to_string());
            }
            start = at + c.len_utf8();
        }
    }
    found
}

/// Whether `question` is answered yes or no: it starts as one does, and offers no "or".
fn yes_no(question: &str) -> bool {
    const STARTS: [&str; 21] = [
        "should", "shall", "do", "does", "did", "is", "are", "was", "were", "can", "could", "will", "would", "have", "has", "may",
        "might", "must", "want", "ok", "okay",
    ];
    let lower = question.to_lowercase();
    let mut words = lower.split_whitespace();
    // "So, should I…": a lead-in before a comma is skipped.
    let first = match words.next() {
        Some(w) if w.ends_with(',') => words.next(),
        w => w,
    };
    let first = first.unwrap_or("").trim_matches(|c: char| !c.is_alphabetic());
    STARTS.contains(&first) && !lower.contains(" or ")
}

#[cfg(test)]
mod tests {
    use super::*;

    const QUEST: &str = "Two questions.\n\n\
        ❓ **Q1** - **How to commit**: About 90 files are not committed. Should I commit them in pieces, then push?\n\n\
        ➡️ Yes. One commit per area.\n\n---\n\n\
        ❓ **Q2** - **\"Kanban\"** (chat 72): Which board did you mean?\n\n\
        - **Todos**: the page that exists\n\
        - A board of chats\n\n\
        ➡️ The Todos board.\n\n---\n\n\
        Nothing is built yet.";

    #[test]
    fn quest_rounds_give_rows_with_choices_and_recommendations() {
        let card = Card::parse(4, QUEST).unwrap();
        assert!(card.open);
        assert_eq!(card.rows.len(), 2);
        let (q1, q2) = (&card.rows[0], &card.rows[1]);
        assert_eq!((q1.id.as_str(), q1.title.as_str()), ("Q1", "How to commit"));
        assert_eq!(q1.text, "About 90 files are not committed. Should I commit them in pieces, then push?");
        assert_eq!(q1.options, ["Yes", "No"]);
        assert_eq!(q1.recommended.as_deref(), Some("Yes. One commit per area."));
        assert_eq!((q2.id.as_str(), q2.title.as_str()), ("Q2", "\"Kanban\" (chat 72)"));
        assert_eq!(q2.options, ["Todos", "A board of chats"]);
        assert_eq!(q2.recommended.as_deref(), Some("The Todos board."));
    }

    #[test]
    fn a_trailing_yes_no_question_is_one_open_row() {
        let card = Card::parse(1, "The spec is at `spec.md`.\n\nDo you approve this spec?").unwrap();
        assert!(card.open);
        assert_eq!(card.rows.len(), 1);
        assert_eq!(card.rows[0].text, "Do you approve this spec?");
        assert_eq!(card.rows[0].options, ["Yes", "No"]);
    }

    #[test]
    fn a_question_the_reply_answers_itself_waits_behind_the_answer_button() {
        let card = Card::parse(1, "Did the tests pass? Yes, all 40 of them. The build is green and nothing is left.").unwrap();
        assert!(!card.open);
        assert_eq!(card.rows[0].text, "Did the tests pass?");
    }

    #[test]
    fn several_plain_questions_wait_behind_the_answer_button() {
        let reply = "Done with the parser.\n\n```rust\nlet a = b?;\n```\n\nWhat should the button say? And should it be blue or green?";
        let card = Card::parse(1, reply).unwrap();
        assert!(!card.open);
        let texts: Vec<_> = card.rows.iter().map(|r| (r.id.as_str(), r.text.as_str(), r.options.len())).collect();
        assert_eq!(texts, [("Q1", "What should the button say?", 0), ("Q2", "And should it be blue or green?", 0)]);
    }

    #[test]
    fn a_reply_that_asks_nothing_has_no_card() {
        assert_eq!(Card::parse(0, "Done. The tests pass. See https://x.io/?a=1 for more."), None);
        assert_eq!(Card::parse(0, ""), None);
    }

    #[test]
    fn recommended_fills_only_empty_rows_and_the_reply_has_a_line_per_question() {
        let mut card = Card::parse(4, QUEST).unwrap();
        assert!(card.reply().is_err());
        card.answers[1] = "A board of chats".into();
        card.use_recommended();
        assert_eq!(card.reply().unwrap(), "Q1: Yes. One commit per area.\nQ2: A board of chats");
        card.answers[0] = "No,\nkeep one".into();
        card.answers[1].clear();
        assert_eq!(card.reply().unwrap(), "Q1: No, keep one\nQ2: no answer");
    }

    #[test]
    fn one_plain_question_is_answered_alone() {
        let mut card = Card::parse(1, "Want me to push?").unwrap();
        card.answers[0] = "Yes".into();
        assert_eq!(card.reply().unwrap(), "Yes");
    }
}
