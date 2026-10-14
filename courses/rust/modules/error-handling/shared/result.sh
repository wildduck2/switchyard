# the result lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
@include mk.sh
if [ ! -e /home/learner/lab/crates/settings/src/lib.rs ]; then
  lib /home/learner/lab/crates/settings
  cat > /home/learner/lab/crates/settings/src/lib.rs <<'RS'
use std::fs;

/// The settings to use when there is no settings file.
pub const DEFAULTS: &str = "port = 8080\n";

/// The text of the settings file at `path`, or `DEFAULTS` when there is no file there.
///
/// # Panics
///
/// When there is a file at `path` that can't be read, with the message
/// `could not read {path}: {error}`.
pub fn load(path: &str) -> String {
    fs::read_to_string(path).unwrap()
}
RS
fi
if [ ! -e /home/learner/lab/crates/ratings/src/lib.rs ]; then
  lib /home/learner/lab/crates/ratings
  cat > /home/learner/lab/crates/ratings/src/lib.rs <<'RS'
/// A rating of 1 to 5 stars, read from text such as `"4"`. Spaces and newlines around the number
/// don't count.
///
/// The errors:
///
/// - text that isn't a number that fits a `u8`: `"{text:?} is not a number: {error}"`, with the
///   text as it was without the spaces around it
/// - a number outside 1 to 5: `"{number} is not between 1 and 5"`
pub fn parse_rating(text: &str) -> Result<u8, String> {
    Ok(text.parse().unwrap())
}
RS
fi
mk /home/learner/lab/crates/backup <<'RS'
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();
    let source = &args[1];
    let copy = format!("{source}.bak");
    fs::copy(source, &copy);
    println!("backed up {source} to {copy}");
}
RS
