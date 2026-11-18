# the slices lesson's packages in /home/learner/lab/lists: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/lists/rainfall <<'RS'
// adds up the millimetres of rain in some months
fn total(months: &Vec<u32>) -> u32 {
    let mut sum = 0;
    for m in months {
        sum += m;
    }
    sum
}

fn main() {
    // millimetres of rain each month, January to December
    let rain = [78, 52, 60, 45, 50, 41, 38, 49, 55, 80, 90, 85];

    println!("whole year: {} mm", total(&rain));
    println!("first quarter: {} mm", total(&rain[0..3]));
    println!("summer: {} mm", total(&rain[5..8]));
    println!("last quarter: {} mm", total(&rain[9..]));
}
RS
if [ ! -e /home/learner/lab/lists/leaderboard/src/lib.rs ]; then
  lib /home/learner/lab/lists/leaderboard
  cat > /home/learner/lab/lists/leaderboard/src/lib.rs <<'RS'
// The best `n` scores of a leaderboard whose scores are sorted from best to worst.
// A board with fewer than `n` scores gives all of them.
pub fn top(scores: &[u32], n: usize) -> &[u32] {
    &scores[..n]
}
RS
fi
