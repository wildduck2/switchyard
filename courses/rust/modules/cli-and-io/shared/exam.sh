# exam_bin NAME: copies ~/lab/NAME, without its target, to /var/tmp/exam-probe/NAME, goes there and
# builds it, with T the target directory and b the binary. When it doesn't build, prints the first
# error and returns 1
exam_bin() {
  [ -f /home/learner/lab/$1/Cargo.toml ] || { echo "there is no ~/lab/$1/Cargo.toml"; return 1; }
  T=/var/tmp/exam-target
  cd /var/tmp && rm -rf /var/tmp/exam-probe && mkdir -p /var/tmp/exam-probe
  rsync -a --exclude target --exclude .git /home/learner/lab/$1/ /var/tmp/exam-probe/$1/
  cd /var/tmp/exam-probe/$1
  log=$(cargo build --offline -q --target-dir $T 2>&1) || { printf '%s\n' "$log" | grep -m 1 -E '^error'; return 1; }
  b=$T/debug/$1
}
# count DIR: makes the exam_count crate, which counts like wc only for small UTF-8 files
count() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_count"
version = "0.1.0"
edition = "2024"

[dependencies]
clap = { version = "4.6.7", features = ["derive"] }
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_count: counts the lines, words and bytes in files, like `wc`.

use std::fs;

use clap::Parser;

/// Counts the lines, words and bytes in each FILE
#[derive(Parser)]
#[command(version)]
struct Cli {
    /// The files to count
    files: Vec<String>,
}

fn main() {
    let cli = Cli::parse();
    for path in &cli.files {
        let text = fs::read_to_string(path).unwrap();
        let lines = text.lines().count();
        let words = text.split_whitespace().count();
        println!("{lines} {words} {} {path}", text.len());
    }
}
RS
}
# backup DIR: makes the exam_backup crate, which reads its settings by hand, from fixed paths
backup() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_backup"
version = "0.1.0"
edition = "2024"

[dependencies]
clap = { version = "4.6.7", features = ["derive", "env"] }
directories = "6.0.0"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.152"
toml = "1.1.8"
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_backup: will back up files. For now, it works out the settings it would use, and prints
//! them.

use std::env;
use std::fs;

use clap::Parser;

/// Prints the settings exam_backup would make backups with, as JSON
#[derive(Parser)]
#[command(version)]
struct Cli {
    /// How many backups to keep
    #[arg(long, value_name = "N")]
    keep: Option<u32>,

    /// The directory to put the backups in
    #[arg(long, value_name = "DIR")]
    dir: Option<String>,
}

fn main() {
    let cli = Cli::parse();
    let home = env::var("HOME").unwrap();
    let mut keep = 7;
    let mut dir = format!("{home}/.local/share/exam_backup/backups");
    let mut compress = false;
    // the config file has lines like `keep = 3`
    if let Ok(text) = fs::read_to_string(format!("{home}/.config/exam_backup/config.toml")) {
        for line in text.lines() {
            let Some((key, value)) = line.split_once('=') else {
                continue;
            };
            let value = value.trim().trim_matches('"');
            match key.trim() {
                "keep" => keep = value.parse().unwrap(),
                "dir" => dir = value.to_string(),
                "compress" => compress = value == "true",
                _ => {}
            }
        }
    }
    if let Some(n) = cli.keep {
        keep = n;
    }
    if let Some(d) = cli.dir {
        dir = d;
    }
    println!("{{\"keep\":{keep},\"dir\":\"{dir}\",\"compress\":{compress}}}");
}
RS
}
# retry DIR: makes the exam_retry crate, which runs its command through a shell and keeps its output
retry() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_retry"
version = "0.1.0"
edition = "2024"

[dependencies]
clap = { version = "4.6.7", features = ["derive"] }
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_retry: runs a command again while it fails.

use std::process::{self, Command};

use clap::Parser;

/// Runs COMMAND, and runs it again while it fails, up to N times in all
#[derive(Parser)]
#[command(version)]
struct Cli {
    /// How many times to run COMMAND at most
    #[arg(short = 'n', long, value_name = "N", default_value_t = 3)]
    times: u32,

    /// The command to run, and its arguments
    #[arg(required = true, trailing_var_arg = true, value_name = "COMMAND")]
    command: Vec<String>,
}

fn main() {
    let cli = Cli::parse();
    for attempt in 1..=cli.times {
        let output = Command::new("sh")
            .arg("-c")
            .arg(cli.command.join(" "))
            .output()
            .unwrap();
        print!("{}", String::from_utf8_lossy(&output.stdout));
        eprint!("{}", String::from_utf8_lossy(&output.stderr));
        if output.status.success() {
            return;
        }
        eprintln!("exam_retry: attempt {attempt} of {} failed", cli.times);
    }
    process::exit(1);
}
RS
}
