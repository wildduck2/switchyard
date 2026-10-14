# the custom-error-types lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
if [ ! -e /home/learner/lab/crates/orders/src/lib.rs ]; then
  lib /home/learner/lab/crates/orders
  cat > /home/learner/lab/crates/orders/src/lib.rs <<'RS'
use std::num::ParseIntError;

/// Why an order couldn't be read.
#[derive(Debug)]
pub enum OrderError {
    /// The order has no lines.
    Empty,
    /// A line names an item the shop doesn't sell.
    UnknownItem { line: usize, item: String },
    /// A line's quantity isn't a whole number.
    Quantity { line: usize, source: ParseIntError },
}

/// The items the shop sells.
pub const ITEMS: [&str; 3] = ["apple", "bread", "milk"];

/// The lines of an order such as `"2 apple\n1 milk"`: a quantity, a space and an item, one to a
/// line.
///
/// # Errors
///
/// `OrderError::Empty` for an order with no lines, `OrderError::Quantity` for a quantity that isn't
/// a whole number, and `OrderError::UnknownItem` for an item that isn't in `ITEMS`. Lines count
/// from 1.
pub fn parse_order(text: &str) -> Result<Vec<(u32, String)>, OrderError> {
    let mut lines = Vec::new();
    for (i, line) in text.lines().enumerate() {
        let (quantity, item) = line.trim().split_once(' ').unwrap_or((line.trim(), ""));
        let quantity = quantity.parse().map_err(|source| OrderError::Quantity {
            line: i + 1,
            source,
        })?;
        if !ITEMS.contains(&item) {
            return Err(OrderError::UnknownItem {
                line: i + 1,
                item: item.to_string(),
            });
        }
        lines.push((quantity, item.to_string()));
    }
    if lines.is_empty() {
        return Err(OrderError::Empty);
    }
    Ok(lines)
}
RS
fi
if [ ! -e /home/learner/lab/crates/launcher/src/lib.rs ]; then
  lib /home/learner/lab/crates/launcher
  cat > /home/learner/lab/crates/launcher/src/lib.rs <<'RS'
use std::error::Error;
use std::fmt;
use std::num::ParseIntError;

/// Why the settings couldn't be loaded.
#[derive(Debug)]
pub enum ConfigError {
    /// The port isn't a number from 0 to 65535.
    BadPort(ParseIntError),
    /// The settings set no port.
    NoPort,
}

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            ConfigError::BadPort(_) => write!(f, "bad port"),
            ConfigError::NoPort => write!(f, "no port set"),
        }
    }
}

impl Error for ConfigError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            ConfigError::BadPort(e) => Some(e),
            ConfigError::NoPort => None,
        }
    }
}

/// The port in settings text such as `"name = demo\nport = 8080"`.
pub fn load_port(text: &str) -> Result<u16, ConfigError> {
    for line in text.lines() {
        if let Some(value) = line.strip_prefix("port =") {
            return value.trim().parse().map_err(ConfigError::BadPort);
        }
    }
    Err(ConfigError::NoPort)
}

/// Why the server couldn't start.
#[derive(Debug)]
pub enum StartError {
    /// The settings couldn't be loaded.
    Config(ConfigError),
    /// The port is below 1024, which only the system may use.
    Reserved(u16),
}

/// The port to listen on, from settings text.
///
/// # Errors
///
/// `StartError::Config` when the settings can't be loaded, and `StartError::Reserved` for a port
/// below 1024.
pub fn start(text: &str) -> Result<u16, StartError> {
    let port = load_port(text).unwrap();
    if port < 1024 {
        panic!("port {port} is reserved");
    }
    Ok(port)
}
RS
fi
if [ ! -e /home/learner/lab/crates/causes/src/lib.rs ]; then
  lib /home/learner/lab/crates/causes
  cat > /home/learner/lab/crates/causes/src/lib.rs <<'RS'
use std::error::Error;

/// A report of `error` and the errors under it, one to a line: `error: ` and the error's message,
/// then `caused by: ` and the message of its source, of that error's source, and so on to the
/// bottom.
pub fn describe(error: &dyn Error) -> String {
    format!("error: {error}")
}
RS
fi
