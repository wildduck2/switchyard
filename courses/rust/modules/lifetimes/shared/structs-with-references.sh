# the structs-with-references lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/quotes/src/lib.rs ]; then
  lib /home/learner/lab/crates/quotes
  cat > /home/learner/lab/crates/quotes/src/lib.rs <<'RS'
/// A quote and its author, borrowed from a line such as `Borrow it, don't take it. - Ferris`.
pub struct Quote<'a> {
    text: &'a str,
    author: &'a str,
}

impl Quote<'a> {
    /// Splits `line` at its last ` - `: the text before it, the author after it.
    pub fn parse(line: &str) -> Option<Self> {
        let (text, author) = line.rsplit_once(" - ")?;
        Some(Quote { text, author })
    }

    pub fn text(&self) -> &str {
        self.text
    }

    pub fn author(&self) -> &str {
        self.author
    }
}

impl Quote {
    /// The quote as `"text" (author)`.
    pub fn cite(&self) -> String {
        format!("\"{}\" ({})", self.text, self.author)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/headers/src/lib.rs ]; then
  lib /home/learner/lab/crates/headers
  cat > /home/learner/lab/crates/headers/src/lib.rs <<'RS'
/// Reads the `Name: value` lines at the top of a message, one at a time.
pub struct Headers<'a> {
    rest: &'a str,
}

impl<'a> Headers<'a> {
    pub fn new(message: &'a str) -> Self {
        Headers { rest: message }
    }

    /// The next header as (name, value), or None at the first line that isn't one.
    pub fn next_header(&mut self) -> Option<(&str, &str)> {
        let (line, after) = self.rest.split_once('\n')?;
        let (name, value) = line.split_once(": ")?;
        self.rest = after;
        Some((name, value))
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/records/src/lib.rs ]; then
  lib /home/learner/lab/crates/records
  cat > /home/learner/lab/crates/records/src/lib.rs <<'RS'
/// One `name,score` line, owned.
pub struct Record<'a> {
    line: String,
    name: &'a str,
    score: u32,
}

impl<'a> Record<'a> {
    /// Reads `name,score`, or returns None when there is no comma or the score isn't a number.
    pub fn parse(line: String) -> Option<Record<'a>> {
        let (name, score) = line.split_once(',')?;
        let score = score.trim().parse().ok()?;
        Some(Record { line, name, score })
    }

    pub fn name(&self) -> &str {
        self.name
    }

    pub fn score(&self) -> u32 {
        self.score
    }

    pub fn line(&self) -> &str {
        &self.line
    }
}
RS
fi
