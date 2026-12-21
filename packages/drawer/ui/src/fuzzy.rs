//! Fuzzy matching, as a finder ranks what is typed against: each query
//! character in order, anywhere in the candidate, scored higher when they
//! run together, start words, or come early. Smart case: a query with a
//! capital letter matches case exactly, else case is ignored. Words of the
//! query (split on spaces) must all match, in any order.

use std::rc::Rc;

/// What a matcher gives for a candidate it matches: a score (higher is
/// better) and the matched characters' positions (char indices, ascending).
pub type Scored = (i64, Vec<usize>);

/// Scores a query against a candidate, or `None` when it does not match.
/// [`fuzzy_match`] is the default; [`substring_match`] is another.
pub type Matcher = Rc<dyn Fn(&str, &str) -> Option<Scored>>;

/// A candidate that matched, as [`rank`] returns it.
#[derive(Clone, Debug, PartialEq)]
pub struct Match {
    /// Its index in the candidates given.
    pub index: usize,
    pub score: i64,
    /// Matched characters, as char indices into the candidate.
    pub positions: Vec<usize>,
}

const MATCH: i64 = 16;
const CONSECUTIVE: i64 = 12;
const GAP: i64 = 1;
const START: i64 = 10;
const WORD: i64 = 8;
const CAMEL: i64 = 7;
const NONE: i64 = i64::MIN / 2;

fn smart_case(query: &str) -> bool {
    query.chars().any(char::is_uppercase)
}

fn fold(c: char, exact: bool) -> char {
    if exact { c } else { c.to_lowercase().next().unwrap_or(c) }
}

/// The bonus for a match at `j`: the start, after a separator, or a capital
/// after a small letter.
fn bonus(chars: &[char], j: usize) -> i64 {
    let Some(&prev) = j.checked_sub(1).and_then(|p| chars.get(p)) else { return START };
    let c = chars[j];
    if matches!(prev, '/' | '\\' | '_' | '-' | '.' | ' ' | ':' | '(' | '[') {
        WORD
    } else if prev.is_lowercase() && c.is_uppercase() {
        CAMEL
    } else {
        0
    }
}

/// One word of the query against the candidate: the best alignment, by
/// dynamic programming over (query char, candidate char).
fn match_word(word: &[char], chars: &[char], exact: bool) -> Option<Scored> {
    let (m, n) = (word.len(), chars.len());
    let folded: Vec<char> = chars.iter().map(|&c| fold(c, exact)).collect();
    // Cheap reject: not even a subsequence.
    let mut it = folded.iter();
    if !word.iter().all(|w| it.any(|c| c == w)) {
        return None;
    }
    // hit[i][j]: query[..=i] matched with query[i] exactly at j; best[i][j]: at or before j.
    let mut hit = vec![vec![NONE; n]; m];
    let mut best = vec![vec![NONE; n]; m];
    for i in 0..m {
        for j in 0..n {
            if folded[j] == word[i] {
                let base = MATCH + bonus(chars, j);
                hit[i][j] = if i == 0 {
                    // Earlier is a little better.
                    base - j.min(20) as i64
                } else if j > 0 {
                    let run = hit[i - 1][j - 1].saturating_add(CONSECUTIVE);
                    let from = best[i - 1][j - 1].max(run);
                    if from <= NONE { NONE } else { base + from }
                } else {
                    NONE
                };
            }
            let before = if j > 0 { best[i][j - 1] - GAP } else { NONE };
            best[i][j] = hit[i][j].max(before);
        }
    }
    let score = best[m - 1][n - 1];
    if score <= NONE / 2 {
        return None;
    }
    // Walk back from the end to the positions that made the score.
    let mut positions = vec![0; m];
    let mut j = n;
    let mut run = false;
    for i in (0..m).rev() {
        loop {
            j = j.checked_sub(1)?;
            if hit[i][j] > NONE && (run || hit[i][j] == best[i][j]) {
                run = i > 0 && j > 0 && hit[i][j] == MATCH + bonus(chars, j) + hit[i - 1][j - 1] + CONSECUTIVE;
                positions[i] = j;
                break;
            }
        }
    }
    Some((score, positions))
}

/// Fuzzy-matches `query` against `candidate`: each word of the query a
/// subsequence of it, with smart case. An empty query matches everything,
/// with score 0 and no positions.
pub fn fuzzy_match(query: &str, candidate: &str) -> Option<Scored> {
    let exact = smart_case(query);
    let chars: Vec<char> = candidate.chars().collect();
    let (mut score, mut positions) = (0, Vec::new());
    for word in query.split_whitespace() {
        let word: Vec<char> = word.chars().map(|c| fold(c, exact)).collect();
        let (s, p) = match_word(&word, &chars, exact)?;
        score += s;
        positions.extend(p);
    }
    positions.sort_unstable();
    positions.dedup();
    Some((score, positions))
}

/// Matches each word of `query` as a plain substring (smart case): what
/// telescope calls an exact matcher. Earlier hits score higher.
pub fn substring_match(query: &str, candidate: &str) -> Option<Scored> {
    let exact = smart_case(query);
    let chars: Vec<char> = candidate.chars().map(|c| fold(c, exact)).collect();
    let (mut score, mut positions) = (0, Vec::new());
    for word in query.split_whitespace() {
        let word: Vec<char> = word.chars().map(|c| fold(c, exact)).collect();
        let at = chars.windows(word.len()).position(|w| w == word.as_slice())?;
        score -= at as i64;
        positions.extend(at..at + word.len());
    }
    positions.sort_unstable();
    positions.dedup();
    Some((score, positions))
}

/// The candidates `matcher` accepts, best first: by score, then the
/// shorter (only when something was typed), then in the order given.
pub fn rank_with<S: AsRef<str>>(query: &str, candidates: &[S], matcher: &dyn Fn(&str, &str) -> Option<Scored>) -> Vec<Match> {
    let typed = !query.trim().is_empty();
    let mut matches: Vec<(Match, usize)> = candidates
        .iter()
        .enumerate()
        .filter_map(|(index, c)| {
            let c = c.as_ref();
            let len = if typed { c.chars().count() } else { 0 };
            matcher(query, c).map(|(score, positions)| (Match { index, score, positions }, len))
        })
        .collect();
    matches.sort_by(|(a, al), (b, bl)| b.score.cmp(&a.score).then(al.cmp(bl)).then(a.index.cmp(&b.index)));
    matches.into_iter().map(|(m, _)| m).collect()
}

/// [`rank_with`] the fuzzy matcher.
pub fn rank<S: AsRef<str>>(query: &str, candidates: &[S]) -> Vec<Match> {
    rank_with(query, candidates, &fuzzy_match)
}

/// Char positions in `text` as byte ranges, neighbours joined: what text
/// highlights take.
pub fn match_ranges(text: &str, positions: &[usize]) -> Vec<std::ops::Range<usize>> {
    let mut ranges: Vec<std::ops::Range<usize>> = Vec::new();
    let mut wanted = positions.iter().peekable();
    for (n, (at, c)) in text.char_indices().enumerate() {
        while wanted.next_if(|&&p| p < n).is_some() {}
        if wanted.next_if(|&&p| p == n).is_none() {
            continue;
        }
        let end = at + c.len_utf8();
        match ranges.last_mut() {
            Some(last) if last.end == at => last.end = end,
            _ => ranges.push(at..end),
        }
    }
    ranges
}

#[cfg(test)]
mod tests {
    use super::*;

    fn order<'a>(query: &str, list: &[&'a str]) -> Vec<&'a str> {
        rank(query, list).into_iter().map(|m| list[m.index]).collect()
    }

    #[test]
    fn ranks_runs_and_word_starts_first() {
        let list = ["src/drawer/mod.rs", "packages/drawer/ui/src/fuzzy.rs", "ui/fuzzy.rs", "fuzz_target.rs"];
        assert_eq!(order("fuzzy", &list), ["ui/fuzzy.rs", "packages/drawer/ui/src/fuzzy.rs"]);
        assert_eq!(order("fz", &["fizz", "fuzz_z", "f/z"])[0], "f/z");
        assert_eq!(order("dm", &["random", "drawer/mod.rs"])[0], "drawer/mod.rs");
        assert_eq!(order("pm", &["prompt", "PickerMatch"])[0], "PickerMatch");
    }

    #[test]
    fn empty_query_keeps_the_order() {
        assert_eq!(order("", &["bb", "a", "c"]), ["bb", "a", "c"]);
        assert_eq!(order("  ", &["b", "a"]), ["b", "a"]);
    }

    #[test]
    fn smart_case() {
        assert!(fuzzy_match("abc", "ABC").is_some());
        assert!(fuzzy_match("Abc", "abc").is_none());
        assert!(fuzzy_match("Abc", "xAbc").is_some());
        assert!(fuzzy_match("abd", "abc").is_none());
    }

    #[test]
    fn positions_are_the_best_alignment() {
        assert_eq!(fuzzy_match("abc", "a_b_abc").unwrap().1, [4, 5, 6]);
        assert_eq!(fuzzy_match("mr", "drawer/mod.rs").unwrap().1, [7, 11]);
        assert_eq!(fuzzy_match("été", "un été").unwrap().1, [3, 4, 5]);
        // Every word must match; positions of both, in order.
        assert_eq!(fuzzy_match("rs mod", "mod.rs").unwrap().1, [0, 1, 2, 4, 5]);
        assert!(fuzzy_match("mod xyz", "mod.rs").is_none());
    }

    #[test]
    fn substring_matcher() {
        assert_eq!(substring_match("od", "mod.rs"), Some((-1, vec![1, 2])));
        assert!(substring_match("mr", "mod.rs").is_none());
        let list = ["xab", "ab"];
        assert_eq!(rank_with("ab", &list, &substring_match)[0].index, 1);
    }

    #[test]
    fn ranges_are_bytes_joined() {
        assert_eq!(match_ranges("un été", &[3, 4, 5]), [3..8]);
        assert_eq!(match_ranges("abcd", &[0, 2, 3]), [0..1, 2..4]);
        assert_eq!(match_ranges("ab", &[5]), Vec::<std::ops::Range<usize>>::new());
    }
}
