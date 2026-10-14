# the consumers-and-collect lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/race/src/lib.rs ]; then
  lib /home/learner/lab/crates/race
  cat > /home/learner/lab/crates/race/src/lib.rs <<'RS'
/// A runner and their time, in seconds.
pub struct Runner {
    pub name: String,
    pub time: f64,
}

/// The runner with the best time, the smallest, or the first of them if several tie. `None` for
/// no runners.
pub fn winner(runners: &[Runner]) -> Option<&Runner> {
    runners.iter().min_by_key(|r| r.time)
}

/// The average time, or `None` for no runners.
pub fn average_time(runners: &[Runner]) -> Option<f64> {
    Some(runners.iter().map(|r| r.time).sum() / runners.len() as f64)
}

/// The place of the runner named `name`, counting from 1 for the fastest: one more than the
/// number of runners with a better time. `None` if no runner has that name.
pub fn place(runners: &[Runner], name: &str) -> Option<usize> {
    todo!()
}

/// Whether every runner finished within `limit` seconds, `limit` included. With no runners,
/// `true`.
pub fn all_within(runners: &[Runner], limit: f64) -> bool {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/config/src/lib.rs ]; then
  lib /home/learner/lab/crates/config
  cat > /home/learner/lab/crates/config/src/lib.rs <<'RS'
use std::collections::HashMap;
use std::num::ParseIntError;

/// The settings in `text`, one `key=value` to a line: the key is what comes before the first `=`,
/// and the value what comes after it. Lines without an `=` are skipped, and a key set twice keeps
/// its last value.
pub fn settings(text: &str) -> HashMap<String, String> {
    todo!()
}

/// The ports in `text`, one to a line: all of them, in order, or the error from the first line
/// that isn't a port number.
pub fn ports(text: &str) -> Result<Vec<u16>, ParseIntError> {
    text.lines()
        .map(|line| line.parse::<u16>())
        .collect::<Vec<u16>>()
}

/// The first letter of each word, in order: `"portable network graphics"` gives `"png"`.
pub fn initials(text: &str) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/robot/src/lib.rs ]; then
  lib /home/learner/lab/crates/robot
  cat > /home/learner/lab/crates/robot/src/lib.rs <<'RS'
/// Where the robot is after one move from `at`: `N` adds 1 to y, `S` takes 1 from y, `E` adds 1 to
/// x and `W` takes 1 from x. Any other character leaves it where it is.
pub fn step(at: (i32, i32), m: char) -> (i32, i32) {
    let (x, y) = at;
    match m {
        'N' => (x, y + 1),
        'S' => (x, y - 1),
        'E' => (x + 1, y),
        'W' => (x - 1, y),
        _ => (x, y),
    }
}

/// Where the robot ends up after `moves`, starting at (0, 0).
pub fn walk(moves: &str) -> (i32, i32) {
    todo!()
}

/// The farthest the robot gets from (0, 0) along the way, counted in steps along the grid,
/// `|x| + |y|`. Starting at (0, 0), it's at least 0.
pub fn farthest(moves: &str) -> u32 {
    todo!()
}
RS
fi
