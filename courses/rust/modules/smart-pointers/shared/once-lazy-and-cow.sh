# the once-lazy-and-cow lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/report/src/lib.rs ]; then
  lib /home/learner/lab/crates/report
  cat > /home/learner/lab/crates/report/src/lib.rs <<'RS'
//! How often each word appears in a text.

use std::cell::{Cell, OnceCell};
use std::collections::HashMap;

/// A text, and the count of each word in it.
pub struct Report {
    text: String,
    counts: OnceCell<HashMap<String, usize>>,
    builds: Cell<u32>,
}

impl Report {
    /// A report on `text`. Nothing is counted yet.
    pub fn new(text: &str) -> Report {
        Report {
            text: text.to_string(),
            counts: OnceCell::new(),
            builds: Cell::new(0),
        }
    }

    /// How many times the counts have been made.
    pub fn builds(&self) -> u32 {
        self.builds.get()
    }

    /// Counts each word of the text, in lower case.
    fn count_words(&self) -> HashMap<String, usize> {
        self.builds.set(self.builds.get() + 1);
        let mut counts = HashMap::new();
        for word in self.text.split_whitespace() {
            *counts.entry(word.to_lowercase()).or_insert(0) += 1;
        }
        counts
    }

    /// How many times `word` appears, in any case.
    pub fn count(&self, word: &str) -> usize {
        self.count_words()
            .get(&word.to_lowercase())
            .copied()
            .unwrap_or(0)
    }

    /// How many different words the text has.
    pub fn distinct(&self) -> usize {
        self.count_words().len()
    }

    /// The word that appears most, and its count, or `None` for a text with no words. On a tie,
    /// the word that comes first in alphabetical order.
    pub fn top(&self) -> Option<(&str, usize)> {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/units/src/lib.rs ]; then
  lib /home/learner/lab/crates/units
  cat > /home/learner/lab/crates/units/src/lib.rs <<'RS'
//! Lengths converted from one unit to another.

use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};

/// Each unit, and how many metres one of it is.
const LENGTHS: [(&str, f64); 8] = [
    ("mm", 0.001),
    ("cm", 0.01),
    ("m", 1.0),
    ("km", 1000.0),
    ("in", 0.0254),
    ("ft", 0.3048),
    ("yd", 0.9144),
    ("mi", 1609.344),
];

/// How many times the table has been built, a counter every thread can add to.
static BUILDS: AtomicUsize = AtomicUsize::new(0);

/// How many times the table has been built, by all threads together.
pub fn builds() -> usize {
    BUILDS.load(Ordering::SeqCst)
}

/// The table from each unit's name to its length in metres.
fn build() -> HashMap<&'static str, f64> {
    BUILDS.fetch_add(1, Ordering::SeqCst);
    LENGTHS.into_iter().collect()
}

/// `value` in the unit `from`, converted to the unit `to`, or `None` when either unit is unknown.
pub fn convert(value: f64, from: &str, to: &str) -> Option<f64> {
    let table = build();
    Some(value * table.get(from)? / table.get(to)?)
}

/// The names of the units, in alphabetical order.
pub fn units() -> Vec<&'static str> {
    let mut names: Vec<&'static str> = build().into_keys().collect();
    names.sort();
    names
}
RS
fi
if [ ! -e /home/learner/lab/crates/escape/src/lib.rs ]; then
  lib /home/learner/lab/crates/escape
  cat > /home/learner/lab/crates/escape/src/lib.rs <<'RS'
//! Text made safe to put in an HTML page.

/// `text` with `&`, `<` and `>` replaced by `&amp;`, `&lt;` and `&gt;`.
pub fn escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

/// `text` without the spaces at either end, and with each run of spaces inside it made one space.
pub fn squeeze(text: &str) -> String {
    let mut out = String::new();
    for word in text.split(' ').filter(|w| !w.is_empty()) {
        if !out.is_empty() {
            out.push(' ');
        }
        out.push_str(word);
    }
    out
}

/// `text` squeezed, then escaped.
pub fn clean(text: &str) -> String {
    escape(&squeeze(text))
}
RS
fi
