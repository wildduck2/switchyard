# the other-collections lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
if [ ! -e /home/learner/lab/crates/wordindex/src/lib.rs ]; then
  lib /home/learner/lab/crates/wordindex
  cat > /home/learner/lab/crates/wordindex/src/lib.rs <<'RS'
use std::collections::{BTreeMap, BTreeSet};

/// Each word in `text`, in lower case, with the numbers of the lines it is on, counting from 1:
/// "a b\nB c" gives {"a": {1}, "b": {1, 2}, "c": {2}}.
pub fn index(text: &str) -> BTreeMap<String, BTreeSet<usize>> {
    todo!("index {text:?}")
}
RS
fi
if [ ! -e /home/learner/lab/crates/repeats/src/lib.rs ]; then
  lib /home/learner/lab/crates/repeats
  cat > /home/learner/lab/crates/repeats/src/lib.rs <<'RS'
/// The first word in `text` that already appeared earlier in it, in any case, as it is written
/// the second time: "To be or not to be" gives Some("to").
pub fn first_repeat(text: &str) -> Option<&str> {
    todo!("find the first repeat in {text:?}")
}
RS
fi
if [ ! -e /home/learner/lab/crates/rounds/src/lib.rs ]; then
  lib /home/learner/lab/crates/rounds
  cat > /home/learner/lab/crates/rounds/src/lib.rs <<'RS'
/// The names of `jobs`, each a name and the units of work it needs, in the order they finish
/// when they take turns: each turn, the job at the front does up to `slice` units, and goes to
/// the back of the line if it has work left. `slice` is at least 1.
pub fn finish_order(jobs: &[(&str, u32)], slice: u32) -> Vec<String> {
    todo!("run {jobs:?} in slices of {slice}")
}
RS
fi
