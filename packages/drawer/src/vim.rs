//! A one-line prompt editor with vim keys. Starts in insert mode, like a
//! prompt; Escape goes to normal mode. Covers the motions and edits that make
//! sense on a single line, not counts, registers or undo.

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Mode {
    #[default]
    Insert,
    Normal,
}

/// What a key did, so the caller knows whether to redraw or send.
#[derive(PartialEq, Debug)]
pub enum Outcome {
    Changed,
    Submit(String),
    Ignored,
}

#[derive(Default)]
pub struct Editor {
    text: Vec<char>,
    /// A char index: before which char the bar sits in insert mode, under
    /// which char the block sits in normal mode.
    cursor: usize,
    mode: Mode,
    /// The first key of `dd` or `cc`.
    pending: Option<char>,
}

impl Editor {
    /// Editing `text` from its end, in insert mode.
    pub fn with_text(text: &str) -> Self {
        let text: Vec<char> = text.chars().collect();
        Self { cursor: text.len(), text, ..Self::default() }
    }

    pub fn text(&self) -> String {
        self.text.iter().collect()
    }

    pub fn cursor(&self) -> usize {
        self.cursor
    }

    pub fn mode(&self) -> Mode {
        self.mode
    }

    /// One keypress. `key` is GPUI's key name ("escape", "left", "a"),
    /// `typed` the character it produced, which tells `a` from `A`.
    pub fn key(&mut self, key: &str, typed: Option<&str>) -> Outcome {
        if key == "enter" {
            return self.submit();
        }
        let typed = typed.and_then(|t| (t.chars().count() == 1).then(|| t.chars().next().unwrap()));
        match self.mode {
            Mode::Insert => self.insert_key(key, typed),
            Mode::Normal => self.normal_key(key, typed),
        }
    }

    fn submit(&mut self) -> Outcome {
        let text = self.text().trim().to_string();
        if text.is_empty() {
            return Outcome::Ignored;
        }
        *self = Self::default();
        Outcome::Submit(text)
    }

    fn insert_key(&mut self, key: &str, typed: Option<char>) -> Outcome {
        match key {
            "escape" => {
                self.mode = Mode::Normal;
                self.cursor = self.cursor.saturating_sub(1);
            }
            "backspace" if self.cursor > 0 => {
                self.cursor -= 1;
                self.text.remove(self.cursor);
            }
            "left" => self.cursor = self.cursor.saturating_sub(1),
            "right" => self.cursor = (self.cursor + 1).min(self.text.len()),
            "home" => self.cursor = 0,
            "end" => self.cursor = self.text.len(),
            _ => match typed {
                Some(c) if !c.is_control() => {
                    self.text.insert(self.cursor, c);
                    self.cursor += 1;
                }
                _ => return Outcome::Ignored,
            },
        }
        Outcome::Changed
    }

    fn normal_key(&mut self, key: &str, typed: Option<char>) -> Outcome {
        let c = match (key, typed) {
            ("left", _) => 'h',
            ("right", _) => 'l',
            (_, Some(c)) => c,
            _ => return Outcome::Ignored,
        };
        if let Some(first) = self.pending.take() {
            match (first, c) {
                ('d', 'd') => self.clear(Mode::Normal),
                ('c', 'c') => self.clear(Mode::Insert),
                _ => return Outcome::Ignored,
            }
            return Outcome::Changed;
        }
        let end = self.text.len();
        match c {
            'h' => self.cursor = self.cursor.saturating_sub(1),
            'l' => self.cursor += 1,
            '0' | '^' => self.cursor = 0,
            '$' => self.cursor = end,
            'w' => self.cursor = self.next_word(),
            'b' => self.cursor = self.previous_word(),
            'e' => self.cursor = self.word_end(),
            'x' if self.cursor < end => {
                self.text.remove(self.cursor);
            }
            'X' if self.cursor > 0 => {
                self.cursor -= 1;
                self.text.remove(self.cursor);
            }
            'i' => self.mode = Mode::Insert,
            'a' => self.insert_at((self.cursor + 1).min(end)),
            'I' => self.insert_at(0),
            'A' => self.insert_at(end),
            'D' => self.text.truncate(self.cursor),
            'C' => {
                self.text.truncate(self.cursor);
                self.insert_at(self.cursor);
            }
            's' if self.cursor < end => {
                self.text.remove(self.cursor);
                self.mode = Mode::Insert;
            }
            'S' => self.clear(Mode::Insert),
            'd' | 'c' => self.pending = Some(c),
            _ => return Outcome::Ignored,
        }
        self.clamp();
        Outcome::Changed
    }

    fn insert_at(&mut self, cursor: usize) {
        self.cursor = cursor;
        self.mode = Mode::Insert;
    }

    fn clear(&mut self, mode: Mode) {
        self.text.clear();
        self.cursor = 0;
        self.mode = mode;
    }

    /// Normal mode sits on a char, never past the last one.
    fn clamp(&mut self) {
        if self.mode == Mode::Normal {
            self.cursor = self.cursor.min(self.text.len().saturating_sub(1));
        }
    }

    fn class(&self, i: usize) -> Class {
        Class::of(self.text[i])
    }

    fn next_word(&self) -> usize {
        let (mut i, end) = (self.cursor, self.text.len());
        if i < end {
            let start = self.class(i);
            while i < end && self.class(i) == start && start != Class::Space {
                i += 1;
            }
        }
        while i < end && self.class(i) == Class::Space {
            i += 1;
        }
        i
    }

    fn previous_word(&self) -> usize {
        let mut i = self.cursor;
        while i > 0 && self.class(i - 1) == Class::Space {
            i -= 1;
        }
        if i > 0 {
            let class = self.class(i - 1);
            while i > 0 && self.class(i - 1) == class {
                i -= 1;
            }
        }
        i
    }

    fn word_end(&self) -> usize {
        let end = self.text.len();
        let mut i = self.cursor + 1;
        while i < end && self.class(i) == Class::Space {
            i += 1;
        }
        if i >= end {
            return end;
        }
        let class = self.class(i);
        while i + 1 < end && self.class(i + 1) == class {
            i += 1;
        }
        i
    }
}

/// What vim's word motions stop between.
#[derive(PartialEq, Clone, Copy)]
enum Class {
    Space,
    Word,
    Punctuation,
}

impl Class {
    fn of(c: char) -> Self {
        if c.is_whitespace() {
            Self::Space
        } else if c.is_alphanumeric() || c == '_' {
            Self::Word
        } else {
            Self::Punctuation
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Feeds keys: one char is a typed key, a bracketed name like <escape>
    /// is a named one.
    fn feed(editor: &mut Editor, keys: &str) -> Outcome {
        let mut last = Outcome::Ignored;
        let mut rest = keys;
        while let Some(c) = rest.chars().next() {
            if c == '<' {
                let close = rest.find('>').unwrap();
                last = editor.key(&rest[1..close], None);
                rest = &rest[close + 1..];
            } else {
                let s = c.to_string();
                last = editor.key(&s.to_lowercase(), Some(&s));
                rest = &rest[c.len_utf8()..];
            }
        }
        last
    }

    #[test]
    fn types_in_insert_mode_from_the_start() {
        let mut e = Editor::default();
        feed(&mut e, "hello");
        assert_eq!((e.text(), e.cursor(), e.mode()), ("hello".into(), 5, Mode::Insert));
    }

    #[test]
    fn escape_steps_back_onto_the_last_char() {
        let mut e = Editor::default();
        feed(&mut e, "hi<escape>");
        assert_eq!((e.cursor(), e.mode()), (1, Mode::Normal));
    }

    #[test]
    fn word_motions_and_delete() {
        let mut e = Editor::default();
        feed(&mut e, "hello big world<escape>0wx");
        assert_eq!(e.text(), "hello ig world");
        feed(&mut e, "e");
        assert_eq!(e.cursor(), 7);
        feed(&mut e, "b");
        assert_eq!(e.cursor(), 6);
        feed(&mut e, "$");
        assert_eq!(e.cursor(), 13);
    }

    #[test]
    fn append_change_and_clear() {
        let mut e = Editor::default();
        feed(&mut e, "abc<escape>0Ad");
        assert_eq!(e.text(), "abcd");
        feed(&mut e, "<escape>0C");
        assert_eq!((e.text(), e.mode()), ("".into(), Mode::Insert));
        feed(&mut e, "xyz<escape>dd");
        assert_eq!((e.text(), e.mode()), ("".into(), Mode::Normal));
    }

    #[test]
    fn with_text_edits_from_the_end() {
        let mut e = Editor::with_text("Chat 1");
        feed(&mut e, "<backspace>2");
        assert_eq!(e.text(), "Chat 2");
    }

    #[test]
    fn enter_submits_and_resets() {
        let mut e = Editor::default();
        assert_eq!(feed(&mut e, "  hi  <enter>"), Outcome::Submit("hi".into()));
        assert_eq!((e.text(), e.mode()), ("".into(), Mode::Insert));
        assert_eq!(feed(&mut e, "<enter>"), Outcome::Ignored);
    }
}
