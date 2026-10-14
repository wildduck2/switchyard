# the hash-maps lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
if [ ! -e /home/learner/lab/crates/votes/src/lib.rs ]; then
  lib /home/learner/lab/crates/votes
  cat > /home/learner/lab/crates/votes/src/lib.rs <<'RS'
use std::collections::HashMap;

/// The votes for each name in `ballots`. A name counts the same in any case and with spaces
/// around it, so " Ana" and "ANA" are two votes for "ana", and a blank ballot doesn't count.
pub fn tally(ballots: &[&str]) -> HashMap<String, u32> {
    todo!("tally {ballots:?}")
}
RS
fi
if [ ! -e /home/learner/lab/crates/staff/src/lib.rs ]; then
  lib /home/learner/lab/crates/staff
  cat > /home/learner/lab/crates/staff/src/lib.rs <<'RS'
/// Each team in `people`, a list of (name, team) pairs, with its members in the order they
/// appear, the teams sorted by name: [("ana", "web"), ("bo", "ops"), ("cy", "web")] gives
/// [("ops", ["bo"]), ("web", ["ana", "cy"])].
pub fn teams(people: &[(&str, &str)]) -> Vec<(String, Vec<String>)> {
    todo!("group {people:?}")
}
RS
fi
if [ ! -e /home/learner/lab/crates/stock/src/lib.rs ]; then
  lib /home/learner/lab/crates/stock
  cat > /home/learner/lab/crates/stock/src/lib.rs <<'RS'
use std::collections::HashMap;

/// Adds each delivery in `deliveries`, a fruit and how many came, to that fruit's count in
/// `stock`. A fruit that isn't in stock yet starts from 0.
pub fn restock(stock: &mut HashMap<String, u32>, deliveries: &[(&str, u32)]) {
    for (fruit, count) in deliveries {
        stock.insert(fruit.to_string(), *count);
    }
}
RS
fi
