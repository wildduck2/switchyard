# the conversion-traits lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/rgb/src/lib.rs ]; then
  lib /home/learner/lab/crates/rgb
  cat > /home/learner/lab/crates/rgb/src/lib.rs <<'RS'
/// A colour, as amounts of red, green and blue.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rgb {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}
RS
fi
if [ ! -e /home/learner/lab/crates/weekday/src/lib.rs ]; then
  lib /home/learner/lab/crates/weekday
  cat > /home/learner/lab/crates/weekday/src/lib.rs <<'RS'
use std::fmt;

/// A day of the week. ISO 8601 numbers the days from 1, Monday, to 7, Sunday.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Weekday {
    Monday,
    Tuesday,
    Wednesday,
    Thursday,
    Friday,
    Saturday,
    Sunday,
}

/// The error for a number that isn't a day: anything but 1 to 7.
#[derive(Debug, PartialEq)]
pub struct NotADay(pub u8);

impl fmt::Display for NotADay {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{} is not a day of the week: days are 1 to 7", self.0)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/contacts/src/lib.rs ]; then
  lib /home/learner/lab/crates/contacts
  cat > /home/learner/lab/crates/contacts/src/lib.rs <<'RS'
/// A name and an email address.
#[derive(Debug, PartialEq)]
pub struct Contact {
    pub name: String,
    pub email: String,
}

impl Contact {
    pub fn new(name: String, email: String) -> Contact {
        Contact { name, email }
    }
}

/// Whether `text` looks like an email address: one `@`, with text before it and after it.
pub fn looks_like_email(text: &String) -> bool {
    match text.split_once('@') {
        Some((user, host)) => !user.is_empty() && !host.is_empty() && !host.contains('@'),
        None => false,
    }
}
RS
fi
