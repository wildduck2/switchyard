# the loops-vs-iterators lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/meter/src/lib.rs ]; then
  lib /home/learner/lab/crates/meter
  cat > /home/learner/lab/crates/meter/src/lib.rs <<'RS'
//! A meter's readings, and four questions about them, each answered twice: by a loop, and by an
//! iterator chain that returns the same. `#[inline(never)]` keeps every function in the
//! assembly, so the two can be compared.

/// The highest reading, or 0 if there are none.
#[inline(never)]
pub fn peak_loop(readings: &[u32]) -> u32 {
    let mut peak = 0;
    for &r in readings {
        if r > peak {
            peak = r;
        }
    }
    peak
}

#[inline(never)]
pub fn peak_chain(readings: &[u32]) -> u32 {
    todo!()
}

/// Each reading times its weight, `weights[i]` for `readings[i]`, added up. Weights past the
/// last reading are ignored. Panics if there are fewer weights than readings.
#[inline(never)]
#[allow(clippy::needless_range_loop)]
pub fn weighted_loop(readings: &[u32], weights: &[u32]) -> u32 {
    let mut total = 0;
    for i in 0..readings.len() {
        total += readings[i] * weights[i];
    }
    total
}

#[inline(never)]
pub fn weighted_chain(readings: &[u32], weights: &[u32]) -> u32 {
    todo!()
}

/// The readings of one sensor, added up. The meter's three sensors take turns, so sensor 0's
/// readings are at indexes 0, 3, 6 and on, sensor 1's at 1, 4, 7, and sensor 2's at 2, 5, 8.
#[inline(never)]
pub fn sensor_total_loop(readings: &[u32], sensor: usize) -> u32 {
    let mut total = 0;
    let mut i = sensor;
    while i < readings.len() {
        total += readings[i];
        i += 3;
    }
    total
}

#[inline(never)]
pub fn sensor_total_chain(readings: &[u32], sensor: usize) -> u32 {
    todo!()
}

/// The index of the first reading over `limit`, or `None` if there is none.
#[inline(never)]
pub fn first_over_loop(readings: &[u32], limit: u32) -> Option<usize> {
    let mut i = 0;
    while i < readings.len() {
        if readings[i] > limit {
            return Some(i);
        }
        i += 1;
    }
    None
}

#[inline(never)]
pub fn first_over_chain(readings: &[u32], limit: u32) -> Option<usize> {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/shifts/src/lib.rs ]; then
  lib /home/learner/lab/crates/shifts
  cat > /home/learner/lab/crates/shifts/src/lib.rs <<'RS'
//! Minutes worked in a day of two shifts, as the entries of each: `morning` and `evening`.

/// All the minutes of the day, added up.
#[inline(never)]
pub fn day_total(morning: &[u32], evening: &[u32]) -> u32 {
    let mut total = 0;
    for m in morning.iter().chain(evening) {
        total += m;
    }
    total
}

/// The longest entry of the day, or 0 if there are none.
#[inline(never)]
pub fn day_longest(morning: &[u32], evening: &[u32]) -> u32 {
    let mut longest = 0;
    for &m in morning.iter().chain(evening) {
        longest = longest.max(m);
    }
    longest
}

/// The number of entries of the day longer than `limit` minutes.
#[inline(never)]
pub fn day_over(morning: &[u32], evening: &[u32], limit: u32) -> usize {
    let mut n = 0;
    for &m in morning.iter().chain(evening) {
        if m > limit {
            n += 1;
        }
    }
    n
}
RS
fi
