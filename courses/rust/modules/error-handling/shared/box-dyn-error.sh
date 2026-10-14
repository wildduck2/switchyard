# the box-dyn-error lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
if [ ! -e /home/learner/lab/crates/averages/src/lib.rs ]; then
  lib /home/learner/lab/crates/averages
  cat > /home/learner/lab/crates/averages/src/lib.rs <<'RS'
use std::fs;

/// The average of the numbers in the file at `path`, one to a line. Blank lines don't count.
///
/// # Errors
///
/// The file can't be read, a line isn't a number, or the file has no numbers: `no numbers in
/// {path}`.
pub fn average(path: &str) -> f64 {
    let text = fs::read_to_string(path).unwrap();
    let mut sum = 0.0;
    let mut count = 0;
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let n: f64 = line.trim().parse().unwrap();
        sum += n;
        count += 1;
    }
    sum / f64::from(count)
}
RS
fi
if [ ! -e /home/learner/lab/crates/defaults/src/lib.rs ]; then
  lib /home/learner/lab/crates/defaults
  cat > /home/learner/lab/crates/defaults/src/lib.rs <<'RS'
use std::error::Error;
use std::fs;

/// The port in the settings file at `path`, from its line `port = N`.
///
/// # Errors
///
/// The file can't be read, the port isn't a number from 0 to 65535, or the file sets no port.
pub fn load_port(path: &str) -> Result<u16, Box<dyn Error>> {
    let text = fs::read_to_string(path)?;
    for line in text.lines() {
        if let Some(value) = line.strip_prefix("port =") {
            let port: u16 = value.trim().parse()?;
            return Ok(port);
        }
    }
    Err("no port set".into())
}

/// The port in the settings file at `path`, or 8080 when there is no such file.
///
/// # Errors
///
/// Every error of `load_port` but a missing file.
pub fn port_or_default(path: &str) -> Result<u16, Box<dyn Error>> {
    load_port(path)
}
RS
fi
if [ ! -e /home/learner/lab/crates/workers/src/lib.rs ]; then
  lib /home/learner/lab/crates/workers
  cat > /home/learner/lab/crates/workers/src/lib.rs <<'RS'
use std::error::Error;
use std::fs;
use std::thread;

/// The number of lines in the file at `path`.
fn count_lines(path: &str) -> Result<usize, Box<dyn Error>> {
    let text = fs::read_to_string(path)?;
    Ok(text.lines().count())
}

/// The number of lines in each file, in the order of `paths`, each file counted on a thread of
/// its own.
///
/// # Errors
///
/// The error of the first file, in the order of `paths`, that can't be read.
pub fn count_all(paths: &[String]) -> Result<Vec<usize>, Box<dyn Error>> {
    let mut handles = Vec::new();
    for path in paths {
        let path = path.clone();
        handles.push(thread::spawn(move || count_lines(&path)));
    }
    let mut counts = Vec::new();
    for handle in handles {
        counts.push(handle.join().expect("a counting thread panicked")?);
    }
    Ok(counts)
}
RS
fi
