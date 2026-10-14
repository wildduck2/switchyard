# the lifetime-annotations lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/names/src/lib.rs ]; then
  lib /home/learner/lab/crates/names
  cat > /home/learner/lab/crates/names/src/lib.rs <<'RS'
/// The initials of a name, each followed by a dot: "Grace Brewster Hopper" gives "G.B.H.".
pub fn initials<'a>(name: &'a str) -> &'a str {
    let mut out = String::new();
    for word in name.split_whitespace() {
        if let Some(c) = word.chars().next() {
            out.push(c);
            out.push('.');
        }
    }
    &out
}

/// The name as a list sorts it, last word first: "Hopper, Grace Brewster" for "Grace Brewster
/// Hopper". A name of one word stays as it is, trimmed.
pub fn sort_key<'a>(name: &'a str) -> &'a str {
    match name.trim().rsplit_once(' ') {
        Some((first, last)) => &format!("{last}, {}", first.trim()),
        None => name.trim(),
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/queues/src/lib.rs ]; then
  lib /home/learner/lab/crates/queues
  cat > /home/learner/lab/crates/queues/src/lib.rs <<'RS'
/// The shorter of two queues, or `a` when they are the same length.
pub fn shorter<'q>(a: &'q mut Vec<String>, b: &'q mut Vec<String>) -> &'q mut Vec<String> {
    if b.len() < a.len() { b } else { a }
}

/// Puts `job` at the end of the shorter queue, and returns the lengths of both queues after it.
pub fn assign(a: &mut Vec<String>, b: &mut Vec<String>, job: &str) -> (usize, usize) {
    let queue = shorter(a, b);
    let lengths = (a.len(), b.len());
    queue.push(job.to_string());
    lengths
}

/// If one queue has at least two jobs more than the other, moves its last job to the end of the
/// other queue, and returns a copy of it.
pub fn rebalance(a: &mut Vec<String>, b: &mut Vec<String>) -> Option<String> {
    let to = shorter(a, b);
    let from = if a.len() > b.len() { a } else { b };
    if from.len() > to.len() + 1 {
        let job = from.pop()?;
        to.push(job.clone());
        Some(job)
    } else {
        None
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/headlines/src/lib.rs ]; then
  lib /home/learner/lab/crates/headlines
  cat > /home/learner/lab/crates/headlines/src/lib.rs <<'RS'
/// The first line of `text` that isn't blank, without the spaces around it, or "" if there is
/// none.
pub fn headline(text: &str) -> &str {
    for line in text.lines() {
        let line = line.trim();
        if !line.is_empty() {
            return line;
        }
    }
    ""
}

/// The words of `text` that start with `#`, without the `#`, in order.
pub fn tags(text: &str) -> Vec<&str> {
    let mut found = Vec::new();
    for word in text.split_whitespace() {
        if let Some(tag) = word.strip_prefix('#') {
            found.push(tag);
        }
    }
    found
}
RS
fi
