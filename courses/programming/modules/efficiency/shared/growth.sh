# the common-growth-rates lesson's packages, in /home/learner/lab/efficiency
@include lib.sh
if [ ! -e /home/learner/lab/efficiency/log_steps/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/log_steps
  cat > /home/learner/lab/efficiency/log_steps/src/lib.rs <<'RS'
// How many times `n` can be cut in half, keeping only the whole part, before it reaches 1.
// 0 and 1 cannot be halved at all.
pub fn halvings(n: u64) -> u32 {
    todo!("count the halvings from {n} down to 1")
}

// How many digits `n` has when written in decimal. 0 has one digit.
pub fn digits(n: u64) -> u32 {
    todo!("count the digits of {n}")
}
RS
fi
if [ ! -e /home/learner/lab/efficiency/above_average/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/above_average
  cat > /home/learner/lab/efficiency/above_average/src/lib.rs <<'RS'
// The average of the readings, or 0.0 when there are none.
fn average(readings: &[i32]) -> f64 {
    if readings.is_empty() {
        return 0.0;
    }
    let mut sum = 0.0;
    for r in readings {
        sum += *r as f64;
    }
    sum / readings.len() as f64
}

// How many readings are above the average of all the readings.
pub fn count_above_average(readings: &[i32]) -> usize {
    let mut count = 0;
    for r in readings {
        if *r as f64 > average(readings) {
            count += 1;
        }
    }
    count
}
RS
fi
