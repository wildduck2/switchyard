# the common-std-traits lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/settings/src/lib.rs ]; then
  lib /home/learner/lab/crates/settings
  cat > /home/learner/lab/crates/settings/src/lib.rs <<'RS'
/// How much a server logs, from least to most.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Level {
    Error,
    Warn,
    Info,
    Debug,
}

/// What a server reads from its config file. Every field has a default, for a file that
/// leaves it out.
#[derive(Debug, Clone, PartialEq)]
pub struct Settings {
    pub host: String,
    pub port: u16,
    pub workers: u32,
    pub verbose: bool,
    pub level: Level,
}

/// The most recent items, oldest first, up to a limit.
#[derive(Debug)]
pub struct Recent<T> {
    pub items: Vec<T>,
    pub limit: usize,
}

impl<T> Recent<T> {
    /// Adds an item, and drops the oldest one when there are more than `limit`.
    pub fn push(&mut self, item: T) {
        self.items.push(item);
        if self.items.len() > self.limit {
            self.items.remove(0);
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/semver/src/lib.rs ]; then
  lib /home/learner/lab/crates/semver
  cat > /home/learner/lab/crates/semver/src/lib.rs <<'RS'
/// A version number as semantic versioning writes it: `1.4.2`, or `2.0.0-beta` for a
/// pre-release of 2.0.0.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Version {
    pub major: u32,
    pub minor: u32,
    pub patch: u32,
    pub pre: Option<String>,
}

impl Version {
    /// A release: `Version::new(1, 4, 2)` is 1.4.2.
    pub fn new(major: u32, minor: u32, patch: u32) -> Version {
        Version {
            major,
            minor,
            patch,
            pre: None,
        }
    }

    /// A pre-release: `Version::pre(2, 0, 0, "beta")` is 2.0.0-beta.
    pub fn pre(major: u32, minor: u32, patch: u32, label: &str) -> Version {
        Version {
            major,
            minor,
            patch,
            pre: Some(label.to_string()),
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/timeofday/src/lib.rs ]; then
  lib /home/learner/lab/crates/timeofday
  cat > /home/learner/lab/crates/timeofday/src/lib.rs <<'RS'
use std::fmt;

/// A time of day on a 24-hour clock, which displays as `09:05`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Time {
    pub hour: u8,
    pub minute: u8,
}

impl fmt::Display for Time {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:02}:{:02}", self.hour, self.minute)
    }
}

/// Why a piece of text isn't a time.
#[derive(Debug, PartialEq)]
pub enum ParseTimeError {
    /// There's no `:` between the hour and the minute.
    NoColon,
    /// The hour or the minute isn't a whole number from 0 to 255.
    NotANumber,
    /// The hour is past 23, or the minute past 59.
    OutOfRange,
}

impl fmt::Display for ParseTimeError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            ParseTimeError::NoColon => write!(f, "a time is HH:MM, with a colon"),
            ParseTimeError::NotANumber => write!(f, "the hour and the minute must be numbers"),
            ParseTimeError::OutOfRange => write!(f, "the hour must be 0 to 23, the minute 0 to 59"),
        }
    }
}
RS
fi
