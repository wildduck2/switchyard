# the static lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/reasons/src/lib.rs ]; then
  lib /home/learner/lab/crates/reasons
  cat > /home/learner/lab/crates/reasons/src/lib.rs <<'RS'
/// HTTP status codes and their reason phrases.
static REASONS: [(u16, &str); 4] = [
    (200, "OK"),
    (301, "Moved Permanently"),
    (404, "Not Found"),
    (500, "Internal Server Error"),
];

/// The reason phrase for `code`, or `Unknown`.
pub fn reason(code: u16) -> &str {
    for (known, text) in REASONS {
        if known == code {
            return text;
        }
    }
    "Unknown"
}

/// The reason for the status code at the start of `line`, such as `404 /missing`, or None
/// when the line doesn't start with a number.
pub fn reason_in(line: &str) -> Option<&str> {
    let code = line.split_whitespace().next()?.parse().ok()?;
    Some(reason(code))
}
RS
fi
if [ ! -e /home/learner/lab/crates/background/src/lib.rs ]; then
  lib /home/learner/lab/crates/background
  cat > /home/learner/lab/crates/background/src/lib.rs <<'RS'
use std::fmt::Debug;
use std::thread::{self, JoinHandle};

/// Formats `value` with `{:?}` on a thread of its own.
pub fn debug_in_background<T: Debug + Send>(value: T) -> JoinHandle<String> {
    thread::spawn(move || format!("{value:?}"))
}

/// Formats each value on a thread of its own, and returns the strings in order.
pub fn debug_all<T: Debug + Send>(values: Vec<T>) -> Vec<String> {
    let mut handles = Vec::new();
    for value in values {
        handles.push(debug_in_background(value));
    }
    let mut strings = Vec::new();
    for handle in handles {
        strings.push(handle.join().unwrap());
    }
    strings
}
RS
fi
if [ ! -e /home/learner/lab/crates/halves/src/lib.rs ]; then
  lib /home/learner/lab/crates/halves
  cat > /home/learner/lab/crates/halves/src/lib.rs <<'RS'
use std::thread;

/// Sums each half of `numbers` on a thread of its own, and adds the two sums.
pub fn parallel_sum(numbers: &[i64]) -> i64 {
    let (left, right) = numbers.split_at(numbers.len() / 2);
    let a = thread::spawn(move || sum(left));
    let b = thread::spawn(move || sum(right));
    a.join().unwrap() + b.join().unwrap()
}

/// The longest line of `text`, the first on a tie, found by two threads, one for each half
/// of the lines.
pub fn longest_line(text: &str) -> &str {
    let lines: Vec<&str> = text.lines().collect();
    let (top, bottom) = lines.split_at(lines.len() / 2);
    let a = thread::spawn(move || longest(top));
    let b = thread::spawn(move || longest(bottom));
    let (a, b) = (a.join().unwrap(), b.join().unwrap());
    if b.len() > a.len() { b } else { a }
}

fn sum(numbers: &[i64]) -> i64 {
    let mut total = 0;
    for n in numbers {
        total += n;
    }
    total
}

fn longest<'a>(lines: &[&'a str]) -> &'a str {
    let mut best = "";
    for &line in lines {
        if line.len() > best.len() {
            best = line;
        }
    }
    best
}
RS
fi
