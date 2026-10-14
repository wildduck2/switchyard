# the advanced-functions-and-closures lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/calc/src/lib.rs ]; then
  lib /home/learner/lab/crates/calc
  cat > /home/learner/lab/crates/calc/src/lib.rs <<'RS'
//! A calculator whose operations are a table of function pointers.

/// An operation: two numbers in, and the result, or `None` when there's no right answer.
pub type Op = fn(i64, i64) -> Option<i64>;

/// Every operation, by name. Each one gives `None` rather than overflow or divide by zero.
pub const OPS: &[(&str, Op)] = &[("add", i64::checked_add)];

/// The operation named `name`, if there's one.
pub fn find(name: &str) -> Option<Op> {
    todo!()
}

/// The operation named `name` applied to `a` and `b`, or `None` if there's no such operation or
/// no right answer.
pub fn apply(name: &str, a: i64, b: i64) -> Option<i64> {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/stats/src/lib.rs ]; then
  lib /home/learner/lab/crates/stats
  cat > /home/learner/lab/crates/stats/src/lib.rs <<'RS'
//! Statistics of a list of numbers, each one a function stored in a struct.

/// A statistic: its name, and the function that computes it, which gives `None` when there's
/// nothing to give.
pub struct Stat {
    pub name: &'static str,
    pub compute: fn(&[f64]) -> Option<f64>,
}

impl Stat {
    /// The statistic of `data`.
    pub fn of(&self, data: &[f64]) -> Option<f64> {
        todo!()
    }
}

/// The statistics, in order.
pub const STATS: &[Stat] = &[Stat {
    name: "count",
    compute: |data| Some(data.len() as f64),
}];

/// One line for each statistic in `stats`, `name: value`, with `-` for a value that's `None`.
pub fn report(stats: &[Stat], data: &[f64]) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/limits/src/lib.rs ]; then
  lib /home/learner/lab/crates/limits
  cat > /home/learner/lab/crates/limits/src/lib.rs <<'RS'
//! Closures returned from functions: a check of a word's length, and a counter.

/// The shortest and longest a word may be, in characters.
pub struct Limits {
    pub min: usize,
    pub max: usize,
}

impl Limits {
    /// A check that a word's length, in characters, is within the limits as they are now. The
    /// check doesn't borrow the `Limits`, which may change, or go, while it's in use.
    pub fn checker(&self) -> impl Fn(&str) -> bool {
        let (min, max) = (self.min, self.max);
        move |word| (min..=max).contains(&word.chars().count())
    }
}

/// A counter: each call returns the next number, `start` first, then `step` more each time.
pub fn counter(start: u32, step: u32) -> impl FnMut() -> u32 {
    move || start + step
}
RS
fi
