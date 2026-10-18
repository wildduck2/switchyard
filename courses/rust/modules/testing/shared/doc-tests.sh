# the doc-tests lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/thermo/Cargo.toml ]; then
  lib /home/learner/lab/crates/thermo
  cd /home/learner/lab/crates/thermo
  cat > src/lib.rs <<'RS'
//! Temperatures in degrees Celsius and Fahrenheit.

/// Why a temperature can't be read.
#[derive(Debug, PartialEq)]
pub enum ParseError {
    /// The text doesn't end in `C` or `F`.
    NoUnit,
    /// The text before the unit isn't a number.
    BadNumber,
}

/// The temperature in degrees Fahrenheit for `celsius` degrees Celsius.
pub fn to_fahrenheit(celsius: f64) -> f64 {
    celsius * 9.0 / 5.0 + 32.0
}

/// The temperature in degrees Celsius for `fahrenheit` degrees Fahrenheit.
pub fn to_celsius(fahrenheit: f64) -> f64 {
    (fahrenheit - 32.0) * 5.0 / 9.0
}

/// A word for `celsius` degrees Celsius: `freezing` at 0 and below, `cold` below 10, `mild` below
/// 25, and `hot` from 25 up.
pub fn describe(celsius: f64) -> &'static str {
    if celsius <= 0.0 {
        "freezing"
    } else if celsius < 10.0 {
        "cold"
    } else if celsius < 25.0 {
        "mild"
    } else {
        "hot"
    }
}

/// Reads a temperature written as a number and a unit, `21.5C` or `70F`, and gives it in degrees
/// Celsius.
///
/// # Errors
///
/// `ParseError::NoUnit` if `text` doesn't end in `C` or `F`, and `ParseError::BadNumber` if the
/// text before the unit isn't a number.
pub fn parse(text: &str) -> Result<f64, ParseError> {
    let text = text.trim();
    if let Some(number) = text.strip_suffix('C') {
        number.parse().map_err(|_| ParseError::BadNumber)
    } else if let Some(number) = text.strip_suffix('F') {
        number
            .parse()
            .map(to_celsius)
            .map_err(|_| ParseError::BadNumber)
    } else {
        Err(ParseError::NoUnit)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/beacon/Cargo.toml ]; then
  lib /home/learner/lab/crates/beacon
  cd /home/learner/lab/crates/beacon
  cat > src/lib.rs <<'RS'
//! A beacon: a program that prints a beat at an interval, so that another program can tell it's
//! running.

use std::thread;
use std::time::Duration;

/// How often a beacon beats: a whole number of seconds from 1 to 3600.
///
/// The number is private, so an `Interval` is made with `Interval::new`, which checks it. This
/// doesn't compile:
///
/// ```
/// let every = beacon::Interval(30);
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Interval(u64);

impl Interval {
    /// An interval of `seconds`.
    ///
    /// # Panics
    ///
    /// If `seconds` is 0 or more than 3600:
    ///
    /// ```
    /// beacon::Interval::new(0);
    /// ```
    pub fn new(seconds: u64) -> Interval {
        assert!(
            (1..=3600).contains(&seconds),
            "an interval is 1 to 3600 seconds, got {seconds}"
        );
        Interval(seconds)
    }
}

/// What a beacon reads from its settings file, which looks like this:
///
/// ```
/// name = backup
/// every = 30
/// ```
#[derive(Debug)]
pub struct Settings {
    /// The name printed with each beat.
    pub name: String,
    /// How often to beat.
    pub every: Interval,
}

/// Prints `beat` and the name at each interval, and never returns: a beacon runs until its
/// program is stopped.
///
/// ```
/// use beacon::{Interval, Settings};
///
/// let settings = Settings {
///     name: "backup".to_string(),
///     every: Interval::new(30),
/// };
/// beacon::run(&settings);
/// ```
pub fn run(settings: &Settings) -> ! {
    loop {
        println!("beat {}", settings.name);
        thread::sleep(Duration::from_secs(settings.every.0));
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/shout/Cargo.toml ]; then
  lib /home/learner/lab/crates/shout
  cd /home/learner/lab/crates/shout
  cat > src/lib.rs <<'RS'
//! Loud and quiet text.

/// `text` in uppercase, with `!` at the end.
pub fn shout(text: &str) -> String {
    format!("{}!", text.to_uppercase())
}

/// `text` in lowercase, with `...` at the end.
pub fn whisper(text: &str) -> String {
    format!("{}...", text.to_lowercase())
}
RS
  cat > README.md <<'RS'
# shout

Makes text loud, or quiet.

Add it to a package:

```
cargo add shout
```

Shout:

```rust
let loud = shout::shout("hello");
assert_eq!(loud, "HELLO");
```

Whisper:

```rust
assert_eq!(shout::quiet("Good Night"), "good night...");
```
RS
fi
