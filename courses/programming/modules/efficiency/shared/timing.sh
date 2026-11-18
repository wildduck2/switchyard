# the measuring-time lesson's packages, in /home/learner/lab/efficiency
@include mk.sh
@include lib.sh
mk /home/learner/lab/efficiency/stopwatch <<'RS'
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    let start = Instant::now();

    // two million readings, 0 to 1,999,999
    let readings: Vec<u64> = (0..2_000_000).collect();
    let sum = total(&readings);

    println!("total: {sum}");
    println!("took: {:?}", start.elapsed());
}
RS
if [ ! -e /home/learner/lab/efficiency/median_time/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/median_time
  cat > /home/learner/lab/efficiency/median_time/src/lib.rs <<'RS'
use std::time::Duration;

// The middle time of a set of runs: the one in the middle once they are sorted, or, for an
// even number of runs, halfway between the two in the middle. Duration::ZERO when there are none.
pub fn median(runs: &[Duration]) -> Duration {
    todo!("the median of {runs:?}")
}

// How far apart the fastest and the slowest runs are: the slowest minus the fastest, or
// Duration::ZERO when there are none.
pub fn spread(runs: &[Duration]) -> Duration {
    todo!("the spread of {runs:?}")
}
RS
fi
