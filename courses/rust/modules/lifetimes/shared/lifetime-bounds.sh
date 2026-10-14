# the lifetime-bounds lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/cursor/src/lib.rs ]; then
  lib /home/learner/lab/crates/cursor
  cat > /home/learner/lab/crates/cursor/src/lib.rs <<'RS'
/// Splits the first word off `rest`, and moves `rest` past it. Whitespace before the word is
/// skipped. `None` once only whitespace is left, and `rest` is empty then.
pub fn next_word<'a>(rest: &'a mut &'a str) -> Option<&'a str> {
    let text = rest.trim_start();
    if text.is_empty() {
        *rest = text;
        return None;
    }
    let end = text.find(char::is_whitespace).unwrap_or(text.len());
    let (word, tail) = text.split_at(end);
    *rest = tail;
    Some(word)
}

/// Every word of `text`, in order.
pub fn words(text: &str) -> Vec<&str> {
    let mut rest = text;
    let mut found = Vec::new();
    while let Some(word) = next_word(&mut rest) {
        found.push(word);
    }
    found
}
RS
fi
if [ ! -e /home/learner/lab/crates/report/src/lib.rs ]; then
  lib /home/learner/lab/crates/report
  cat > /home/learner/lab/crates/report/src/lib.rs <<'RS'
use std::fmt::Display;

/// Values to print later, one per line.
#[derive(Default)]
pub struct Report {
    lines: Vec<Box<dyn Display>>,
}

impl Report {
    pub fn new() -> Self {
        Self::default()
    }

    /// Keeps `item`, to print when the report is rendered.
    pub fn add<T: Display + 'static>(&mut self, item: T) {
        self.lines.push(Box::new(item));
    }

    /// Each value on a line of its own, after `- `.
    pub fn render(&self) -> String {
        let mut out = String::new();
        for line in &self.lines {
            out += &format!("- {line}\n");
        }
        out
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/entries/src/lib.rs ]; then
  lib /home/learner/lab/crates/entries
  cat > /home/learner/lab/crates/entries/src/lib.rs <<'RS'
/// A value parsed from one line of text.
pub trait FromLine: Sized {
    /// The value in `line`, or `None` when the line doesn't hold one.
    fn from_line(line: &str) -> Option<Self>;
}

/// A `key = value` line, with the whitespace around both trimmed.
pub struct Entry<'a> {
    pub key: &'a str,
    pub value: &'a str,
}

impl<'a> FromLine for Entry<'a> {
    fn from_line(line: &str) -> Option<Self> {
        let (key, value) = line.split_once('=')?;
        Some(Entry {
            key: key.trim(),
            value: value.trim(),
        })
    }
}

impl FromLine for u32 {
    fn from_line(line: &str) -> Option<Self> {
        line.trim().parse().ok()
    }
}

/// The values of the lines of `text` that hold one, in order.
pub fn parse_all<T: FromLine>(text: &str) -> Vec<T> {
    let mut items = Vec::new();
    for line in text.lines() {
        if let Some(item) = T::from_line(line) {
            items.push(item);
        }
    }
    items
}
RS
fi
