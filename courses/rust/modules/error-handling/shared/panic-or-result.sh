# the panic-or-result lesson's packages, one each in /home/learner/lab/crates, with the crates
# they use in Cargo.toml and Cargo.lock
@include lib.sh
if [ ! -e /home/learner/lab/crates/clock/src/lib.rs ]; then
  lib /home/learner/lab/crates/clock
  cat > /home/learner/lab/crates/clock/src/lib.rs <<'RS'
use std::fmt;

/// A time of day, to the minute, on a 24-hour clock.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Time {
    hour: u8,
    minute: u8,
}

impl Time {
    /// The time `hour:minute`.
    pub fn new(hour: u8, minute: u8) -> Time {
        Time { hour, minute }
    }
}

impl fmt::Display for Time {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:02}:{:02}", self.hour, self.minute)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/percent/src/lib.rs ]; then
  lib /home/learner/lab/crates/percent
  echo 'thiserror = "2.0.21"' >> /home/learner/lab/crates/percent/Cargo.toml
  cat > /home/learner/lab/crates/percent/src/lib.rs <<'RS'
use thiserror::Error;

/// A percentage over 100.
#[derive(Debug, PartialEq, Eq, Error)]
#[error("{0}% is over 100%")]
pub struct PercentError(pub u8);

/// `price` with `percent` off, rounded down.
pub fn discounted(price: u64, percent: u8) -> u64 {
    assert!(percent <= 100, "{percent}% is over 100%");
    price - price * u64::from(percent) / 100
}

/// `percent` of `total`, rounded down.
pub fn share(total: u64, percent: u8) -> u64 {
    assert!(percent <= 100, "{percent}% is over 100%");
    total * u64::from(percent) / 100
}
RS
  (cd /home/learner/lab/crates/percent && cargo generate-lockfile --offline -q)
fi
if [ ! -e /home/learner/lab/crates/rates/src/lib.rs ]; then
  lib /home/learner/lab/crates/rates
  echo 'thiserror = "2.0.21"' >> /home/learner/lab/crates/rates/Cargo.toml
  cat > /home/learner/lab/crates/rates/src/lib.rs <<'RS'
use std::collections::HashMap;
use std::num::ParseFloatError;
use thiserror::Error;

/// The exchange rates the program starts with, one `CODE=rate` to a line.
pub const DEFAULTS: &str = "EUR=1.0\nUSD=1.08\nGBP=0.86";

/// Why a line isn't a rate.
#[derive(Debug, Error)]
pub enum RateError {
    /// The line has no `=` between the code and the rate.
    #[error("{0:?} has no `=`")]
    NoEquals(String),
    /// The rate isn't a number.
    #[error("the rate is not a number")]
    BadRate(#[from] ParseFloatError),
}

/// The rates in `DEFAULTS`, by currency code.
pub fn default_rates() -> HashMap<String, f64> {
    DEFAULTS.lines().map(parse_rate).collect()
}

/// The currency code and the rate in a line such as `USD=1.08`, which a user typed.
pub fn parse_rate(text: &str) -> (String, f64) {
    let (code, rate) = text.split_once('=').unwrap();
    (code.trim().to_string(), rate.trim().parse().unwrap())
}
RS
  (cd /home/learner/lab/crates/rates && cargo generate-lockfile --offline -q)
fi
