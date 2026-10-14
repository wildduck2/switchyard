# the vec-in-depth lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
@include lib.sh
mk /home/learner/lab/crates/buffer <<'RS'
fn main() {
    let mut ids = Vec::new();
    let mut growths = 0;
    let mut cap = ids.capacity();
    for id in 0..1000 {
        ids.push(id);
        if ids.capacity() != cap {
            growths += 1;
            cap = ids.capacity();
        }
    }
    println!("{} ids, {growths} growths", ids.len());
}
RS
if [ ! -e /home/learner/lab/crates/leaderboard/src/lib.rs ]; then
  lib /home/learner/lab/crates/leaderboard
  cat > /home/learner/lab/crates/leaderboard/src/lib.rs <<'RS'
/// Puts `score` into `board`, which is sorted from lowest to highest, so that it stays sorted.
pub fn insert_sorted(board: &mut Vec<u32>, score: u32) {
    todo!("put {score} into {board:?} in order")
}
RS
fi
if [ ! -e /home/learner/lab/crates/readings/src/lib.rs ]; then
  lib /home/learner/lab/crates/readings
  cat > /home/learner/lab/crates/readings/src/lib.rs <<'RS'
/// Removes the error readings, the negative ones, and then every reading equal to the one before it.
pub fn clean(readings: &mut Vec<i32>) {
    todo!("clean up {readings:?}")
}

/// How many readings are higher than the reading before them.
pub fn rises(readings: &[i32]) -> usize {
    todo!("count the rises in {readings:?}")
}
RS
fi
