# the testing-programs lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/visits/Cargo.toml ]; then
  lib /home/learner/lab/crates/visits
  cat >> /home/learner/lab/crates/visits/Cargo.toml <<'TOML'
[dev-dependencies]
tempfile = "3.27.0"
TOML
  cd /home/learner/lab/crates/visits
  cat > src/main.rs <<'RS'
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;

/// Where the count is kept: `$VISITS_FILE`, or `visits.txt` in the current directory.
fn visits_file() -> PathBuf {
    env::var_os("VISITS_FILE").map_or_else(|| PathBuf::from("visits.txt"), PathBuf::from)
}

fn main() -> ExitCode {
    let path = visits_file();
    if env::args().nth(1).as_deref() == Some("--reset") {
        // a file that isn't there is already reset
        let _ = fs::remove_file(&path);
        println!("reset");
        return ExitCode::SUCCESS;
    }
    let count: u32 = fs::read_to_string(&path)
        .ok()
        .and_then(|text| text.trim().parse().ok())
        .unwrap_or(0);
    let count = count + 1;
    if let Err(e) = fs::write(&path, format!("{count}\n")) {
        eprintln!("visits: can't write {}: {e}", path.display());
        return ExitCode::FAILURE;
    }
    println!("visit {count}");
    ExitCode::SUCCESS
}
RS
  mkdir -p tests
  cat > tests/cli.rs <<'RS'
use std::process::Command;

/// Runs `visits` with `args`, and returns what it printed.
fn visits(args: &[&str]) -> String {
    let output = Command::new(env!("CARGO_BIN_EXE_visits"))
        .args(args)
        .output()
        .unwrap();
    assert!(output.status.success());
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn first_visit() {
    assert_eq!(visits(&[]), "visit 1\n");
}

#[test]
fn counts_visits() {
    visits(&[]);
    assert_eq!(visits(&[]), "visit 2\n");
}

#[test]
fn reset_starts_over() {
    visits(&[]);
    assert_eq!(visits(&["--reset"]), "reset\n");
    assert_eq!(visits(&[]), "visit 1\n");
}
RS
  cargo generate-lockfile --offline -q
fi
if [ ! -e /home/learner/lab/crates/kv/Cargo.toml ]; then
  lib /home/learner/lab/crates/kv
  cat >> /home/learner/lab/crates/kv/Cargo.toml <<'TOML'
[dev-dependencies]
assert_cmd = "2.2.2"
predicates = "3.1.4"
tempfile = "3.27.0"
TOML
  cd /home/learner/lab/crates/kv
  cat > src/main.rs <<'RS'
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;

/// Where the pairs are kept: `$KV_FILE`, or `kv.txt` in the current directory.
fn kv_file() -> PathBuf {
    env::var_os("KV_FILE").map_or_else(|| PathBuf::from("kv.txt"), PathBuf::from)
}

fn main() -> ExitCode {
    let path = kv_file();
    let args: Vec<String> = env::args().skip(1).collect();
    let text = fs::read_to_string(&path).unwrap_or_default();
    // each line is a key, a tab, and its value
    let mut pairs: Vec<(&str, &str)> = text.lines().filter_map(|l| l.split_once('\t')).collect();
    match args.as_slice() {
        [cmd, key, value] if cmd == "set" => {
            pairs.retain(|(k, _)| *k != key.as_str());
            pairs.push((key, value));
            let text: String = pairs.iter().map(|(k, v)| format!("{k}\t{v}\n")).collect();
            if let Err(e) = fs::write(&path, text) {
                eprintln!("kv: can't write {}: {e}", path.display());
                return ExitCode::FAILURE;
            }
            ExitCode::SUCCESS
        }
        [cmd, key] if cmd == "get" => match pairs.iter().find(|(k, _)| *k == key.as_str()) {
            Some((_, value)) => {
                println!("{value}");
                ExitCode::SUCCESS
            }
            None => {
                eprintln!("kv: no key {key}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!("usage: kv set KEY VALUE | kv get KEY");
            ExitCode::from(2)
        }
    }
}
RS
  cargo generate-lockfile --offline -q
fi
if [ ! -e /home/learner/lab/crates/logs/Cargo.toml ]; then
  lib /home/learner/lab/crates/logs
  cat >> /home/learner/lab/crates/logs/Cargo.toml <<'TOML'
[dev-dependencies]
tempfile = "3.27.0"
TOML
  cd /home/learner/lab/crates/logs
  cat > src/lib.rs <<'RS'
//! Old log files, removed.

use std::fs;
use std::io;
use std::path::Path;

/// Removes the `.log` files in `dir` but the `keep` newest, and returns the names of the ones it
/// removed, oldest first. A log is named after its day, `2026-10-01.log`, so the newest has the
/// last name. Other files are left alone.
pub fn prune(dir: &Path, keep: usize) -> io::Result<Vec<String>> {
    let mut logs = Vec::new();
    for entry in fs::read_dir(dir)? {
        let name = entry?.file_name().to_string_lossy().into_owned();
        if name.ends_with(".log") {
            logs.push(name);
        }
    }
    logs.sort();
    let old = logs.len().saturating_sub(keep);
    let removed: Vec<String> = logs.into_iter().take(old).collect();
    for name in &removed {
        fs::remove_file(dir.join(name))?;
    }
    Ok(removed)
}
RS
  cargo generate-lockfile --offline -q
fi
