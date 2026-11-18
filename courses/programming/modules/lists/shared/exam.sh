# the exam's packages in /home/learner/lab/lists/exam: two libraries and a program
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/lists/exam/best_day/src/lib.rs ]; then
  lib /home/learner/lab/lists/exam/best_day
  cat > /home/learner/lab/lists/exam/best_day/src/lib.rs <<'RS'
// The index of the day with the most steps; on a tie, the earliest of those days.
// The list is never empty.
pub fn best_day(steps: &[u32]) -> usize {
    0
}
RS
fi
mk /home/learner/lab/lists/exam/playlist <<'RS'
fn main() {
    let mut playlist = vec!["Intro", "Rain", "Coffee", "Night bus"];
    // the positions to show once the playlist is ready
    let wanted = [0, 3, 9];

    println!("{:?}", playlist);
    for i in wanted {
        println!("{}: {}", i, playlist[i]);
    }
}
RS
if [ ! -e /home/learner/lab/lists/exam/balances/src/lib.rs ]; then
  lib /home/learner/lab/lists/exam/balances
  cat > /home/learner/lab/lists/exam/balances/src/lib.rs <<'RS'
// A bank account's balance after each transaction, starting from `start`:
// a positive change is money paid in, a negative one money taken out.
pub fn balances(start: i32, changes: &[i32]) -> Vec<i32> {
    changes.to_vec()
}
RS
fi
