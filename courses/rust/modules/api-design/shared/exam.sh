# exam_copy NAME: copies ~/lab/NAME, without its target, to /var/tmp/exam-probe/NAME and goes there,
# with T the target directory checks build into. Prints why and returns 1 when there's no
# ~/lab/NAME/Cargo.toml
exam_copy() {
  [ -f /home/learner/lab/$1/Cargo.toml ] || { echo "there is no ~/lab/$1/Cargo.toml"; return 1; }
  T=/var/tmp/exam-target
  cd /var/tmp && rm -rf /var/tmp/exam-probe && mkdir -p /var/tmp/exam-probe
  rsync -a --exclude target --exclude .git /home/learner/lab/$1/ /var/tmp/exam-probe/$1/
  cd /var/tmp/exam-probe/$1
}
# exam_client_log NAME < program: makes a client crate for the program on stdin, depending on a
# copy of ~/lab/NAME, builds it, and prints what the build printed
exam_client_log() {
  exam_copy "$1" || return 1
  mkdir -p /var/tmp/exam-probe/client/src && cat > /var/tmp/exam-probe/client/src/main.rs
  printf '[package]\nname = "client"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n%s = { path = "../%s" }\n' "$1" "$1" > /var/tmp/exam-probe/client/Cargo.toml
  cd /var/tmp/exam-probe/client
  cargo build --offline --target-dir $T 2>&1
}
# exam_client NAME < program: builds the program on stdin against a copy of ~/lab/NAME, and runs
# it. When it doesn't build, prints the first error instead
exam_client() {
  exam_client_log "$1" > /var/tmp/exam-build.log || { grep -m 1 -E '^(error|there is no)' /var/tmp/exam-build.log; return 1; }
  $T/debug/client
}
# money DIR: makes the money crate, whose types have none of the traits they should
money() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  printf '[package]\nname = "exam_money"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/Cargo.toml"
  cat > "$1/src/lib.rs" <<'RS'
//! Amounts of money, in cents, and ledgers of them.

pub mod ledger;

/// An amount of money, in cents: 1234 is 12.34.
pub struct Money {
    cents: i64,
}

impl Money {
    /// The amount `cents` cents.
    pub fn from_cents(cents: i64) -> Money {
        Money { cents }
    }

    /// The amount in cents.
    pub fn get_cents(&self) -> i64 {
        self.cents
    }

    /// Parses an amount written like `12.34` or `-0.05`: an optional `-`, digits, `.`, and two
    /// digits.
    pub fn parse(s: &str) -> Option<Money> {
        let (negative, rest) = match s.strip_prefix('-') {
            Some(rest) => (true, rest),
            None => (false, s),
        };
        let (whole, cents) = rest.split_once('.')?;
        let digits = |d: &str| !d.is_empty() && d.bytes().all(|b| b.is_ascii_digit());
        if !digits(whole) || !digits(cents) || cents.len() != 2 {
            return None;
        }
        let n = whole.parse::<i64>().ok()?.checked_mul(100)?;
        let n = n.checked_add(cents.parse::<i64>().ok()?)?;
        Some(Money {
            cents: if negative { -n } else { n },
        })
    }

    /// The amount written like `12.34` or `-0.05`.
    pub fn as_string(&self) -> String {
        let sign = if self.cents < 0 { "-" } else { "" };
        let n = self.cents.unsigned_abs();
        format!("{sign}{}.{:02}", n / 100, n % 100)
    }

    /// This amount plus `other`.
    pub fn add(&self, other: &Money) -> Money {
        Money {
            cents: self.cents + other.cents,
        }
    }
}
RS
  cat > "$1/src/ledger.rs" <<'RS'
//! Ledgers: lists of amounts.

use crate::Money;

/// A list of amounts, in the order they were added.
pub struct Ledger {
    entries: Vec<Money>,
}

impl Ledger {
    /// An empty ledger.
    pub fn new() -> Ledger {
        Ledger {
            entries: Vec::new(),
        }
    }

    /// Adds an amount at the end.
    pub fn push(&mut self, m: Money) {
        self.entries.push(m);
    }

    /// The amounts.
    pub fn entries(&self) -> &Vec<Money> {
        &self.entries
    }

    /// The sum of the amounts.
    pub fn total(&self) -> Money {
        let mut total = Money::from_cents(0);
        for m in &self.entries {
            total = total.add(m);
        }
        total
    }
}
RS
}
# alarm DIR: makes the alarm crate, whose constructor takes four numbers and flags it doesn't check
alarm() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  printf '[package]\nname = "exam_alarm"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/Cargo.toml"
  cat > "$1/src/lib.rs" <<'RS'
//! Alarms: a time of day, and how the alarm rings.

/// An alarm.
pub struct Alarm {
    hour: u8,
    minute: u8,
    daily: bool,
    loud: bool,
}

impl Alarm {
    /// An alarm at `hour`:`minute`, every day if `daily`, and loud if `loud`.
    pub fn new(hour: u8, minute: u8, daily: bool, loud: bool) -> Alarm {
        Alarm {
            hour,
            minute,
            daily,
            loud,
        }
    }

    /// The alarm, like `07:30 daily, loud`.
    pub fn describe(&self) -> String {
        let repeat = if self.daily { "daily" } else { "once" };
        let volume = if self.loud { "loud" } else { "quiet" };
        format!("{:02}:{:02} {repeat}, {volume}", self.hour, self.minute)
    }

    /// Moves the alarm `minutes` later, past midnight if need be.
    pub fn snooze(&mut self, minutes: u32) {
        let total = (u32::from(self.hour) * 60 + u32::from(self.minute) + minutes) % (24 * 60);
        self.hour = (total / 60) as u8;
        self.minute = (total % 60) as u8;
    }
}
RS
}
# gauge DIR: makes the gauge crate's 1.2.0 release in DIR-1.2.0, and in DIR the changes for 1.3.0,
# four of which break 1.2.0's users
gauge() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" "$1-1.2.0/src"
  printf '[package]\nname = "exam_gauge"\nversion = "1.2.0"\nedition = "2024"\n\n[dependencies]\n' > "$1-1.2.0/Cargo.toml"
  cat > "$1-1.2.0/src/lib.rs" <<'RS'
//! Gauge: temperature sensors, their readings, and what the readings average.

/// Something that measures a temperature, in degrees Celsius.
pub trait Sensor {
    /// The sensor's number.
    fn id(&self) -> u32;

    /// Measures the temperature.
    fn sample(&mut self) -> f64;
}

/// A temperature from a sensor.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reading {
    /// The sensor's number.
    pub sensor: u32,
    /// The temperature, in degrees Celsius.
    pub celsius: f64,
}

impl Reading {
    /// Takes a reading from `sensor`.
    pub fn take(sensor: &mut impl Sensor) -> Reading {
        Reading {
            sensor: sensor.id(),
            celsius: sensor.sample(),
        }
    }

    /// The temperature in degrees Fahrenheit.
    pub fn fahrenheit(&self) -> f64 {
        self.celsius * 9.0 / 5.0 + 32.0
    }
}

/// Reads one reading per line, written as `SENSOR CELSIUS`, like `3 21.5`, and skips the lines
/// that aren't readings.
pub fn parse(text: &str) -> Vec<Reading> {
    text.lines().filter_map(reading).collect()
}

fn reading(line: &str) -> Option<Reading> {
    let (sensor, celsius) = line.trim().split_once(' ')?;
    Some(Reading {
        sensor: sensor.parse().ok()?,
        celsius: celsius.trim().parse().ok()?,
    })
}

/// The mean temperature of `readings`, in degrees Celsius: NaN if there are none.
pub fn average(readings: &[Reading]) -> f64 {
    readings.iter().map(|r| r.celsius).sum::<f64>() / readings.len() as f64
}
RS
  printf '[package]\nname = "exam_gauge"\nversion = "1.3.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/Cargo.toml"
  cat > "$1/src/lib.rs" <<'RS'
//! Gauge: temperature sensors, their readings, and what the readings average.

use std::fmt;

/// Something that measures a temperature, in degrees Celsius.
pub trait Sensor {
    /// The sensor's number.
    fn id(&self) -> u32;

    /// The sensor's name, for people to read.
    fn name(&self) -> String;

    /// Measures the temperature.
    fn sample(&mut self) -> f64;
}

/// A temperature from a sensor.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reading {
    /// The sensor's number.
    pub sensor: u32,
    /// The temperature, in degrees Celsius.
    pub celsius: f64,
}

impl Reading {
    /// Takes a reading from `sensor`.
    pub fn take(sensor: &mut impl Sensor) -> Reading {
        Reading {
            sensor: sensor.id(),
            celsius: sensor.sample(),
        }
    }

    /// The temperature in degrees Fahrenheit.
    pub fn to_fahrenheit(&self) -> f64 {
        self.celsius * 9.0 / 5.0 + 32.0
    }
}

/// A line that isn't a reading, from [`parse`] when it's strict.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ParseError {
    /// The line's number, counting from 1.
    pub line: usize,
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "line {}: not a reading", self.line)
    }
}

impl std::error::Error for ParseError {}

/// Reads one reading per line, written as `SENSOR CELSIUS`, like `3 21.5`. A line that isn't a
/// reading is skipped, or, if `strict`, an error.
///
/// # Errors
///
/// If `strict`, a [`ParseError`] for the first line that isn't a reading.
pub fn parse(text: &str, strict: bool) -> Result<Vec<Reading>, ParseError> {
    let mut readings = Vec::new();
    for (i, line) in text.lines().enumerate() {
        match reading(line) {
            Some(r) => readings.push(r),
            None if strict => return Err(ParseError { line: i + 1 }),
            None => {}
        }
    }
    Ok(readings)
}

fn reading(line: &str) -> Option<Reading> {
    let (sensor, celsius) = line.trim().split_once(' ')?;
    Some(Reading {
        sensor: sensor.parse().ok()?,
        celsius: celsius.trim().parse().ok()?,
    })
}

/// The mean temperature of `readings`, in degrees Celsius, or `None` if there are none.
pub fn average(readings: &[Reading]) -> Option<f64> {
    if readings.is_empty() {
        return None;
    }
    Some(readings.iter().map(|r| r.celsius).sum::<f64>() / readings.len() as f64)
}
RS
}
