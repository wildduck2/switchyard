# sweep_at N: makes /home/learner/lab/sweep as the module has left it at step N, unless it's already
# there. 1: lesson 1's parser, with --smaller-than and clean's --trash-dir and --yes to do; 2: those
# too; 3: lesson 2's walk and clean, with --exclude and stats to do; 4: those too; 5: lesson 3's
# buffered output, -z and --from, with -z for --from and stats' --output to do; 6: those too
sweep_at() {
  [ -e /home/learner/lab/sweep/Cargo.toml ] && return 0
  mkdir -p /home/learner/lab && cd /home/learner/lab && cargo new -q sweep && cd sweep || return 1
  cat > Cargo.toml <<'T'
[package]
name = "sweep"
version = "0.1.0"
edition = "2024"

[dependencies]
clap = { version = "4.6.7", features = ["derive"] }
T
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

use std::path::PathBuf;
use std::time::Duration;

use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    quiet: bool,

    #[command(subcommand)]
    command: Command,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long)]
        delete: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    paths: Vec<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    hidden: bool,

    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    exclude: Vec<String>,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    older_than: Option<Duration>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let unit: u64 = match unit {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
    };
    n.checked_mul(unit)
        .ok_or_else(|| format!("`{s}` is too large"))
}

/// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
fn parse_age(s: &str) -> Result<Duration, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let seconds: u64 = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 60 * 60,
        "d" => 24 * 60 * 60,
        _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
    };
    n.checked_mul(seconds)
        .map(Duration::from_secs)
        .ok_or_else(|| format!("`{s}` is too long"))
}

/// Splits `s` after its leading digits: `5M` into `5` and `M`.
fn split_number(s: &str) -> (&str, &str) {
    let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
    s.split_at(s.len() - unit.len())
}

impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        Ok(self)
    }
}

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    println!("{cli:#?}");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }

    #[test]
    fn sizes_and_ages() {
        let cli =
            Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                .unwrap();
        let Command::Find { filter, .. } = cli.command else {
            panic!("not find: {:?}", cli.command);
        };
        assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
        assert_eq!(
            filter.older_than,
            Some(Duration::from_secs(7 * 24 * 60 * 60))
        );
        assert_eq!(filter.paths, [PathBuf::from(".")]);
    }

    #[test]
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
}
RS
  [ "$1" -ge 2 ] || return 0
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

use std::path::PathBuf;
use std::time::Duration;

use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    quiet: bool,

    #[command(subcommand)]
    command: Command,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long, requires = "yes")]
        delete: bool,

        /// Move the files to this directory instead of the trash
        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
        trash_dir: Option<PathBuf>,

        /// Don't ask before deleting: --delete needs it
        #[arg(short, long)]
        yes: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    paths: Vec<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    hidden: bool,

    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    exclude: Vec<String>,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    older_than: Option<Duration>,

    /// Only files smaller than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    smaller_than: Option<u64>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let unit: u64 = match unit {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
    };
    n.checked_mul(unit)
        .ok_or_else(|| format!("`{s}` is too large"))
}

/// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
fn parse_age(s: &str) -> Result<Duration, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let seconds: u64 = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 60 * 60,
        "d" => 24 * 60 * 60,
        _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
    };
    n.checked_mul(seconds)
        .map(Duration::from_secs)
        .ok_or_else(|| format!("`{s}` is too long"))
}

/// Splits `s` after its leading digits: `5M` into `5` and `M`.
fn split_number(s: &str) -> (&str, &str) {
    let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
    s.split_at(s.len() - unit.len())
}

impl Command {
    /// Which files the command works on: every command has a filter.
    fn filter(&self) -> &Filter {
        match self {
            Command::Find { filter, .. }
            | Command::Stats { filter }
            | Command::Clean { filter, .. } => filter,
        }
    }
}

impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        let filter = self.command.filter();
        if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
            && smaller <= larger
        {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                format!(
                    "--smaller-than ({smaller} bytes) has to be larger than --larger-than ({larger} bytes)"
                ),
            ));
        }
        Ok(self)
    }
}

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    println!("{cli:#?}");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }

    #[test]
    fn sizes_and_ages() {
        let cli =
            Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                .unwrap();
        let Command::Find { filter, .. } = cli.command else {
            panic!("not find: {:?}", cli.command);
        };
        assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
        assert_eq!(
            filter.older_than,
            Some(Duration::from_secs(7 * 24 * 60 * 60))
        );
        assert_eq!(filter.paths, [PathBuf::from(".")]);
    }

    #[test]
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
}
RS
  [ "$1" -ge 3 ] || return 0
  mkdir -p examples
  cat > Cargo.toml <<'RS'
[package]
name = "sweep"
version = "0.1.0"
edition = "2024"

[dependencies]
clap = { version = "4.6.7", features = ["derive"] }
walkdir = "2.5.0"
RS
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod clean;
mod cli;
mod show;
mod walk;

use std::cmp::Reverse;
use std::env;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use clap::Parser;

use crate::cli::{Cli, Command, Sort};

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    match &cli.command {
        Command::Find { filter, sort } => {
            let mut found = walk::find(filter);
            match sort {
                Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
            }
            for f in &found {
                if cli.verbose > 0 {
                    println!(
                        "{:03o} {:>5} {:>4} {}",
                        f.mode & 0o777,
                        show::size(f.size),
                        show::age(f.age),
                        f.path.display()
                    );
                } else {
                    println!("{}", f.path.display());
                }
            }
        }
        Command::Stats { .. } => todo!("stats"),
        Command::Clean {
            filter,
            delete,
            trash_dir,
            dry_run,
            ..
        } => {
            let found = walk::find(filter);
            let trash = if *delete {
                None
            } else {
                // each clean gets a directory of its own in the trash, named for when it ran
                let dir = trash_dir.clone().unwrap_or_else(default_trash);
                let now = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default();
                Some(dir.join(now.as_secs().to_string()))
            };
            let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run);
            let done = match (*dry_run, &trash) {
                (true, _) => "would clean",
                (false, Some(_)) => "moved",
                (false, None) => "deleted",
            };
            println!("{done} {}, {}", show::files(count), show::size(bytes));
            if let (false, Some(run)) = (*dry_run, &trash)
                && count > 0
            {
                println!("to {}", run.display());
            }
        }
    }
}

/// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
fn default_trash() -> PathBuf {
    env::home_dir()
        .unwrap_or_default()
        .join(".local/share/sweep/trash")
}
RS
  cat > src/cli.rs <<'RS'
//! The command line: sweep's arguments, and how they're parsed.

use std::path::PathBuf;
use std::time::Duration;

use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
pub struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    pub verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    pub quiet: bool,

    #[command(subcommand)]
    pub command: Command,
}

#[derive(Debug, Subcommand)]
pub enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long, requires = "yes")]
        delete: bool,

        /// Move the files to this directory instead of the trash
        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
        trash_dir: Option<PathBuf>,

        /// Don't ask before deleting: --delete needs it
        #[arg(short, long)]
        yes: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
pub struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    pub paths: Vec<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    pub extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    pub hidden: bool,

    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    pub exclude: Vec<String>,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    pub max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    pub older_than: Option<Duration>,

    /// Only files smaller than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub smaller_than: Option<u64>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
pub enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let unit: u64 = match unit {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
    };
    n.checked_mul(unit)
        .ok_or_else(|| format!("`{s}` is too large"))
}

/// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
fn parse_age(s: &str) -> Result<Duration, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let seconds: u64 = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 60 * 60,
        "d" => 24 * 60 * 60,
        _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
    };
    n.checked_mul(seconds)
        .map(Duration::from_secs)
        .ok_or_else(|| format!("`{s}` is too long"))
}

/// Splits `s` after its leading digits: `5M` into `5` and `M`.
fn split_number(s: &str) -> (&str, &str) {
    let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
    s.split_at(s.len() - unit.len())
}

impl Command {
    /// Which files the command works on: every command has a filter.
    fn filter(&self) -> &Filter {
        match self {
            Command::Find { filter, .. }
            | Command::Stats { filter }
            | Command::Clean { filter, .. } => filter,
        }
    }
}

impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    pub fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        let filter = self.command.filter();
        if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
            && smaller <= larger
        {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                format!(
                    "--smaller-than ({smaller} bytes) has to be larger than --larger-than ({larger} bytes)"
                ),
            ));
        }
        Ok(self)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }

    #[test]
    fn sizes_and_ages() {
        let cli =
            Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                .unwrap();
        let Command::Find { filter, .. } = cli.command else {
            panic!("not find: {:?}", cli.command);
        };
        assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
        assert_eq!(
            filter.older_than,
            Some(Duration::from_secs(7 * 24 * 60 * 60))
        );
        assert_eq!(filter.paths, [PathBuf::from(".")]);
    }

    #[test]
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
}
RS
  cat > src/walk.rs <<'RS'
//! Walking the directory trees, and picking out the files that match a filter.

use std::ffi::OsStr;
use std::fs::Metadata;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::time::Duration;

use walkdir::{DirEntry, WalkDir};

use crate::cli::Filter;

/// A file that matched, with what the filters found out about it.
#[derive(Debug)]
pub struct Found {
    pub path: PathBuf,
    pub size: u64,
    /// How long ago it last changed.
    pub age: Duration,
    /// Its mode: the file type and permission bits, like `0o100644`.
    pub mode: u32,
}

/// Walks each of the filter's paths, and returns the files that match. An entry it can't read is
/// reported on standard error, and the walk goes on.
pub fn find(filter: &Filter) -> Vec<Found> {
    let mut found = Vec::new();
    for root in &filter.paths {
        let mut walk = WalkDir::new(root);
        if let Some(depth) = filter.max_depth {
            walk = walk.max_depth(depth as usize);
        }
        for entry in walk.into_iter().filter_entry(|e| filter.enters(e)) {
            match entry.and_then(|e| filter.check(&e)) {
                Ok(Some(f)) => found.push(f),
                Ok(None) => {}
                Err(e) => eprintln!("sweep: {e}"),
            }
        }
    }
    found
}

impl Filter {
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
    /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`.
    fn enters(&self, entry: &DirEntry) -> bool {
        entry.depth() == 0 || self.hidden || is_visible(entry.file_name())
    }

    /// The entry as a `Found`, if it's a file that passes the filters.
    fn check(&self, entry: &DirEntry) -> walkdir::Result<Option<Found>> {
        if entry.file_type().is_file() {
            let found = Found::new(entry.path().to_path_buf(), &entry.metadata()?);
            Ok(self.matches(&found).then_some(found))
        } else {
            Ok(None)
        }
    }

    /// Whether a file passes the size, age and extension filters.
    fn matches(&self, f: &Found) -> bool {
        self.larger_than.is_none_or(|n| f.size > n)
            && self.smaller_than.is_none_or(|n| f.size < n)
            && self.older_than.is_none_or(|d| f.age > d)
            && (self.extensions.is_empty()
                || self
                    .extensions
                    .iter()
                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
    }
}

impl Found {
    fn new(path: PathBuf, meta: &Metadata) -> Found {
        // a time in the future, from a clock that was wrong, counts as no time ago
        let age = meta
            .modified()
            .ok()
            .and_then(|t| t.elapsed().ok())
            .unwrap_or_default();
        Found {
            path,
            size: meta.len(),
            age,
            mode: meta.permissions().mode(),
        }
    }
}

/// Whether a file name doesn't start with a dot. Names are bytes on Linux, so this looks at the
/// first byte, which works for names that aren't UTF-8 too.
fn is_visible(name: &OsStr) -> bool {
    name.as_encoded_bytes().first() != Some(&b'.')
}
RS
  cat > src/show.rs <<'RS'
//! Sizes and ages, written for people to read.

use std::time::Duration;

/// A size the way `ls -lh` writes one: `512`, `20K`, `6.0M`, with a decimal below 10.
pub fn size(bytes: u64) -> String {
    let units = ["K", "M", "G", "T"];
    if bytes < 1024 {
        return bytes.to_string();
    }
    let mut n = bytes as f64 / 1024.0;
    let mut unit = 0;
    while n >= 1024.0 && unit < units.len() - 1 {
        n /= 1024.0;
        unit += 1;
    }
    if n < 10.0 {
        format!("{n:.1}{}", units[unit])
    } else {
        format!("{n:.0}{}", units[unit])
    }
}

/// A number of files: `1 file`, `2 files`.
pub fn files(n: usize) -> String {
    if n == 1 {
        "1 file".to_string()
    } else {
        format!("{n} files")
    }
}

/// An age in its largest whole unit: `45s`, `12m`, `3h`, `10d`.
pub fn age(d: Duration) -> String {
    let s = d.as_secs();
    match s {
        0..60 => format!("{s}s"),
        60..3600 => format!("{}m", s / 60),
        3600..86400 => format!("{}h", s / 3600),
        _ => format!("{}d", s / 86400),
    }
}
RS
  cat > src/clean.rs <<'RS'
//! Cleaning up: moving files to the trash, or deleting them.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::walk::Found;

/// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` says what it
/// would do. Returns how many files it cleaned and their total size. A file it can't clean is
/// reported on standard error, and it goes on.
pub fn clean(found: &[Found], trash: Option<&Path>, dry_run: bool) -> (usize, u64) {
    let (mut count, mut bytes) = (0, 0);
    for f in found {
        let done = match trash {
            Some(run) => destination(run, &f.path).and_then(|to| {
                if dry_run {
                    println!("would move {} to {}", f.path.display(), to.display());
                    Ok(())
                } else {
                    move_file(&f.path, &to)
                }
            }),
            None if dry_run => {
                println!("would delete {}", f.path.display());
                Ok(())
            }
            None => fs::remove_file(&f.path),
        };
        match done {
            Ok(()) => {
                count += 1;
                bytes += f.size;
            }
            Err(e) => eprintln!("sweep: {}: {e}", f.path.display()),
        }
    }
    (count, bytes)
}

/// Where a file goes in the trash: under `run`, at the whole of its absolute path, so it's clear
/// where to put it back.
fn destination(run: &Path, path: &Path) -> io::Result<PathBuf> {
    let abs = fs::canonicalize(path)?;
    Ok(run.join(abs.strip_prefix("/").unwrap_or(&abs)))
}

/// Moves a file to `to`, making the directories it needs. `rename` can't move a file to another
/// file system, so then it copies the file, with its time, and removes the original.
fn move_file(from: &Path, to: &Path) -> io::Result<()> {
    if let Some(dir) = to.parent() {
        fs::create_dir_all(dir)?;
    }
    match fs::rename(from, to) {
        Err(e) if e.kind() == io::ErrorKind::CrossesDevices => {
            let modified = fs::metadata(from)?.modified()?;
            fs::copy(from, to)?;
            fs::File::options()
                .write(true)
                .open(to)?
                .set_modified(modified)?;
            fs::remove_file(from)
        }
        moved => moved,
    }
}
RS
  cat > examples/paths.rs <<'RS'
//! What `Path` makes of a few paths, without looking at the file system.

use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

fn main() {
    for p in [
        "logs/build.log",
        "notes/todo.txt~",
        ".cache",
        "/home/learner/lab",
    ] {
        show(Path::new(p));
    }
    // a name that isn't UTF-8: caf, then the byte 0xE9
    show(Path::new(OsStr::from_bytes(b"notes/caf\xe9.txt")));

    let lab = Path::new("/home/learner/lab");
    let logs = lab.join("mess").join("logs");
    println!("join: {}", logs.display());
    println!("strip_prefix: {:?}", logs.strip_prefix(lab));
    println!("starts_with: {}", logs.starts_with("/home/learner/la"));
    println!(
        "with_extension: {}",
        Path::new("logs/build.log").with_extension("gz").display()
    );
}

fn show(p: &Path) {
    println!("{p:?}");
    println!("  parent {:?}, file_name {:?}", p.parent(), p.file_name());
    println!(
        "  file_stem {:?}, extension {:?}",
        p.file_stem(),
        p.extension()
    );
    println!("  to_str {:?}, display {}", p.to_str(), p.display());
}
RS
  cat > examples/ls.rs <<'RS'
//! Lists a directory with `fs::read_dir`: a / after directories and an @ after symbolic links.

use std::env;
use std::fs;
use std::io;

fn main() -> io::Result<()> {
    let dir = env::args_os().nth(1).unwrap_or(".".into());
    for entry in fs::read_dir(&dir)? {
        let entry = entry?;
        let kind = entry.file_type()?;
        let mark = if kind.is_dir() {
            "/"
        } else if kind.is_symlink() {
            "@"
        } else {
            ""
        };
        println!("{}{mark}", entry.file_name().display());
    }
    Ok(())
}
RS
  [ "$1" -ge 4 ] || return 0
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod clean;
mod cli;
mod show;
mod stats;
mod walk;

use std::cmp::Reverse;
use std::env;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use clap::Parser;

use crate::cli::{Cli, Command, Sort};

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    match &cli.command {
        Command::Find { filter, sort } => {
            let mut found = walk::find(filter);
            match sort {
                Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
            }
            for f in &found {
                if cli.verbose > 0 {
                    println!(
                        "{:03o} {:>5} {:>4} {}",
                        f.mode & 0o777,
                        show::size(f.size),
                        show::age(f.age),
                        f.path.display()
                    );
                } else {
                    println!("{}", f.path.display());
                }
            }
        }
        Command::Stats { filter } => stats::print(&walk::find(filter)),
        Command::Clean {
            filter,
            delete,
            trash_dir,
            dry_run,
            ..
        } => {
            let found = walk::find(filter);
            let trash = if *delete {
                None
            } else {
                // each clean gets a directory of its own in the trash, named for when it ran
                let dir = trash_dir.clone().unwrap_or_else(default_trash);
                let now = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default();
                Some(dir.join(now.as_secs().to_string()))
            };
            let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run);
            let done = match (*dry_run, &trash) {
                (true, _) => "would clean",
                (false, Some(_)) => "moved",
                (false, None) => "deleted",
            };
            println!("{done} {}, {}", show::files(count), show::size(bytes));
            if let (false, Some(run)) = (*dry_run, &trash)
                && count > 0
            {
                println!("to {}", run.display());
            }
        }
    }
}

/// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
fn default_trash() -> PathBuf {
    env::home_dir()
        .unwrap_or_default()
        .join(".local/share/sweep/trash")
}
RS
  cat > src/walk.rs <<'RS'
//! Walking the directory trees, and picking out the files that match a filter.

use std::ffi::OsStr;
use std::fs::Metadata;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::time::Duration;

use walkdir::{DirEntry, WalkDir};

use crate::cli::Filter;

/// A file that matched, with what the filters found out about it.
#[derive(Debug)]
pub struct Found {
    pub path: PathBuf,
    pub size: u64,
    /// How long ago it last changed.
    pub age: Duration,
    /// Its mode: the file type and permission bits, like `0o100644`.
    pub mode: u32,
}

/// Walks each of the filter's paths, and returns the files that match. An entry it can't read is
/// reported on standard error, and the walk goes on.
pub fn find(filter: &Filter) -> Vec<Found> {
    let mut found = Vec::new();
    for root in &filter.paths {
        let mut walk = WalkDir::new(root);
        if let Some(depth) = filter.max_depth {
            walk = walk.max_depth(depth as usize);
        }
        for entry in walk.into_iter().filter_entry(|e| filter.enters(e)) {
            match entry.and_then(|e| filter.check(&e)) {
                Ok(Some(f)) => found.push(f),
                Ok(None) => {}
                Err(e) => eprintln!("sweep: {e}"),
            }
        }
    }
    found
}

impl Filter {
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
    /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`, and
    /// whose names `--exclude` didn't give.
    fn enters(&self, entry: &DirEntry) -> bool {
        let name = entry.file_name();
        entry.depth() == 0
            || ((self.hidden || is_visible(name))
                && self.exclude.iter().all(|x| name != OsStr::new(x)))
    }

    /// The entry as a `Found`, if it's a file that passes the filters.
    fn check(&self, entry: &DirEntry) -> walkdir::Result<Option<Found>> {
        if entry.file_type().is_file() {
            let found = Found::new(entry.path().to_path_buf(), &entry.metadata()?);
            Ok(self.matches(&found).then_some(found))
        } else {
            Ok(None)
        }
    }

    /// Whether a file passes the size, age and extension filters.
    fn matches(&self, f: &Found) -> bool {
        self.larger_than.is_none_or(|n| f.size > n)
            && self.smaller_than.is_none_or(|n| f.size < n)
            && self.older_than.is_none_or(|d| f.age > d)
            && (self.extensions.is_empty()
                || self
                    .extensions
                    .iter()
                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
    }
}

impl Found {
    fn new(path: PathBuf, meta: &Metadata) -> Found {
        // a time in the future, from a clock that was wrong, counts as no time ago
        let age = meta
            .modified()
            .ok()
            .and_then(|t| t.elapsed().ok())
            .unwrap_or_default();
        Found {
            path,
            size: meta.len(),
            age,
            mode: meta.permissions().mode(),
        }
    }
}

/// Whether a file name doesn't start with a dot. Names are bytes on Linux, so this looks at the
/// first byte, which works for names that aren't UTF-8 too.
fn is_visible(name: &OsStr) -> bool {
    name.as_encoded_bytes().first() != Some(&b'.')
}
RS
  cat > src/stats.rs <<'RS'
//! Counting the files that match, by extension.

use std::collections::BTreeMap;

use crate::show;
use crate::walk::Found;

/// Prints a line for each extension, in order, with how many files have it and their total size,
/// then a line for all of them. Files with no extension count under `-`.
pub fn print(found: &[Found]) {
    let mut by_ext: BTreeMap<String, (usize, u64)> = BTreeMap::new();
    for f in found {
        let ext = match f.path.extension() {
            Some(e) => e.to_string_lossy().into_owned(),
            None => "-".to_string(),
        };
        let (count, bytes) = by_ext.entry(ext).or_default();
        *count += 1;
        *bytes += f.size;
    }
    for (ext, (count, bytes)) in &by_ext {
        println!("{ext:<8} {count:>5} {:>6}", show::size(*bytes));
    }
    let total: u64 = found.iter().map(|f| f.size).sum();
    println!("{:<8} {:>5} {:>6}", "total", found.len(), show::size(total));
}
RS
  [ "$1" -ge 5 ] || return 0
  cat > examples/reads.rs <<'RS'
//! Reads standard input to its end, and says how many calls to `read` that took, and the most
//! bytes one of them returned.

use std::io::{self, Read};

fn main() -> io::Result<()> {
    let mut buf = vec![0; 1 << 20];
    let mut stdin = io::stdin().lock();
    let (mut calls, mut largest, mut total) = (0, 0, 0);
    loop {
        let n = stdin.read(&mut buf)?;
        calls += 1;
        if n == 0 {
            break;
        }
        largest = largest.max(n);
        total += n;
    }
    println!("{calls} reads, the largest {largest} bytes, {total} bytes in all");
    Ok(())
}
RS
  cat > examples/lines.rs <<'RS'
//! Writes N lines to standard output, with `println!` or, given `buffered`, through a `BufWriter`,
//! then says on standard error how many times it called `write`.

use std::env;
use std::fs;
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut args = env::args().skip(1);
    let n: u32 = args.next().and_then(|s| s.parse().ok()).unwrap_or(1000);
    if args.next().as_deref() == Some("buffered") {
        let mut out = BufWriter::new(io::stdout().lock());
        for i in 1..=n {
            writeln!(out, "line {i}")?;
        }
        out.flush()?;
    } else {
        for i in 1..=n {
            println!("line {i}");
        }
    }
    eprintln!("{n} lines, {} calls to write", write_calls()?);
    Ok(())
}

/// How many times this process has called `write` so far, which Linux counts in `/proc/self/io`, as
/// `syscw`.
fn write_calls() -> io::Result<u64> {
    let io = fs::read_to_string("/proc/self/io")?;
    let count = io
        .lines()
        .find_map(|l| l.strip_prefix("syscw:"))
        .and_then(|n| n.trim().parse().ok());
    Ok(count.unwrap_or(0))
}
RS
  cat > src/clean.rs <<'RS'
//! Cleaning up: moving files to the trash, or deleting them.

use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use crate::walk::Found;

/// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` writes to
/// `out` what it would do. Returns how many files it cleaned and their total size. A file it can't
/// clean is reported on standard error, and it goes on; an error writing to `out` stops it.
pub fn clean(
    found: &[Found],
    trash: Option<&Path>,
    dry_run: bool,
    out: &mut impl Write,
) -> io::Result<(usize, u64)> {
    let (mut count, mut bytes) = (0, 0);
    for f in found {
        let done = match trash {
            Some(run) => match destination(run, &f.path) {
                Ok(to) if dry_run => {
                    writeln!(out, "would move {} to {}", f.path.display(), to.display())?;
                    Ok(())
                }
                Ok(to) => move_file(&f.path, &to),
                Err(e) => Err(e),
            },
            None if dry_run => {
                writeln!(out, "would delete {}", f.path.display())?;
                Ok(())
            }
            None => fs::remove_file(&f.path),
        };
        match done {
            Ok(()) => {
                count += 1;
                bytes += f.size;
            }
            Err(e) => eprintln!("sweep: {}: {e}", f.path.display()),
        }
    }
    Ok((count, bytes))
}

/// Where a file goes in the trash: under `run`, at the whole of its absolute path, so it's clear
/// where to put it back.
fn destination(run: &Path, path: &Path) -> io::Result<PathBuf> {
    let abs = fs::canonicalize(path)?;
    Ok(run.join(abs.strip_prefix("/").unwrap_or(&abs)))
}

/// Moves a file to `to`, making the directories it needs. `rename` can't move a file to another
/// file system, so then it copies the file, with its time, and removes the original.
fn move_file(from: &Path, to: &Path) -> io::Result<()> {
    if let Some(dir) = to.parent() {
        fs::create_dir_all(dir)?;
    }
    match fs::rename(from, to) {
        Err(e) if e.kind() == io::ErrorKind::CrossesDevices => {
            let modified = fs::metadata(from)?.modified()?;
            fs::copy(from, to)?;
            fs::File::options()
                .write(true)
                .open(to)?
                .set_modified(modified)?;
            fs::remove_file(from)
        }
        moved => moved,
    }
}
RS
  cat > src/cli.rs <<'RS'
//! The command line: sweep's arguments, and how they're parsed.

use std::path::PathBuf;
use std::time::Duration;

use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
pub struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    pub verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    pub quiet: bool,

    /// End each path with a NUL byte instead of a newline, in what sweep prints and reads
    #[arg(short = 'z', long, global = true)]
    pub zero_terminated: bool,

    #[command(subcommand)]
    pub command: Command,
}

#[derive(Debug, Subcommand)]
pub enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long, requires = "yes")]
        delete: bool,

        /// Move the files to this directory instead of the trash
        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
        trash_dir: Option<PathBuf>,

        /// Don't ask before deleting: --delete needs it
        #[arg(short, long)]
        yes: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
pub struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    pub paths: Vec<PathBuf>,

    /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
    #[arg(long, value_name = "FILE", conflicts_with = "paths")]
    pub from: Option<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    pub extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    pub hidden: bool,

    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    pub exclude: Vec<String>,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    pub max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    pub older_than: Option<Duration>,

    /// Only files smaller than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub smaller_than: Option<u64>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
pub enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let unit: u64 = match unit {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
    };
    n.checked_mul(unit)
        .ok_or_else(|| format!("`{s}` is too large"))
}

/// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
fn parse_age(s: &str) -> Result<Duration, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let seconds: u64 = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 60 * 60,
        "d" => 24 * 60 * 60,
        _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
    };
    n.checked_mul(seconds)
        .map(Duration::from_secs)
        .ok_or_else(|| format!("`{s}` is too long"))
}

/// Splits `s` after its leading digits: `5M` into `5` and `M`.
fn split_number(s: &str) -> (&str, &str) {
    let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
    s.split_at(s.len() - unit.len())
}

impl Command {
    /// Which files the command works on: every command has a filter.
    fn filter(&self) -> &Filter {
        match self {
            Command::Find { filter, .. }
            | Command::Stats { filter }
            | Command::Clean { filter, .. } => filter,
        }
    }
}

impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    pub fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        let filter = self.command.filter();
        if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
            && smaller <= larger
        {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                format!(
                    "--smaller-than ({smaller} bytes) has to be larger than --larger-than ({larger} bytes)"
                ),
            ));
        }
        Ok(self)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }

    #[test]
    fn sizes_and_ages() {
        let cli =
            Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                .unwrap();
        let Command::Find { filter, .. } = cli.command else {
            panic!("not find: {:?}", cli.command);
        };
        assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
        assert_eq!(
            filter.older_than,
            Some(Duration::from_secs(7 * 24 * 60 * 60))
        );
        assert_eq!(filter.paths, [PathBuf::from(".")]);
    }

    #[test]
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
}
RS
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod clean;
mod cli;
mod show;
mod stats;
mod walk;

use std::cmp::Reverse;
use std::env;
use std::io::{self, BufWriter, Write};
use std::os::unix::ffi::OsStrExt;
use std::path::PathBuf;
use std::process;
use std::time::{SystemTime, UNIX_EPOCH};

use clap::Parser;

use crate::cli::{Cli, Command, Sort};

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    let mut out = BufWriter::new(io::stdout().lock());
    match run(&cli, &mut out).and_then(|()| out.flush()) {
        Ok(()) => {}
        // whatever reads the output stopped reading, as `head` does once it has its lines
        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
        Err(e) => {
            eprintln!("sweep: {e}");
            process::exit(1);
        }
    }
}

/// Runs the command, and writes what it prints to `out`.
fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
    match &cli.command {
        Command::Find { filter, sort } => {
            let mut found = walk::find(filter)?;
            match sort {
                Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
            }
            // with -z, each path is written as its bytes and ends with a NUL, for programs to read
            let end = if cli.zero_terminated { b'\0' } else { b'\n' };
            for f in &found {
                if cli.verbose > 0 {
                    write!(
                        out,
                        "{:03o} {:>5} {:>4} ",
                        f.mode & 0o777,
                        show::size(f.size),
                        show::age(f.age)
                    )?;
                }
                if cli.zero_terminated {
                    out.write_all(f.path.as_os_str().as_bytes())?;
                } else {
                    write!(out, "{}", f.path.display())?;
                }
                out.write_all(&[end])?;
            }
        }
        Command::Stats { filter } => stats::print(&walk::find(filter)?),
        Command::Clean {
            filter,
            delete,
            trash_dir,
            dry_run,
            ..
        } => {
            let found = walk::find(filter)?;
            let trash = if *delete {
                None
            } else {
                // each clean gets a directory of its own in the trash, named for when it ran
                let dir = trash_dir.clone().unwrap_or_else(default_trash);
                let now = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default();
                Some(dir.join(now.as_secs().to_string()))
            };
            let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run, out)?;
            let done = match (*dry_run, &trash) {
                (true, _) => "would clean",
                (false, Some(_)) => "moved",
                (false, None) => "deleted",
            };
            writeln!(out, "{done} {}, {}", show::files(count), show::size(bytes))?;
            if let (false, Some(run)) = (*dry_run, &trash)
                && count > 0
            {
                writeln!(out, "to {}", run.display())?;
            }
        }
    }
    Ok(())
}

/// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
fn default_trash() -> PathBuf {
    env::home_dir()
        .unwrap_or_default()
        .join(".local/share/sweep/trash")
}
RS
  cat > src/walk.rs <<'RS'
//! Walking the directory trees, and picking out the files that match a filter.

use std::ffi::{OsStr, OsString};
use std::fs::{self, File, Metadata};
use std::io::{self, BufRead, BufReader};
use std::os::unix::ffi::OsStringExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::Duration;

use walkdir::{DirEntry, WalkDir};

use crate::cli::Filter;

/// A file that matched, with what the filters found out about it.
#[derive(Debug)]
pub struct Found {
    pub path: PathBuf,
    pub size: u64,
    /// How long ago it last changed.
    pub age: Duration,
    /// Its mode: the file type and permission bits, like `0o100644`.
    pub mode: u32,
}

/// Finds the files that match: the ones `--from` lists, or the ones under the filter's paths. A
/// path it can't read is reported on standard error, and it goes on.
pub fn find(filter: &Filter) -> io::Result<Vec<Found>> {
    match &filter.from {
        Some(list) => listed(filter, list),
        None => Ok(walk(filter)),
    }
}

/// Walks each of the filter's paths, and returns the files that match.
fn walk(filter: &Filter) -> Vec<Found> {
    let mut found = Vec::new();
    for root in &filter.paths {
        let mut walk = WalkDir::new(root);
        if let Some(depth) = filter.max_depth {
            walk = walk.max_depth(depth as usize);
        }
        for entry in walk.into_iter().filter_entry(|e| filter.enters(e)) {
            match entry.and_then(|e| filter.check(&e)) {
                Ok(Some(f)) => found.push(f),
                Ok(None) => {}
                Err(e) => eprintln!("sweep: {e}"),
            }
        }
    }
    found
}

/// Checks the paths a list names, one per line, and returns the files that match. The walk's own
/// filters, `--hidden`, `--exclude` and `--max-depth`, don't apply: there's no walk.
fn listed(filter: &Filter, list: &Path) -> io::Result<Vec<Found>> {
    let mut found = Vec::new();
    for line in open(list)?.split(b'\n') {
        let line = line?;
        if line.is_empty() {
            continue;
        }
        let path = PathBuf::from(OsString::from_vec(line));
        match fs::symlink_metadata(&path) {
            Ok(meta) if meta.is_file() => {
                let f = Found::new(path, &meta);
                if filter.matches(&f) {
                    found.push(f);
                }
            }
            Ok(_) => {}
            Err(e) => eprintln!("sweep: {}: {e}", path.display()),
        }
    }
    Ok(found)
}

/// Opens a file to read, with a buffer, or standard input for `-`.
fn open(path: &Path) -> io::Result<Box<dyn BufRead>> {
    if path == Path::new("-") {
        return Ok(Box::new(io::stdin().lock()));
    }
    match File::open(path) {
        Ok(file) => Ok(Box::new(BufReader::new(file))),
        // an io::Error doesn't say which file it's about, so the message has to
        Err(e) => Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
    }
}

impl Filter {
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
    /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`, and
    /// whose names `--exclude` didn't give.
    fn enters(&self, entry: &DirEntry) -> bool {
        let name = entry.file_name();
        entry.depth() == 0
            || ((self.hidden || is_visible(name))
                && self.exclude.iter().all(|x| name != OsStr::new(x)))
    }

    /// The entry as a `Found`, if it's a file that passes the filters.
    fn check(&self, entry: &DirEntry) -> walkdir::Result<Option<Found>> {
        if entry.file_type().is_file() {
            let found = Found::new(entry.path().to_path_buf(), &entry.metadata()?);
            Ok(self.matches(&found).then_some(found))
        } else {
            Ok(None)
        }
    }

    /// Whether a file passes the size, age and extension filters.
    fn matches(&self, f: &Found) -> bool {
        self.larger_than.is_none_or(|n| f.size > n)
            && self.smaller_than.is_none_or(|n| f.size < n)
            && self.older_than.is_none_or(|d| f.age > d)
            && (self.extensions.is_empty()
                || self
                    .extensions
                    .iter()
                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
    }
}

impl Found {
    fn new(path: PathBuf, meta: &Metadata) -> Found {
        // a time in the future, from a clock that was wrong, counts as no time ago
        let age = meta
            .modified()
            .ok()
            .and_then(|t| t.elapsed().ok())
            .unwrap_or_default();
        Found {
            path,
            size: meta.len(),
            age,
            mode: meta.permissions().mode(),
        }
    }
}

/// Whether a file name doesn't start with a dot. Names are bytes on Linux, so this looks at the
/// first byte, which works for names that aren't UTF-8 too.
fn is_visible(name: &OsStr) -> bool {
    name.as_encoded_bytes().first() != Some(&b'.')
}
RS
  [ "$1" -ge 6 ] || return 0
  cat > src/walk.rs <<'RS'
//! Walking the directory trees, and picking out the files that match a filter.

use std::ffi::{OsStr, OsString};
use std::fs::{self, File, Metadata};
use std::io::{self, BufRead, BufReader};
use std::os::unix::ffi::OsStringExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::Duration;

use walkdir::{DirEntry, WalkDir};

use crate::cli::Filter;

/// A file that matched, with what the filters found out about it.
#[derive(Debug)]
pub struct Found {
    pub path: PathBuf,
    pub size: u64,
    /// How long ago it last changed.
    pub age: Duration,
    /// Its mode: the file type and permission bits, like `0o100644`.
    pub mode: u32,
}

/// Finds the files that match: the ones `--from` lists, or the ones under the filter's paths. With
/// `zero`, each path in the list ends with a NUL byte instead of a newline. A path it can't read is
/// reported on standard error, and it goes on.
pub fn find(filter: &Filter, zero: bool) -> io::Result<Vec<Found>> {
    match &filter.from {
        Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' }),
        None => Ok(walk(filter)),
    }
}

/// Walks each of the filter's paths, and returns the files that match.
fn walk(filter: &Filter) -> Vec<Found> {
    let mut found = Vec::new();
    for root in &filter.paths {
        let mut walk = WalkDir::new(root);
        if let Some(depth) = filter.max_depth {
            walk = walk.max_depth(depth as usize);
        }
        for entry in walk.into_iter().filter_entry(|e| filter.enters(e)) {
            match entry.and_then(|e| filter.check(&e)) {
                Ok(Some(f)) => found.push(f),
                Ok(None) => {}
                Err(e) => eprintln!("sweep: {e}"),
            }
        }
    }
    found
}

/// Checks the paths a list names, each one ending with the byte `end`, and returns the files that
/// match. The walk's own filters, `--hidden`, `--exclude` and `--max-depth`, don't apply: there's
/// no walk.
fn listed(filter: &Filter, list: &Path, end: u8) -> io::Result<Vec<Found>> {
    let mut found = Vec::new();
    for line in open(list)?.split(end) {
        let line = line?;
        if line.is_empty() {
            continue;
        }
        let path = PathBuf::from(OsString::from_vec(line));
        match fs::symlink_metadata(&path) {
            Ok(meta) if meta.is_file() => {
                let f = Found::new(path, &meta);
                if filter.matches(&f) {
                    found.push(f);
                }
            }
            Ok(_) => {}
            Err(e) => eprintln!("sweep: {}: {e}", path.display()),
        }
    }
    Ok(found)
}

/// Opens a file to read, with a buffer, or standard input for `-`.
fn open(path: &Path) -> io::Result<Box<dyn BufRead>> {
    if path == Path::new("-") {
        return Ok(Box::new(io::stdin().lock()));
    }
    match File::open(path) {
        Ok(file) => Ok(Box::new(BufReader::new(file))),
        // an io::Error doesn't say which file it's about, so the message has to
        Err(e) => Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
    }
}

impl Filter {
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
    /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`, and
    /// whose names `--exclude` didn't give.
    fn enters(&self, entry: &DirEntry) -> bool {
        let name = entry.file_name();
        entry.depth() == 0
            || ((self.hidden || is_visible(name))
                && self.exclude.iter().all(|x| name != OsStr::new(x)))
    }

    /// The entry as a `Found`, if it's a file that passes the filters.
    fn check(&self, entry: &DirEntry) -> walkdir::Result<Option<Found>> {
        if entry.file_type().is_file() {
            let found = Found::new(entry.path().to_path_buf(), &entry.metadata()?);
            Ok(self.matches(&found).then_some(found))
        } else {
            Ok(None)
        }
    }

    /// Whether a file passes the size, age and extension filters.
    fn matches(&self, f: &Found) -> bool {
        self.larger_than.is_none_or(|n| f.size > n)
            && self.smaller_than.is_none_or(|n| f.size < n)
            && self.older_than.is_none_or(|d| f.age > d)
            && (self.extensions.is_empty()
                || self
                    .extensions
                    .iter()
                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
    }
}

impl Found {
    fn new(path: PathBuf, meta: &Metadata) -> Found {
        // a time in the future, from a clock that was wrong, counts as no time ago
        let age = meta
            .modified()
            .ok()
            .and_then(|t| t.elapsed().ok())
            .unwrap_or_default();
        Found {
            path,
            size: meta.len(),
            age,
            mode: meta.permissions().mode(),
        }
    }
}

/// Whether a file name doesn't start with a dot. Names are bytes on Linux, so this looks at the
/// first byte, which works for names that aren't UTF-8 too.
fn is_visible(name: &OsStr) -> bool {
    name.as_encoded_bytes().first() != Some(&b'.')
}
RS
  cat > src/main.rs <<'RS'
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod clean;
mod cli;
mod show;
mod stats;
mod walk;

use std::cmp::Reverse;
use std::env;
use std::fs::File;
use std::io::{self, BufWriter, Write};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process;
use std::time::{SystemTime, UNIX_EPOCH};

use clap::Parser;

use crate::cli::{Cli, Command, Sort};

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    let mut out = BufWriter::new(io::stdout().lock());
    match run(&cli, &mut out).and_then(|()| out.flush()) {
        Ok(()) => {}
        // whatever reads the output stopped reading, as `head` does once it has its lines
        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
        Err(e) => {
            eprintln!("sweep: {e}");
            process::exit(1);
        }
    }
}

/// Runs the command, and writes what it prints to `out`.
fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
    match &cli.command {
        Command::Find { filter, sort } => {
            let mut found = walk::find(filter, cli.zero_terminated)?;
            match sort {
                Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
            }
            // with -z, each path is written as its bytes and ends with a NUL, for programs to read
            let end = if cli.zero_terminated { b'\0' } else { b'\n' };
            for f in &found {
                if cli.verbose > 0 {
                    write!(
                        out,
                        "{:03o} {:>5} {:>4} ",
                        f.mode & 0o777,
                        show::size(f.size),
                        show::age(f.age)
                    )?;
                }
                if cli.zero_terminated {
                    out.write_all(f.path.as_os_str().as_bytes())?;
                } else {
                    write!(out, "{}", f.path.display())?;
                }
                out.write_all(&[end])?;
            }
        }
        Command::Stats { filter, output } => {
            let found = walk::find(filter, cli.zero_terminated)?;
            match output {
                Some(path) if path != Path::new("-") => {
                    let file = File::create(path).map_err(|e| {
                        io::Error::new(e.kind(), format!("{}: {e}", path.display()))
                    })?;
                    let mut file = BufWriter::new(file);
                    stats::print(&found, &mut file)?;
                    // a BufWriter's drop ignores an error writing out what's left; flush reports it
                    file.flush()?;
                }
                _ => stats::print(&found, out)?,
            }
        }
        Command::Clean {
            filter,
            delete,
            trash_dir,
            dry_run,
            ..
        } => {
            let found = walk::find(filter, cli.zero_terminated)?;
            let trash = if *delete {
                None
            } else {
                // each clean gets a directory of its own in the trash, named for when it ran
                let dir = trash_dir.clone().unwrap_or_else(default_trash);
                let now = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default();
                Some(dir.join(now.as_secs().to_string()))
            };
            let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run, out)?;
            let done = match (*dry_run, &trash) {
                (true, _) => "would clean",
                (false, Some(_)) => "moved",
                (false, None) => "deleted",
            };
            writeln!(out, "{done} {}, {}", show::files(count), show::size(bytes))?;
            if let (false, Some(run)) = (*dry_run, &trash)
                && count > 0
            {
                writeln!(out, "to {}", run.display())?;
            }
        }
    }
    Ok(())
}

/// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
fn default_trash() -> PathBuf {
    env::home_dir()
        .unwrap_or_default()
        .join(".local/share/sweep/trash")
}
RS
  cat > src/cli.rs <<'RS'
//! The command line: sweep's arguments, and how they're parsed.

use std::path::PathBuf;
use std::time::Duration;

use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
pub struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    pub verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    pub quiet: bool,

    /// End each path with a NUL byte instead of a newline, in what sweep prints and reads
    #[arg(short = 'z', long, global = true)]
    pub zero_terminated: bool,

    #[command(subcommand)]
    pub command: Command,
}

#[derive(Debug, Subcommand)]
pub enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,

        /// Write the counts to FILE instead of standard output; - is standard output
        #[arg(short, long, value_name = "FILE")]
        output: Option<PathBuf>,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long, requires = "yes")]
        delete: bool,

        /// Move the files to this directory instead of the trash
        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
        trash_dir: Option<PathBuf>,

        /// Don't ask before deleting: --delete needs it
        #[arg(short, long)]
        yes: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
pub struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    pub paths: Vec<PathBuf>,

    /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
    #[arg(long, value_name = "FILE", conflicts_with = "paths")]
    pub from: Option<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    pub extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    pub hidden: bool,

    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    pub exclude: Vec<String>,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    pub max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    pub older_than: Option<Duration>,

    /// Only files smaller than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    pub smaller_than: Option<u64>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
pub enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let unit: u64 = match unit {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
    };
    n.checked_mul(unit)
        .ok_or_else(|| format!("`{s}` is too large"))
}

/// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
fn parse_age(s: &str) -> Result<Duration, String> {
    let (digits, unit) = split_number(s);
    let n: u64 = digits
        .parse()
        .map_err(|_| format!("`{s}` doesn't start with a number"))?;
    let seconds: u64 = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 60 * 60,
        "d" => 24 * 60 * 60,
        _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
    };
    n.checked_mul(seconds)
        .map(Duration::from_secs)
        .ok_or_else(|| format!("`{s}` is too long"))
}

/// Splits `s` after its leading digits: `5M` into `5` and `M`.
fn split_number(s: &str) -> (&str, &str) {
    let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
    s.split_at(s.len() - unit.len())
}

impl Command {
    /// Which files the command works on: every command has a filter.
    fn filter(&self) -> &Filter {
        match self {
            Command::Find { filter, .. }
            | Command::Stats { filter, .. }
            | Command::Clean { filter, .. } => filter,
        }
    }
}

impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    pub fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        let filter = self.command.filter();
        if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
            && smaller <= larger
        {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                format!(
                    "--smaller-than ({smaller} bytes) has to be larger than --larger-than ({larger} bytes)"
                ),
            ));
        }
        Ok(self)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }

    #[test]
    fn sizes_and_ages() {
        let cli =
            Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                .unwrap();
        let Command::Find { filter, .. } = cli.command else {
            panic!("not find: {:?}", cli.command);
        };
        assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
        assert_eq!(
            filter.older_than,
            Some(Duration::from_secs(7 * 24 * 60 * 60))
        );
        assert_eq!(filter.paths, [PathBuf::from(".")]);
    }

    #[test]
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
}
RS
  cat > src/stats.rs <<'RS'
//! Counting the files that match, by extension.

use std::collections::BTreeMap;
use std::io::{self, Write};

use crate::show;
use crate::walk::Found;

/// Writes to `out` a line for each extension, in order, with how many files have it and their total
/// size, then a line for all of them. Files with no extension count under `-`.
pub fn print(found: &[Found], out: &mut impl Write) -> io::Result<()> {
    let mut by_ext: BTreeMap<String, (usize, u64)> = BTreeMap::new();
    for f in found {
        let ext = match f.path.extension() {
            Some(e) => e.to_string_lossy().into_owned(),
            None => "-".to_string(),
        };
        let (count, bytes) = by_ext.entry(ext).or_default();
        *count += 1;
        *bytes += f.size;
    }
    for (ext, (count, bytes)) in &by_ext {
        writeln!(out, "{ext:<8} {count:>5} {:>6}", show::size(*bytes))?;
    }
    let total: u64 = found.iter().map(|f| f.size).sum();
    writeln!(
        out,
        "{:<8} {:>5} {:>6}",
        "total",
        found.len(),
        show::size(total)
    )
}
RS
}
