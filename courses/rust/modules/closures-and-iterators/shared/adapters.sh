# the adapters lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/chains/src/lib.rs ]; then
  lib /home/learner/lab/crates/chains
  cat > /home/learner/lab/crates/chains/src/lib.rs <<'RS'
/// The numbers in `v` that are greater than zero, in order.
pub fn positives(v: &[i32]) -> Vec<i32> {
    v.iter().filter(|x| x > 0).collect()
}

/// Every word of every line, in order, in lowercase.
pub fn words(lines: &[&str]) -> Vec<String> {
    lines
        .iter()
        .map(|line| line.split_whitespace())
        .map(|word| word.to_lowercase())
        .collect()
}

/// The numbers from `from` down to 1.
pub fn countdown(from: u32) -> Vec<u32> {
    (1..).take(from as usize).rev().collect()
}
RS
fi
if [ ! -e /home/learner/lab/crates/sensorlog/src/lib.rs ]; then
  lib /home/learner/lab/crates/sensorlog
  cat > /home/learner/lab/crates/sensorlog/src/lib.rs <<'RS'
//! A sensor's log: a title on the first line, then one reading per line, up to the first empty
//! line. Lines after that aren't part of the log.

/// The readings in the log, in order: each line after the title, up to the first empty line, that
/// is a whole number. Other lines are skipped.
pub fn readings(log: &str) -> Vec<u32> {
    todo!()
}

/// The line numbers, counting from 1 at the title, of the lines between the title and the first
/// empty line that aren't whole numbers.
pub fn bad_lines(log: &str) -> Vec<usize> {
    todo!()
}

/// The change from each reading to the next: `[12, 15, 9]` gives `[3, -6]`.
pub fn changes(readings: &[u32]) -> Vec<i64> {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/wallet/src/lib.rs ]; then
  lib /home/learner/lab/crates/wallet
  cat > /home/learner/lab/crates/wallet/src/lib.rs <<'RS'
/// The balance after each move, in order, starting from `start`. A move that would take the
/// balance below zero is refused, and stops the list: it and the moves after it aren't applied.
pub fn balances(start: i64, moves: &[i64]) -> Vec<i64> {
    todo!()
}

/// The whole numbers written in `text`, in order: `"room 12, floor 3a"` gives `[12, 3]`.
pub fn numbers(text: &str) -> Vec<u32> {
    todo!()
}
RS
fi
