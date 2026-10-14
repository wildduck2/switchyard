# the property-testing lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/rle/Cargo.toml ]; then
  lib /home/learner/lab/crates/rle
  cat >> /home/learner/lab/crates/rle/Cargo.toml <<'TOML'
[dev-dependencies]
proptest = "1.12.0"
TOML
  cd /home/learner/lab/crates/rle
  cat > src/lib.rs <<'RS'
//! Run-length encoding: `aaabcc` is `3a1b2c`.

/// `text` with each run of the same character written as its length and the character: `aaab` is
/// `3a1b`. `text` must have no digits, which would be read as lengths.
pub fn encode(text: &str) -> String {
    let mut code = String::new();
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        let mut run = 1;
        while chars.peek() == Some(&c) {
            chars.next();
            run += 1;
        }
        code.push_str(&run.to_string());
        code.push(c);
    }
    code
}

/// The text `encode` made `code` from, or `None` if `encode` can't have made it: a character
/// without a length before it, or a length at the end.
pub fn decode(code: &str) -> Option<String> {
    let mut text = String::new();
    let mut run = 0;
    for c in code.chars() {
        if let Some(digit) = c.to_digit(10) {
            run = run * 10 + digit as usize;
        } else {
            if run == 0 {
                return None;
            }
            text.extend(std::iter::repeat_n(c, run));
            run = 0;
        }
    }
    (run == 0).then_some(text)
}
RS
  cargo generate-lockfile --offline -q
fi
if [ ! -e /home/learner/lab/crates/stats/Cargo.toml ]; then
  lib /home/learner/lab/crates/stats
  cat >> /home/learner/lab/crates/stats/Cargo.toml <<'TOML'
[dev-dependencies]
proptest = "1.12.0"
TOML
  cd /home/learner/lab/crates/stats
  cat > src/lib.rs <<'RS'
//! Statistics of whole numbers.

/// The mean of `values`, rounded toward zero, or `None` if there are none.
pub fn mean(values: &[i32]) -> Option<i32> {
    if values.is_empty() {
        return None;
    }
    let sum: i32 = values.iter().sum();
    Some(sum / values.len() as i32)
}
RS
  cargo generate-lockfile --offline -q
fi
if [ ! -e /home/learner/lab/crates/spans/Cargo.toml ]; then
  lib /home/learner/lab/crates/spans
  cat >> /home/learner/lab/crates/spans/Cargo.toml <<'TOML'
[dev-dependencies]
proptest = "1.12.0"
TOML
  cd /home/learner/lab/crates/spans
  cat > src/lib.rs <<'RS'
//! Spans of whole numbers.

/// The whole numbers from `start` to `end`, both included.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Span {
    start: u32,
    end: u32,
}

impl Span {
    /// The span from `start` to `end`.
    ///
    /// # Panics
    ///
    /// If `start` is after `end`.
    pub fn new(start: u32, end: u32) -> Span {
        assert!(start <= end, "start {start} is after end {end}");
        Span { start, end }
    }

    /// The first number in the span.
    pub fn start(self) -> u32 {
        self.start
    }

    /// The last number in the span.
    pub fn end(self) -> u32 {
        self.end
    }

    /// Whether `self` and `other` have a number in common.
    pub fn overlaps(self, other: Span) -> bool {
        self.start <= other.end && other.start <= self.end
    }

    /// The numbers `self` and `other` have in common, or `None` if they have none.
    pub fn intersection(self, other: Span) -> Option<Span> {
        let start = self.start.max(other.start);
        let end = self.end.min(other.end);
        (start <= end).then(|| Span::new(start, end))
    }
}
RS
  cargo generate-lockfile --offline -q
fi
