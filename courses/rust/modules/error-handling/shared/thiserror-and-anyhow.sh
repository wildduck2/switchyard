# the thiserror-and-anyhow lesson's packages, one each in /home/learner/lab/crates, with the
# crates they use in Cargo.toml and Cargo.lock
@include lib.sh
if [ ! -e /home/learner/lab/crates/uploads/src/lib.rs ]; then
  lib /home/learner/lab/crates/uploads
  echo 'thiserror = "2.0.21"' >> /home/learner/lab/crates/uploads/Cargo.toml
  cat > /home/learner/lab/crates/uploads/src/lib.rs <<'RS'
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::path::Path;

/// The types of file that may be uploaded, by extension.
pub const ALLOWED: [&str; 3] = ["png", "jpg", "pdf"];

/// Why a file can't be uploaded.
#[derive(Debug)]
pub enum UploadError {
    /// The file can't be read.
    Read(io::Error),
    /// The file's extension isn't in `ALLOWED`.
    Kind(String),
    /// The file is larger than the limit.
    TooLarge { size: usize, limit: usize },
}

impl fmt::Display for UploadError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            UploadError::Read(_) => write!(f, "could not read the file"),
            UploadError::Kind(kind) => write!(f, "uploads of type {kind:?} are not allowed"),
            UploadError::TooLarge { size, limit } => {
                write!(f, "the file is {size} bytes, over the limit of {limit}")
            }
        }
    }
}

impl Error for UploadError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            UploadError::Read(e) => Some(e),
            _ => None,
        }
    }
}

/// The bytes of the file at `path`, if it may be uploaded: its extension is in `ALLOWED`, and it
/// is at most `limit` bytes.
///
/// # Errors
///
/// The file's type isn't allowed, it can't be read, or it is over the limit.
pub fn check_upload(path: &str, limit: usize) -> Result<Vec<u8>, UploadError> {
    let kind = Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("");
    if !ALLOWED.contains(&kind) {
        return Err(UploadError::Kind(kind.to_string()));
    }
    let bytes = fs::read(path).map_err(UploadError::Read)?;
    if bytes.len() > limit {
        return Err(UploadError::TooLarge {
            size: bytes.len(),
            limit,
        });
    }
    Ok(bytes)
}
RS
  (cd /home/learner/lab/crates/uploads && cargo generate-lockfile --offline -q)
fi
if [ ! -e /home/learner/lab/crates/importer/src/lib.rs ]; then
  lib /home/learner/lab/crates/importer
  echo 'anyhow = "1.0.104"' >> /home/learner/lab/crates/importer/Cargo.toml
  cat > /home/learner/lab/crates/importer/src/lib.rs <<'RS'
use anyhow::Result;
use std::fs;

/// The total of the ages in the file at `path`, one person to a line as `name,age`. Blank lines
/// don't count.
///
/// # Errors
///
/// The file can't be read, a line has no comma or an age that isn't a number, or the file has no
/// people.
pub fn total_age(path: &str) -> Result<u32> {
    let text = fs::read_to_string(path)?;
    let mut total = 0;
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let (_, age) = line.split_once(',').unwrap();
        let age: u32 = age.trim().parse()?;
        total += age;
    }
    Ok(total)
}
RS
  (cd /home/learner/lab/crates/importer && cargo generate-lockfile --offline -q)
fi
if [ ! -e /home/learner/lab/crates/launchpad/src/lib.rs ]; then
  lib /home/learner/lab/crates/launchpad
  echo 'anyhow = "1.0.104"' >> /home/learner/lab/crates/launchpad/Cargo.toml
  echo 'thiserror = "2.0.21"' >> /home/learner/lab/crates/launchpad/Cargo.toml
  cat > /home/learner/lab/crates/launchpad/src/lib.rs <<'RS'
use anyhow::Context;
use std::num::ParseIntError;
use thiserror::Error;

/// What can be wrong with the settings.
#[derive(Debug, Error)]
pub enum ConfigError {
    /// The port isn't a number from 0 to 65535.
    #[error("bad port")]
    BadPort(#[from] ParseIntError),
    /// The settings have no line `port = N`.
    #[error("no port set")]
    NoPort,
}

/// Why the server can't start.
#[derive(Debug, Error)]
pub enum StartError {
    /// The settings are wrong.
    #[error("could not load the settings")]
    Config(#[from] ConfigError),
    /// The port is below 1024, which only the system may use.
    #[error("port {0} is reserved for the system")]
    Reserved(u16),
}

/// The port in the settings `text`, from its line `port = N`.
fn load_port(text: &str) -> Result<u16, ConfigError> {
    for line in text.lines() {
        if let Some(value) = line.strip_prefix("port =") {
            return Ok(value.trim().parse()?);
        }
    }
    Err(ConfigError::NoPort)
}

/// The port the server listens on, with the settings `text`.
///
/// # Errors
///
/// The settings are wrong, or their port is reserved.
pub fn start(text: &str) -> Result<u16, StartError> {
    let port = load_port(text)?;
    if port < 1024 {
        return Err(StartError::Reserved(port));
    }
    Ok(port)
}

/// `start`, for the application: its error, under the context `could not start the server`.
///
/// # Errors
///
/// Every error of `start`.
pub fn run(text: &str) -> anyhow::Result<u16> {
    start(text).context("could not start the server")
}

/// What to tell the user about `e`, an error from `run`.
pub fn advice(e: &anyhow::Error) -> String {
    format!("{e:#}")
}
RS
  (cd /home/learner/lab/crates/launchpad && cargo generate-lockfile --offline -q)
fi
