# the trait-bounds-and-impl-trait lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/podium/src/lib.rs ]; then
  lib /home/learner/lab/crates/podium
  cat > /home/learner/lab/crates/podium/src/lib.rs <<'RS'
/// The three best scores, best first, as `1st: 98, 2nd: 87, 3rd: 75`, or fewer for fewer scores.
pub fn podium(scores: &[u32]) -> String {
    let mut sorted = scores.to_vec();
    sorted.sort();
    sorted.reverse();
    let mut places = Vec::new();
    for (place, score) in ["1st", "2nd", "3rd"].iter().zip(sorted) {
        places.push(format!("{place}: {score}"));
    }
    places.join(", ")
}
RS
fi
if [ ! -e /home/learner/lab/crates/interval/src/lib.rs ]; then
  lib /home/learner/lab/crates/interval
  cat > /home/learner/lab/crates/interval/src/lib.rs <<'RS'
use std::fmt;

/// The values from `low` to `high`, both included.
pub struct Interval {
    pub low: i32,
    pub high: i32,
}

impl Interval {
    /// The interval from `low` to `high`.
    pub fn new(low: i32, high: i32) -> Interval {
        Interval { low, high }
    }

    /// Whether `value` is in the interval.
    pub fn contains(&self, value: &i32) -> bool {
        &self.low <= value && value <= &self.high
    }
}

impl fmt::Display for Interval {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "[{}, {}]", self.low, self.high)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/countdown/src/lib.rs ]; then
  lib /home/learner/lab/crates/countdown
  cat > /home/learner/lab/crates/countdown/src/lib.rs <<'RS'
/// The numbers from `from` down to 1.
pub fn countdown(from: u32) -> Vec<u32> {
    let mut numbers = Vec::new();
    let mut n = from;
    while n > 0 {
        numbers.push(n);
        n -= 1;
    }
    numbers
}

/// Every other item, starting with the first, as copies.
pub fn every_other(items: &[String]) -> Vec<String> {
    let mut picked = Vec::new();
    for (i, item) in items.iter().enumerate() {
        if i % 2 == 0 {
            picked.push(item.clone());
        }
    }
    picked
}
RS
fi
