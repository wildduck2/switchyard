# the question-mark lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
@include mk.sh
if [ ! -e /home/learner/lab/crates/tally/src/lib.rs ]; then
  lib /home/learner/lab/crates/tally
  cat > /home/learner/lab/crates/tally/src/lib.rs <<'RS'
use std::fs;
use std::io;
use std::num::ParseIntError;

/// Why a file of numbers couldn't be totalled.
#[derive(Debug)]
pub enum TallyError {
    /// The file couldn't be read.
    Read(io::Error),
    /// A line isn't a whole number.
    Number(ParseIntError),
}

/// The sum of the whole numbers in the file at `path`, one to a line. Spaces around a number and
/// blank lines don't count.
///
/// # Errors
///
/// `TallyError::Read` when the file can't be read, and `TallyError::Number` when a line isn't a
/// whole number.
pub fn total(path: &str) -> Result<i64, TallyError> {
    let text = fs::read_to_string(path).unwrap();
    let mut sum = 0;
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let n: i64 = line.trim().parse().unwrap();
        sum += n;
    }
    Ok(sum)
}
RS
fi
if [ ! -e /home/learner/lab/crates/ports/src/lib.rs ]; then
  lib /home/learner/lab/crates/ports
  cat > /home/learner/lab/crates/ports/src/lib.rs <<'RS'
/// The port in a settings line such as `port = 8080`. The key and the value are trimmed of the
/// spaces around them.
///
/// # Errors
///
/// - no `=` in the line: `no = in {line:?}`
/// - a key other than `port`: `expected port, found {key:?}`
/// - a value that isn't a port number: `{value:?} is not a port: {error}`
pub fn port(line: &str) -> Result<u16, String> {
    let (key, value) = line.split_once('=').unwrap();
    if key.trim() != "port" {
        panic!("expected port");
    }
    Ok(value.trim().parse().unwrap())
}
RS
fi
mk /home/learner/lab/crates/linecount <<'RS'
use std::env;
use std::fs;
use std::io;

/// The number of lines in the file at `path`.
fn count_lines(path: &str) -> io::Result<usize> {
    let text = fs::read_to_string(path).expect("the file should be readable");
    Ok(text.lines().count())
}

fn main() {
    for path in env::args().skip(1) {
        let lines = count_lines(&path).expect("the file should be readable");
        println!("{lines} {path}");
    }
}
RS
