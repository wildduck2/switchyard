# the advanced-types lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/units/src/lib.rs ]; then
  lib /home/learner/lab/crates/units
  cat > /home/learner/lab/crates/units/src/lib.rs <<'RS'
//! Lengths in meters and in feet.

/// A length in meters.
pub type Meters = f64;

/// A length in feet.
pub type Feet = f64;

/// The total of the lengths.
pub fn total(lengths: &[Meters]) -> Meters {
    lengths.iter().sum()
}
RS
fi
if [ ! -e /home/learner/lab/crates/settings/src/lib.rs ]; then
  lib /home/learner/lab/crates/settings
  cat > /home/learner/lab/crates/settings/src/lib.rs <<'RS'
//! Settings read from `key = value` lines.

/// The settings in `text`, in order: one per line, written `key = value`, with a whole number
/// for the value. Blank lines, lines that start with `#`, and lines that aren't a key, `=` and
/// a number are skipped.
pub fn parse(text: &str) -> Vec<(String, u32)> {
    todo!()
}

/// Stops the program with a panic whose message is `missing setting: ` and the key.
pub fn missing(key: &str) -> ! {
    todo!()
}

/// The value of the first setting named `key`. If there's none, calls `missing`.
pub fn require(settings: &[(String, u32)], key: &str) -> u32 {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/labeled/src/lib.rs ]; then
  lib /home/learner/lab/crates/labeled
  cat > /home/learner/lab/crates/labeled/src/lib.rs <<'RS'
//! Values with labels.

use std::fmt;
use std::mem::size_of_val;

/// A value with a label.
pub struct Labeled<T> {
    pub label: String,
    pub value: T,
}

impl<T: fmt::Display> fmt::Display for Labeled<T> {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}: {}", self.label, self.value)
    }
}

/// The value's text, then its size in bytes, as `42 (2 bytes)`.
pub fn describe<T: fmt::Display>(value: &T) -> String {
    format!("{value} ({} bytes)", size_of_val(value))
}
RS
fi
