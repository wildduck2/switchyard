# the writing-tests lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/percent/Cargo.toml ]; then
  lib /home/learner/lab/crates/percent
  cd /home/learner/lab/crates/percent
  cat > src/lib.rs <<'RS'
//! A whole percentage, from 0 to 100.

use std::fmt;

/// A whole percentage, from 0 to 100.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Percent(u8);

impl Percent {
    /// The percentage `value`.
    ///
    /// # Panics
    ///
    /// If `value` is above 100.
    pub fn new(value: u8) -> Percent {
        if value > 100 {
            panic!("a percentage is 0 to 100, got {value}");
        }
        Percent(value)
    }

    /// This percentage of `amount`, rounded down.
    pub fn of(self, amount: u32) -> u32 {
        let part = u64::from(amount) * u64::from(self.0) / 100;
        // at most `amount`, so it fits
        part as u32
    }
}

impl fmt::Display for Percent {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}%", self.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
}
RS
fi
if [ ! -e /home/learner/lab/crates/rgb/Cargo.toml ]; then
  lib /home/learner/lab/crates/rgb
  cd /home/learner/lab/crates/rgb
  cat > src/lib.rs <<'RS'
//! Colors written as `#rrggbb`.

/// A color's red, green and blue.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rgb {
    pub red: u8,
    pub green: u8,
    pub blue: u8,
}

/// Why a color couldn't be read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ColorError {
    /// It doesn't start with `#`.
    NoHash,
    /// A character after the `#` that isn't a hexadecimal digit: the first one.
    Digit(char),
    /// It hasn't 6 digits after the `#`: how many it has.
    Length(usize),
}

/// Reads a color written as `#rrggbb`, with digits in either case.
pub fn parse(text: &str) -> Result<Rgb, ColorError> {
    let digits = text.strip_prefix('#').ok_or(ColorError::NoHash)?;
    if let Some(c) = digits.chars().find(|c| !c.is_ascii_hexdigit()) {
        return Err(ColorError::Digit(c));
    }
    if digits.len() != 6 {
        return Err(ColorError::Length(digits.len()));
    }
    // six hexadecimal digits, so each pair is a u8
    let channel = |at: usize| u8::from_str_radix(&digits[at..at + 2], 16).unwrap();
    Ok(Rgb {
        red: channel(0),
        green: channel(2),
        blue: channel(4),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
}
RS
fi
if [ ! -e /home/learner/lab/crates/stock/Cargo.toml ]; then
  lib /home/learner/lab/crates/stock
  cd /home/learner/lab/crates/stock
  cat > src/lib.rs <<'RS'
//! A shop's stock: how many of each item it has.

use std::collections::HashMap;

/// How many of each item there are, by name.
#[derive(Debug, Default)]
pub struct Stock {
    counts: HashMap<String, u32>,
}

impl Stock {
    /// An empty stock.
    pub fn new() -> Stock {
        Stock::default()
    }

    /// Adds `count` of `item` to what's there.
    pub fn add(&mut self, item: &str, count: u32) {
        *self.counts.entry(item.to_string()).or_insert(0) += count;
    }

    /// Takes `count` of `item` out.
    ///
    /// # Panics
    ///
    /// If there are fewer than `count`.
    pub fn take(&mut self, item: &str, count: u32) {
        let have = self.count(item);
        if have < count {
            panic!("only {have} {item} in stock, can't take {count}");
        }
        self.counts.insert(item.to_string(), have - count);
    }

    /// How many of `item` there are.
    pub fn count(&self, item: &str) -> u32 {
        self.counts.get(item).copied().unwrap_or(0)
    }

    /// How many items there are in all.
    pub fn total(&self) -> u32 {
        self.counts.values().sum()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adding_twice_adds_up() {
        let mut stock = Stock::new();
        stock.add("pen", 2);
        stock.add("pen", 3);
        assert!(stock.count("pen") > 0);
    }

    fn taking_leaves_the_rest() {
        let mut stock = Stock::new();
        stock.add("pen", 5);
        stock.take("pen", 2);
        assert_eq!(stock.count("pen"), 3);
    }

    #[test]
    #[should_panic]
    fn taking_too_many_panics() {
        let mut stock = Stock::new();
        stock.take("pen", 1);
    }

    #[test]
    fn total_counts_every_item() {
        let mut stock = Stock::new();
        stock.add("pen", 2);
        stock.add("ink", 3);
        assert_ne!(stock.total(), 0);
    }
}
RS
fi
