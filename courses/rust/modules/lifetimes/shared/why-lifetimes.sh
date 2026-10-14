# the why-lifetimes lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/pick/src/lib.rs ]; then
  lib /home/learner/lab/crates/pick
  cat > /home/learner/lab/crates/pick/src/lib.rs <<'RS'
/// The longer of two words, or `a` when they are the same length.
pub fn longer(a: &str, b: &str) -> &str {
    if b.len() > a.len() { b } else { a }
}

/// `a`, unless it's empty: then `b`.
pub fn first_filled(a: &str, b: &str) -> &str {
    if a.is_empty() { b } else { a }
}
RS
fi
if [ ! -e /home/learner/lab/crates/nicknames/src/lib.rs ]; then
  lib /home/learner/lab/crates/nicknames
  cat > /home/learner/lab/crates/nicknames/src/lib.rs <<'RS'
/// The name to show for a user: their nickname, trimmed, unless it's blank: then their full name.
pub fn display_name<'a>(nick: &'a str, full: &str) -> &'a str {
    let nick = nick.trim();
    if nick.is_empty() { full } else { nick }
}

/// The first line of a message that isn't blank, trimmed, or the subject when there is none.
pub fn preview<'a>(subject: &str, body: &'a str) -> &'a str {
    for line in body.lines() {
        if !line.trim().is_empty() {
            return line.trim();
        }
    }
    subject
}
RS
fi
if [ ! -e /home/learner/lab/crates/settings/src/lib.rs ]; then
  lib /home/learner/lab/crates/settings
  cat > /home/learner/lab/crates/settings/src/lib.rs <<'RS'
/// The value in a `key = value` line, trimmed, if the line sets `key`; `None` for a line that
/// sets another key, or has no `=`.
pub fn value_of(line: &str, key: &str) -> Option<&str> {
    let (k, v) = line.split_once('=')?;
    if k.trim() == key {
        Some(v.trim())
    } else {
        None
    }
}

/// The value of the first line of `text` that sets `key`.
pub fn lookup(text: &str, key: &str) -> Option<&str> {
    for line in text.lines() {
        if let Some(value) = value_of(line, key) {
            return Some(value);
        }
    }
    None
}
RS
fi
