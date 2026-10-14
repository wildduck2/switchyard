# the elision-rules lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/tagbag/src/lib.rs ]; then
  lib /home/learner/lab/crates/tagbag
  cat > /home/learner/lab/crates/tagbag/src/lib.rs <<'RS'
/// Adds the tags of `post` to `tags`, in order: each word that starts with `#`, without the `#`.
pub fn collect_tags(tags: &mut Vec<&str>, post: &str) {
    for word in post.split_whitespace() {
        if let Some(tag) = word.strip_prefix('#') {
            tags.push(tag);
        }
    }
}

/// Adds the tags in `more` to the end of `tags`.
pub fn merge(tags: &mut Vec<&str>, more: &[&str]) {
    for &tag in more {
        tags.push(tag);
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/shelf/src/lib.rs ]; then
  lib /home/learner/lab/crates/shelf
  cat > /home/learner/lab/crates/shelf/src/lib.rs <<'RS'
/// Books on a shelf, by title.
pub struct Shelf {
    books: Vec<String>,
}

impl Shelf {
    pub fn new(titles: &[&str]) -> Shelf {
        let mut books = Vec::new();
        for title in titles {
            books.push(title.to_string());
        }
        Shelf { books }
    }

    /// The first title that contains `word`.
    pub fn find(&self, word: &str) -> Option<&str> {
        for book in &self.books {
            if book.contains(word) {
                return Some(book.as_str());
            }
        }
        None
    }

    /// The first title that contains `word`, or `default` if none does.
    pub fn find_or(&self, word: &str, default: &str) -> &str {
        match self.find(word) {
            Some(title) => title,
            None => default,
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/spans/src/lib.rs ]; then
  lib /home/learner/lab/crates/spans
  cat > /home/learner/lab/crates/spans/src/lib.rs <<'RS'
/// A word of a line, and the byte it starts at.
#[derive(Debug, PartialEq)]
pub struct Span<'a> {
    pub text: &'a str,
    pub start: usize,
}

/// The words of `line`, in order, each with the byte it starts at.
pub fn spans(line: &str) -> Vec<Span> {
    let mut out = Vec::new();
    let mut start = None;
    for (i, c) in line.char_indices() {
        match (c.is_whitespace(), start) {
            (false, None) => start = Some(i),
            (true, Some(s)) => {
                out.push(Span {
                    text: &line[s..i],
                    start: s,
                });
                start = None;
            }
            _ => {}
        }
    }
    if let Some(s) = start {
        out.push(Span {
            text: &line[s..],
            start: s,
        });
    }
    out
}

/// The first word of `line` that starts with an uppercase letter.
pub fn first_capital(line: &str) -> Option<Span> {
    for span in spans(line) {
        let first = span.text.chars().next().unwrap_or(' ');
        if first.is_uppercase() {
            return Some(span);
        }
    }
    None
}

/// The text of the longest span, the first of them on a tie, or "" if there are none.
pub fn longest_word(spans: &[Span]) -> &str {
    let mut best = "";
    for span in spans {
        if span.text.len() > best.len() {
            best = span.text;
        }
    }
    best
}
RS
fi
