# sweep_at N: makes /home/learner/lab/sweep as the module has left it at step N, unless it's already
# there. 1: lesson 1's parser, with --smaller-than and clean's --trash-dir and --yes to do; 2: those
# too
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
}
