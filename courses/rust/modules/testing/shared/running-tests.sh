# the running-tests lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/primes/Cargo.toml ]; then
  lib /home/learner/lab/crates/primes
  cd /home/learner/lab/crates/primes
  cat > src/lib.rs <<'RS'
//! Prime numbers, found by trial division.

/// Whether `n` is prime: no number from 2 to its square root divides it.
pub fn is_prime(n: u64) -> bool {
    if n < 2 {
        return false;
    }
    let mut divisor = 2;
    while divisor * divisor <= n {
        if n.is_multiple_of(divisor) {
            return false;
        }
        divisor += 1;
    }
    true
}

/// How many primes there are below `limit`.
pub fn count_below(limit: u64) -> usize {
    (0..limit).filter(|&n| is_prime(n)).count()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn small_primes() {
        for n in [2, 3, 5, 7, 11, 97] {
            assert!(is_prime(n), "{n} is prime");
        }
    }

    #[test]
    fn not_primes() {
        for n in [0, 1, 4, 9, 91, 100] {
            assert!(!is_prime(n), "{n} isn't prime");
        }
    }

    #[test]
    fn primes_below_a_hundred() {
        assert_eq!(count_below(100), 25);
    }

    #[test]
    fn primes_below_ten_million() {
        assert_eq!(count_below(10_000_000), 664_579);
    }

    #[test]
    fn a_prime_above_a_quintillion() {
        assert!(is_prime(1_000_000_000_000_000_003));
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/duration/Cargo.toml ]; then
  lib /home/learner/lab/crates/duration
  cd /home/learner/lab/crates/duration
  cat > src/lib.rs <<'RS'
//! Durations written in hours, minutes and seconds: `1h30m`, `45s`.

use std::fmt::Write;

/// The units, largest first, with their sizes in seconds.
const UNITS: [(char, u64); 3] = [('h', 3600), ('m', 60), ('s', 1)];

/// The seconds in `text`: numbers each followed by a unit, `h`, `m` or `s`, in that order and each
/// at most once, as in `1h30m` or `90s`. `None` for anything else.
pub fn parse(text: &str) -> Option<u64> {
    if text.is_empty() {
        return None;
    }
    let mut total = 0;
    let mut rest = text;
    for (unit, size) in UNITS {
        if let Some(at) = rest.find(unit) {
            let number: u64 = rest[..at].parse().ok()?;
            total += number * size;
            rest = &rest[at + 1..];
        }
    }
    rest.is_empty().then_some(total)
}

/// `seconds` written the way `parse` reads it, largest unit first, without the units that are 0:
/// `1h30m`, and `0s` for 0.
pub fn format(seconds: u64) -> String {
    if seconds == 0 {
        return "0s".to_string();
    }
    let mut text = String::new();
    let mut left = seconds;
    for (unit, size) in UNITS {
        let count = left / size;
        if count > 0 {
            write!(text, "{count}{unit}").unwrap();
        }
        left %= size;
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hours_and_minutes() {
        assert_eq!(parse("1h30m"), Some(5400));
    }

    #[test]
    fn writes_hours_and_minutes() {
        assert_eq!(format(5400), "1h30m");
    }

    #[test]
    fn seconds_only() {
        assert_eq!(parse("45s"), Some(45));
    }

    #[test]
    fn writes_zero() {
        assert_eq!(format(0), "0s");
    }

    #[test]
    fn units_out_of_order() {
        assert_eq!(parse("30m1h"), None);
    }

    #[test]
    fn a_number_without_a_unit() {
        assert_eq!(parse("90"), None);
    }

    #[test]
    fn leaves_out_zero_units() {
        assert_eq!(format(3605), "1h5s");
    }

    #[test]
    fn nothing_at_all() {
        assert_eq!(parse(""), None);
    }
}
RS
fi
