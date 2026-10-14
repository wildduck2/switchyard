# the packages-and-crates lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
@include lib.sh
mk /home/learner/lab/crates/temps <<'RS'
fn to_fahrenheit(celsius: f64) -> f64 {
    celsius * 9.0 / 5.0 + 32.0
}

fn to_celsius(fahrenheit: f64) -> f64 {
    (fahrenheit - 32.0) * 5.0 / 9.0
}

fn main() {
    for c in [0.0, 37.0, 100.0] {
        println!("{c} C is {:.1} F", to_fahrenheit(c));
    }
    println!("451 F is {:.1} C", to_celsius(451.0));
}
RS
if [ ! -e /home/learner/lab/crates/scores/Cargo.toml ]; then
  mk /home/learner/lab/crates/scores <<'RS'
fn main() {
    let scores = [78, 93, 85, 86];
    println!("mean: {}", scores::mean(&scores));
}
RS
  cat > /home/learner/lab/crates/scores/src/lib.rs <<'RS'
/// The average of `scores`, or 0.0 when there are none.
pub fn mean(scores: &[u32]) -> f64 {
    if scores.is_empty() {
        return 0.0;
    }
    scores.iter().sum::<u32>() as f64 / scores.len() as f64
}

/// The highest of `scores`, or `None` when there are none.
pub fn best(scores: &[u32]) -> Option<u32> {
    scores.iter().copied().max()
}
RS
fi
if [ ! -e /home/learner/lab/crates/units/Cargo.toml ]; then
  lib /home/learner/lab/crates/units
  cat > /home/learner/lab/crates/units/src/lib.rs <<'RS'
pub const KM_PER_MILE: f64 = 1.609344;

pub fn miles_to_km(miles: f64) -> f64 {
    miles * KM_PER_MILE
}

pub fn km_to_miles(km: f64) -> f64 {
    km / KM_PER_MILE
}

#![deny(missing_docs)]
RS
fi
