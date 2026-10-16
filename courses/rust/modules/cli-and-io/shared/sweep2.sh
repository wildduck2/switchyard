# sweep_at N: makes /home/learner/lab/sweep as the module has left it at step N, unless it's already
# there, for N from 6 on; sweep.sh has the steps before. 6: lesson 3's buffered output, -z and
# --from, with its tasks done; 7: lesson 4's serde, find --json and --rules, with stats --json and
# numbers in rules to do; 8: those too; 9: lesson 5's trash in XDG_DATA_HOME, its process examples
# and find --ignored through git check-ignore, with exec and --pager to do; 10: those too; 11:
# lesson 6's exit statuses, Ctrl-C, colour and progress bar, with exec's statuses and --color to do;
# 12: those too; 13: lesson 7's config file, man pages and completions, with --config and the
# file's color to do; 14: those too. Step 6 is written whole, and each step after it is a diff
# against the step before, applied with git apply
sweep_at() {
  [ -e /home/learner/lab/sweep/Cargo.toml ] && return 0
  mkdir -p /home/learner/lab && cd /home/learner/lab && cargo new -q sweep && cd sweep || return 1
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
  [ "$1" -ge 7 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s6/Cargo.toml b/s7/Cargo.toml
index d65d88e..6691fe9 100644
--- a/s6/Cargo.toml
+++ b/s7/Cargo.toml
@@ -5,4 +5,7 @@ edition = "2024"
 
 [dependencies]
 clap = { version = "4.6.7", features = ["derive"] }
+serde = { version = "1.0.229", features = ["derive"] }
+serde_json = "1.0.154"
+toml = "1.1.8"
 walkdir = "2.5.0"
diff --git a/s7/examples/enums.rs b/s7/examples/enums.rs
new file mode 100644
index 0000000..4a36fdd
--- /dev/null
+++ b/s7/examples/enums.rs
@@ -0,0 +1,108 @@
+//! Serializes the same three events with each of serde's four representations of an enum, and
+//! prints the JSON.
+
+use serde::Serialize;
+
+/// The default: externally tagged, the variant's name around its content.
+#[derive(Serialize)]
+enum External {
+    Moved {
+        from: &'static str,
+        to: &'static str,
+    },
+    Deleted(&'static str),
+    Skipped,
+}
+
+/// Internally tagged: the variant's name in a field, beside the content's own fields.
+#[derive(Serialize)]
+#[serde(tag = "event")]
+enum Internal {
+    Moved {
+        from: &'static str,
+        to: &'static str,
+    },
+    Deleted(&'static str),
+    Skipped,
+}
+
+/// Adjacently tagged: the variant's name in one field, and its content in another.
+#[derive(Serialize)]
+#[serde(tag = "event", content = "data")]
+enum Adjacent {
+    Moved {
+        from: &'static str,
+        to: &'static str,
+    },
+    Deleted(&'static str),
+    Skipped,
+}
+
+/// Untagged: the content alone, with nothing to say which variant it was.
+#[derive(Serialize)]
+#[serde(untagged)]
+enum Untagged {
+    Moved {
+        from: &'static str,
+        to: &'static str,
+    },
+    Deleted(&'static str),
+    Skipped,
+}
+
+fn main() {
+    show(
+        "external",
+        &[
+            External::Moved {
+                from: "a.log",
+                to: "trash/a.log",
+            },
+            External::Deleted("b.log"),
+            External::Skipped,
+        ],
+    );
+    show(
+        "internal",
+        &[
+            Internal::Moved {
+                from: "a.log",
+                to: "trash/a.log",
+            },
+            Internal::Deleted("b.log"),
+            Internal::Skipped,
+        ],
+    );
+    show(
+        "adjacent",
+        &[
+            Adjacent::Moved {
+                from: "a.log",
+                to: "trash/a.log",
+            },
+            Adjacent::Deleted("b.log"),
+            Adjacent::Skipped,
+        ],
+    );
+    show(
+        "untagged",
+        &[
+            Untagged::Moved {
+                from: "a.log",
+                to: "trash/a.log",
+            },
+            Untagged::Deleted("b.log"),
+            Untagged::Skipped,
+        ],
+    );
+}
+
+/// Prints each value as JSON, or the error serde returned for it.
+fn show<T: Serialize>(name: &str, values: &[T]) {
+    for value in values {
+        match serde_json::to_string(value) {
+            Ok(json) => println!("{name:<9} {json}"),
+            Err(e) => println!("{name:<9} error: {e}"),
+        }
+    }
+}
diff --git a/s7/rules.toml b/s7/rules.toml
new file mode 100644
index 0000000..979819a
--- /dev/null
+++ b/s7/rules.toml
@@ -0,0 +1,11 @@
+# rules.toml: what sweep cleans up, as named sets of filters
+
+[rules.old-logs]
+extensions = ["log"]
+older-than = "1d"
+
+[rules.big]
+larger-than = "5M"
+
+[rules.swap-files]
+extensions = ["swp"]
diff --git a/s6/src/cli.rs b/s7/src/cli.rs
index 29b069c..49ea195 100644
--- a/s6/src/cli.rs
+++ b/s7/src/cli.rs
@@ -36,6 +36,10 @@ pub enum Command {
         /// How to order the files
         #[arg(long, value_enum, default_value_t = Sort::Path)]
         sort: Sort,
+
+        /// Print each file as a line of JSON, for programs to read
+        #[arg(long)]
+        json: bool,
     },
     /// Count the files that match, and add up their sizes, by extension
     Stats {
@@ -80,6 +84,10 @@ pub struct Filter {
     #[arg(long, value_name = "FILE", conflicts_with = "paths")]
     pub from: Option<PathBuf>,
 
+    /// Only files that match one of the rules in FILE, a TOML file of named filters
+    #[arg(long, value_name = "FILE")]
+    pub rules: Option<PathBuf>,
+
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
     pub extensions: Vec<String>,
@@ -122,7 +130,7 @@ pub enum Sort {
 
 /// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
 /// `5M`.
-fn parse_size(s: &str) -> Result<u64, String> {
+pub fn parse_size(s: &str) -> Result<u64, String> {
     let (digits, unit) = split_number(s);
     let n: u64 = digits
         .parse()
@@ -139,7 +147,7 @@ fn parse_size(s: &str) -> Result<u64, String> {
 }
 
 /// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
-fn parse_age(s: &str) -> Result<Duration, String> {
+pub fn parse_age(s: &str) -> Result<Duration, String> {
     let (digits, unit) = split_number(s);
     let n: u64 = digits
         .parse()
diff --git a/s7/src/json.rs b/s7/src/json.rs
new file mode 100644
index 0000000..aa7f808
--- /dev/null
+++ b/s7/src/json.rs
@@ -0,0 +1,51 @@
+//! What `--json` prints: sweep's results as types for serde to write as JSON.
+
+use std::os::unix::ffi::OsStrExt;
+use std::path::Path;
+
+use serde::Serialize;
+
+use crate::walk::Found;
+
+/// A file that matched, as `find --json` prints it.
+#[derive(Serialize)]
+pub struct Entry<'a> {
+    path: PathData<'a>,
+    size: u64,
+    /// How long ago it last changed, in seconds.
+    age: u64,
+    /// The permission bits, in octal, like `644`.
+    mode: String,
+    /// The rule it matched, with `--rules`; without, there's no `rule` at all.
+    #[serde(skip_serializing_if = "Option::is_none")]
+    rule: Option<&'a str>,
+}
+
+/// A path: its text when it's UTF-8, and its bytes when it isn't, since a JSON string is text.
+#[derive(Serialize)]
+#[serde(rename_all = "lowercase")]
+enum PathData<'a> {
+    Text(&'a str),
+    Bytes(&'a [u8]),
+}
+
+impl<'a> From<&'a Path> for PathData<'a> {
+    fn from(path: &'a Path) -> Self {
+        match path.to_str() {
+            Some(text) => PathData::Text(text),
+            None => PathData::Bytes(path.as_os_str().as_bytes()),
+        }
+    }
+}
+
+impl<'a> From<&'a Found> for Entry<'a> {
+    fn from(f: &'a Found) -> Self {
+        Entry {
+            path: f.path.as_path().into(),
+            size: f.size,
+            age: f.age.as_secs(),
+            mode: format!("{:03o}", f.mode & 0o777),
+            rule: f.rule.as_deref(),
+        }
+    }
+}
diff --git a/s6/src/main.rs b/s7/src/main.rs
index 5cf9dab..6b83d33 100644
--- a/s6/src/main.rs
+++ b/s7/src/main.rs
@@ -2,6 +2,8 @@
 
 mod clean;
 mod cli;
+mod json;
+mod rules;
 mod show;
 mod stats;
 mod walk;
@@ -18,6 +20,7 @@ use std::time::{SystemTime, UNIX_EPOCH};
 use clap::Parser;
 
 use crate::cli::{Cli, Command, Sort};
+use crate::walk::Found;
 
 fn main() {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
@@ -36,13 +39,16 @@ fn main() {
 /// Runs the command, and writes what it prints to `out`.
 fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
     match &cli.command {
-        Command::Find { filter, sort } => {
+        Command::Find { filter, sort, json } => {
             let mut found = walk::find(filter, cli.zero_terminated)?;
             match sort {
                 Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                 Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                 Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
             }
+            if *json {
+                return print_json(&found, out);
+            }
             // with -z, each path is written as its bytes and ends with a NUL, for programs to read
             let end = if cli.zero_terminated { b'\0' } else { b'\n' };
             for f in &found {
@@ -113,6 +119,16 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
     Ok(())
 }
 
+/// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
+/// at a time.
+fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
+    for f in found {
+        serde_json::to_writer(&mut *out, &json::Entry::from(f))?;
+        out.write_all(b"\n")?;
+    }
+    Ok(())
+}
+
 /// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
 fn default_trash() -> PathBuf {
     env::home_dir()
diff --git a/s7/src/rules.rs b/s7/src/rules.rs
new file mode 100644
index 0000000..65787e0
--- /dev/null
+++ b/s7/src/rules.rs
@@ -0,0 +1,95 @@
+//! Rules: named sets of filters, read from a TOML file with `--rules`.
+
+use std::collections::BTreeMap;
+use std::ffi::OsStr;
+use std::fs;
+use std::io;
+use std::path::Path;
+use std::time::Duration;
+
+use serde::Deserialize;
+
+use crate::cli::{parse_age, parse_size};
+use crate::walk::Found;
+
+/// A rules file: its rules, by name, each in a table of its own, `[rules.NAME]`.
+#[derive(Deserialize)]
+#[serde(deny_unknown_fields)]
+pub struct Rules {
+    #[serde(default)]
+    rules: BTreeMap<String, Rule>,
+}
+
+/// One rule: the filters a file has to pass, written as on the command line.
+#[derive(Deserialize)]
+#[serde(rename_all = "kebab-case", deny_unknown_fields)]
+struct Rule {
+    #[serde(default)]
+    extensions: Vec<String>,
+    larger_than: Option<Size>,
+    smaller_than: Option<Size>,
+    older_than: Option<Age>,
+}
+
+/// A size in bytes, written as for `--larger-than`: `500`, `10K`, `5M`.
+#[derive(Clone, Copy, Deserialize)]
+#[serde(try_from = "String")]
+struct Size(u64);
+
+impl TryFrom<String> for Size {
+    type Error = String;
+
+    fn try_from(s: String) -> Result<Size, String> {
+        parse_size(&s).map(Size)
+    }
+}
+
+/// An age, written as for `--older-than`: `90s`, `30m`, `12h`, `7d`.
+#[derive(Clone, Copy, Deserialize)]
+#[serde(try_from = "String")]
+struct Age(Duration);
+
+impl TryFrom<String> for Age {
+    type Error = String;
+
+    fn try_from(s: String) -> Result<Age, String> {
+        parse_age(&s).map(Age)
+    }
+}
+
+impl Rules {
+    /// Reads a rules file. An error names the file, and a mistake in it says where it is.
+    pub fn load(path: &Path) -> io::Result<Rules> {
+        let text = fs::read_to_string(path)
+            .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", path.display())))?;
+        toml::from_str(&text).map_err(|e| {
+            // toml's message ends with a newline, after the line it points at
+            let message = e.to_string();
+            let message = format!("{}: {}", path.display(), message.trim_end());
+            io::Error::new(io::ErrorKind::InvalidData, message)
+        })
+    }
+
+    /// The name of the first rule a file matches, in the order of their names.
+    pub fn matching(&self, f: &Found) -> Option<&str> {
+        self.rules
+            .iter()
+            .find(|(_, rule)| rule.matches(f))
+            .map(|(name, _)| name.as_str())
+    }
+}
+
+impl Rule {
+    /// Whether a file passes all of the rule's filters. A filter the rule doesn't have lets every
+    /// file through, as on the command line.
+    fn matches(&self, f: &Found) -> bool {
+        self.larger_than.is_none_or(|n| f.size > n.0)
+            && self.smaller_than.is_none_or(|n| f.size < n.0)
+            && self.older_than.is_none_or(|a| f.age > a.0)
+            && (self.extensions.is_empty()
+                || self
+                    .extensions
+                    .iter()
+                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
+    }
+}
diff --git a/s6/src/walk.rs b/s7/src/walk.rs
index ef05fbb..684d467 100644
--- a/s6/src/walk.rs
+++ b/s7/src/walk.rs
@@ -11,6 +11,7 @@ use std::time::Duration;
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
+use crate::rules::Rules;
 
 /// A file that matched, with what the filters found out about it.
 #[derive(Debug)]
@@ -21,16 +22,27 @@ pub struct Found {
     pub age: Duration,
     /// Its mode: the file type and permission bits, like `0o100644`.
     pub mode: u32,
+    /// The name of the rule it matched, with `--rules`.
+    pub rule: Option<String>,
 }
 
 /// Finds the files that match: the ones `--from` lists, or the ones under the filter's paths. With
 /// `zero`, each path in the list ends with a NUL byte instead of a newline. A path it can't read is
 /// reported on standard error, and it goes on.
 pub fn find(filter: &Filter, zero: bool) -> io::Result<Vec<Found>> {
-    match &filter.from {
-        Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' }),
-        None => Ok(walk(filter)),
+    // the rules are read first, so that a mistake in them is reported before a long walk
+    let rules = filter.rules.as_deref().map(Rules::load).transpose()?;
+    let mut found = match &filter.from {
+        Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' })?,
+        None => walk(filter),
+    };
+    if let Some(rules) = rules {
+        found.retain_mut(|f| {
+            f.rule = rules.matching(f).map(String::from);
+            f.rule.is_some()
+        });
     }
+    Ok(found)
 }
 
 /// Walks each of the filter's paths, and returns the files that match.
@@ -136,6 +148,7 @@ impl Found {
             size: meta.len(),
             age,
             mode: meta.permissions().mode(),
+            rule: None,
         }
     }
 }
DIFF
  [ "$1" -ge 8 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s7/src/cli.rs b/s8/src/cli.rs
index 49ea195..9f51f2a 100644
--- a/s7/src/cli.rs
+++ b/s8/src/cli.rs
@@ -49,6 +49,10 @@ pub enum Command {
         /// Write the counts to FILE instead of standard output; - is standard output
         #[arg(short, long, value_name = "FILE")]
         output: Option<PathBuf>,
+
+        /// Print the counts as one JSON object, for programs to read
+        #[arg(long)]
+        json: bool,
     },
     /// Move the files that match to the trash
     Clean {
diff --git a/s7/src/main.rs b/s8/src/main.rs
index 6b83d33..06c2287 100644
--- a/s7/src/main.rs
+++ b/s8/src/main.rs
@@ -69,7 +69,11 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
                 out.write_all(&[end])?;
             }
         }
-        Command::Stats { filter, output } => {
+        Command::Stats {
+            filter,
+            output,
+            json,
+        } => {
             let found = walk::find(filter, cli.zero_terminated)?;
             match output {
                 Some(path) if path != Path::new("-") => {
@@ -77,11 +81,11 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
                         io::Error::new(e.kind(), format!("{}: {e}", path.display()))
                     })?;
                     let mut file = BufWriter::new(file);
-                    stats::print(&found, &mut file)?;
+                    stats::print(&found, *json, &mut file)?;
                     // a BufWriter's drop ignores an error writing out what's left; flush reports it
                     file.flush()?;
                 }
-                _ => stats::print(&found, out)?,
+                _ => stats::print(&found, *json, out)?,
             }
         }
         Command::Clean {
diff --git a/s7/src/rules.rs b/s8/src/rules.rs
index 65787e0..644595e 100644
--- a/s7/src/rules.rs
+++ b/s8/src/rules.rs
@@ -31,29 +31,48 @@ struct Rule {
     older_than: Option<Age>,
 }
 
-/// A size in bytes, written as for `--larger-than`: `500`, `10K`, `5M`.
+/// A value a size or an age can be written as: a number, or a string as on the command line.
+/// Untagged, so serde tries a number first, then a string, and says `expecting` when neither fits.
+#[derive(Deserialize)]
+#[serde(
+    untagged,
+    expecting = "expected a number that's 0 or more, or a string like 5M or 1d"
+)]
+enum Value {
+    Number(u64),
+    Text(String),
+}
+
+/// A size in bytes: a number of bytes, like `5242880`, or a string as for `--larger-than`, like
+/// `"5M"`.
 #[derive(Clone, Copy, Deserialize)]
-#[serde(try_from = "String")]
+#[serde(try_from = "Value")]
 struct Size(u64);
 
-impl TryFrom<String> for Size {
+impl TryFrom<Value> for Size {
     type Error = String;
 
-    fn try_from(s: String) -> Result<Size, String> {
-        parse_size(&s).map(Size)
+    fn try_from(v: Value) -> Result<Size, String> {
+        match v {
+            Value::Number(n) => Ok(Size(n)),
+            Value::Text(s) => parse_size(&s).map(Size),
+        }
     }
 }
 
-/// An age, written as for `--older-than`: `90s`, `30m`, `12h`, `7d`.
+/// An age: a number of seconds, like `86400`, or a string as for `--older-than`, like `"1d"`.
 #[derive(Clone, Copy, Deserialize)]
-#[serde(try_from = "String")]
+#[serde(try_from = "Value")]
 struct Age(Duration);
 
-impl TryFrom<String> for Age {
+impl TryFrom<Value> for Age {
     type Error = String;
 
-    fn try_from(s: String) -> Result<Age, String> {
-        parse_age(&s).map(Age)
+    fn try_from(v: Value) -> Result<Age, String> {
+        match v {
+            Value::Number(n) => Ok(Age(Duration::from_secs(n))),
+            Value::Text(s) => parse_age(&s).map(Age),
+        }
     }
 }
 
diff --git a/s7/src/stats.rs b/s8/src/stats.rs
index 7659e38..4b176ec 100644
--- a/s7/src/stats.rs
+++ b/s8/src/stats.rs
@@ -3,31 +3,65 @@
 use std::collections::BTreeMap;
 use std::io::{self, Write};
 
+use serde::Serialize;
+
 use crate::show;
 use crate::walk::Found;
 
-/// Writes to `out` a line for each extension, in order, with how many files have it and their total
-/// size, then a line for all of them. Files with no extension count under `-`.
-pub fn print(found: &[Found], out: &mut impl Write) -> io::Result<()> {
-    let mut by_ext: BTreeMap<String, (usize, u64)> = BTreeMap::new();
+/// How many files, and their total size in bytes.
+#[derive(Default, Serialize)]
+struct Count {
+    files: usize,
+    bytes: u64,
+}
+
+/// The counts for each extension, and for all the files: what `stats --json` prints.
+#[derive(Serialize)]
+struct Stats {
+    extensions: BTreeMap<String, Count>,
+    total: Count,
+}
+
+/// Counts the files by extension. Files with no extension count under `-`.
+fn count(found: &[Found]) -> Stats {
+    let mut extensions: BTreeMap<String, Count> = BTreeMap::new();
     for f in found {
         let ext = match f.path.extension() {
             Some(e) => e.to_string_lossy().into_owned(),
             None => "-".to_string(),
         };
-        let (count, bytes) = by_ext.entry(ext).or_default();
-        *count += 1;
-        *bytes += f.size;
+        let count = extensions.entry(ext).or_default();
+        count.files += 1;
+        count.bytes += f.size;
+    }
+    let total = Count {
+        files: found.len(),
+        bytes: found.iter().map(|f| f.size).sum(),
+    };
+    Stats { extensions, total }
+}
+
+/// Writes to `out` a line for each extension, in order, with how many files have it and their total
+/// size, then a line for all of them. With `json`, writes the counts as one JSON object instead.
+pub fn print(found: &[Found], json: bool, out: &mut impl Write) -> io::Result<()> {
+    let stats = count(found);
+    if json {
+        serde_json::to_writer(&mut *out, &stats)?;
+        return out.write_all(b"\n");
     }
-    for (ext, (count, bytes)) in &by_ext {
-        writeln!(out, "{ext:<8} {count:>5} {:>6}", show::size(*bytes))?;
+    for (ext, count) in &stats.extensions {
+        writeln!(
+            out,
+            "{ext:<8} {:>5} {:>6}",
+            count.files,
+            show::size(count.bytes)
+        )?;
     }
-    let total: u64 = found.iter().map(|f| f.size).sum();
     writeln!(
         out,
         "{:<8} {:>5} {:>6}",
         "total",
-        found.len(),
-        show::size(total)
+        stats.total.files,
+        show::size(stats.total.bytes)
     )
 }
DIFF
  [ "$1" -ge 9 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s9/examples/env.rs b/s9/examples/env.rs
new file mode 100644
index 0000000..1efa39e
--- /dev/null
+++ b/s9/examples/env.rs
@@ -0,0 +1,18 @@
+//! Reads three environment variables, each with `var` and with `var_os`, then runs `env`, which
+//! prints its environment, with an environment of its own.
+
+use std::env;
+use std::process::Command;
+
+fn main() {
+    for name in ["HOME", "SWEEP_NOPE", "NAME"] {
+        println!("var({name}) = {:?}", env::var(name));
+        println!("var_os({name}) = {:?}", env::var_os(name));
+    }
+    let out = Command::new("env")
+        .env_clear()
+        .env("GREETING", "hello")
+        .output()
+        .expect("env runs");
+    print!("env printed: {}", String::from_utf8_lossy(&out.stdout));
+}
diff --git a/s9/examples/output.rs b/s9/examples/output.rs
new file mode 100644
index 0000000..b41da1b
--- /dev/null
+++ b/s9/examples/output.rs
@@ -0,0 +1,17 @@
+//! Runs `git status --short` in a directory, collecting what it prints, and shows the three parts
+//! of the result.
+
+use std::env;
+use std::process::Command;
+
+fn main() {
+    let dir = env::args().nth(1).unwrap_or_else(|| ".".to_string());
+    let out = Command::new("git")
+        .args(["status", "--short"])
+        .current_dir(&dir)
+        .output()
+        .expect("git runs");
+    println!("status: {}", out.status);
+    println!("stdout: {:?}", String::from_utf8_lossy(&out.stdout));
+    println!("stderr: {:?}", String::from_utf8_lossy(&out.stderr));
+}
diff --git a/s9/examples/run.rs b/s9/examples/run.rs
new file mode 100644
index 0000000..d128236
--- /dev/null
+++ b/s9/examples/run.rs
@@ -0,0 +1,22 @@
+//! Runs a program with its arguments, and says how it ended.
+
+use std::env;
+use std::os::unix::process::ExitStatusExt;
+use std::process::{self, Command};
+
+fn main() {
+    let args: Vec<String> = env::args().skip(1).collect();
+    let Some((program, rest)) = args.split_first() else {
+        eprintln!("usage: run PROGRAM [ARG]...");
+        process::exit(2);
+    };
+    match Command::new(program).args(rest).status() {
+        Ok(status) => println!(
+            "run: {status}; success: {}, code: {:?}, signal: {:?}",
+            status.success(),
+            status.code(),
+            status.signal()
+        ),
+        Err(e) => println!("run: can't run {program}: {e}; kind: {:?}", e.kind()),
+    }
+}
diff --git a/s8/src/cli.rs b/s9/src/cli.rs
index 9f51f2a..36f2f57 100644
--- a/s8/src/cli.rs
+++ b/s9/src/cli.rs
@@ -92,6 +92,10 @@ pub struct Filter {
     #[arg(long, value_name = "FILE")]
     pub rules: Option<PathBuf>,
 
+    /// Only files that git ignores, asking git in each directory searched
+    #[arg(long, conflicts_with = "from")]
+    pub ignored: bool,
+
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
     pub extensions: Vec<String>,
diff --git a/s9/src/git.rs b/s9/src/git.rs
new file mode 100644
index 0000000..d9fe1b3
--- /dev/null
+++ b/s9/src/git.rs
@@ -0,0 +1,82 @@
+//! Asking git which files it ignores, with `git check-ignore`.
+
+use std::collections::HashSet;
+use std::ffi::OsStr;
+use std::io::{self, BufWriter, Write};
+use std::os::unix::ffi::OsStrExt;
+use std::path::{Path, PathBuf};
+use std::process::{Command, Stdio};
+use std::thread;
+
+use crate::walk::Found;
+
+/// The paths of the files that git ignores, of those found under the directories in `roots`. git
+/// is asked once in each directory, about the files under it.
+pub fn ignored(roots: &[PathBuf], found: &[Found]) -> io::Result<HashSet<PathBuf>> {
+    let mut ignored = HashSet::new();
+    for root in roots {
+        // git takes paths relative to the directory it runs in, and answers with them as given
+        let paths: Vec<&Path> = found
+            .iter()
+            .filter_map(|f| f.path.strip_prefix(root).ok())
+            .collect();
+        if paths.is_empty() {
+            continue;
+        }
+        for path in check_ignore(root, &paths)? {
+            ignored.insert(root.join(path));
+        }
+    }
+    Ok(ignored)
+}
+
+/// Runs `git check-ignore` in `dir`, writes it the paths, and returns the ones it says are ignored.
+fn check_ignore(dir: &Path, paths: &[&Path]) -> io::Result<Vec<PathBuf>> {
+    let mut child = Command::new("git")
+        .args(["check-ignore", "--stdin", "-z"])
+        .current_dir(dir)
+        .stdin(Stdio::piped())
+        .stdout(Stdio::piped())
+        .stderr(Stdio::piped())
+        .spawn()
+        .map_err(|e| io::Error::new(e.kind(), format!("can't run git: {e}")))?;
+    let mut stdin = BufWriter::new(child.stdin.take().expect("stdin is piped"));
+    // git answers each path as it reads it, so a thread of its own writes the list while this one
+    // reads the answers: writing it all first fills both pipes, and then each side waits for ever
+    let (written, output) = thread::scope(|s| {
+        let writer = s.spawn(move || -> io::Result<()> {
+            for path in paths {
+                stdin.write_all(path.as_os_str().as_bytes())?;
+                stdin.write_all(b"\0")?;
+            }
+            // when the thread ends, stdin is dropped, which closes the pipe: git sees the end
+            stdin.flush()
+        });
+        let output = child.wait_with_output();
+        let written = writer.join().expect("the thread writing to git panicked");
+        (written, output)
+    });
+    let output = output?;
+    match output.status.code() {
+        // 0: some of the paths are ignored; 1: none of them are
+        Some(0 | 1) => {}
+        _ => {
+            let message = String::from_utf8_lossy(&output.stderr);
+            return Err(io::Error::other(format!(
+                "{}: git check-ignore failed, {}: {}",
+                dir.display(),
+                output.status,
+                message.trim_end()
+            )));
+        }
+    }
+    // checked after git's status: when git stops early, writing to it fails with a broken pipe,
+    // and git's own message says why it stopped
+    written?;
+    Ok(output
+        .stdout
+        .split(|&b| b == b'\0')
+        .filter(|path| !path.is_empty())
+        .map(|path| PathBuf::from(OsStr::from_bytes(path)))
+        .collect())
+}
diff --git a/s8/src/main.rs b/s9/src/main.rs
index 06c2287..63968c9 100644
--- a/s8/src/main.rs
+++ b/s9/src/main.rs
@@ -2,6 +2,7 @@
 
 mod clean;
 mod cli;
+mod git;
 mod json;
 mod rules;
 mod show;
@@ -133,9 +134,12 @@ fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
     Ok(())
 }
 
-/// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
+/// The trash directory when there's no `--trash-dir`: `sweep/trash` in `$XDG_DATA_HOME`, or in
+/// `~/.local/share` when that isn't set, or isn't an absolute path.
 fn default_trash() -> PathBuf {
-    env::home_dir()
-        .unwrap_or_default()
-        .join(".local/share/sweep/trash")
+    let data = env::var_os("XDG_DATA_HOME")
+        .map(PathBuf::from)
+        .filter(|dir| dir.is_absolute())
+        .unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".local/share"));
+    data.join("sweep/trash")
 }
diff --git a/s8/src/walk.rs b/s9/src/walk.rs
index 684d467..d9989be 100644
--- a/s8/src/walk.rs
+++ b/s9/src/walk.rs
@@ -11,6 +11,7 @@ use std::time::Duration;
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
+use crate::git;
 use crate::rules::Rules;
 
 /// A file that matched, with what the filters found out about it.
@@ -36,6 +37,10 @@ pub fn find(filter: &Filter, zero: bool) -> io::Result<Vec<Found>> {
         Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' })?,
         None => walk(filter),
     };
+    if filter.ignored {
+        let ignored = git::ignored(&filter.paths, &found)?;
+        found.retain(|f| ignored.contains(&f.path));
+    }
     if let Some(rules) = rules {
         found.retain_mut(|f| {
             f.rule = rules.matching(f).map(String::from);
DIFF
  [ "$1" -ge 10 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s9/src/cli.rs b/s10/src/cli.rs
index 36f2f57..ad5c71c 100644
--- a/s9/src/cli.rs
+++ b/s10/src/cli.rs
@@ -1,5 +1,6 @@
 //! The command line: sweep's arguments, and how they're parsed.
 
+use std::ffi::OsString;
 use std::path::PathBuf;
 use std::time::Duration;
 
@@ -22,6 +23,10 @@ pub struct Cli {
     #[arg(short = 'z', long, global = true)]
     pub zero_terminated: bool,
 
+    /// Send the output through a pager: $PAGER, or less when that isn't set
+    #[arg(long, global = true)]
+    pub pager: bool,
+
     #[command(subcommand)]
     pub command: Command,
 }
@@ -75,9 +80,18 @@ pub enum Command {
         #[arg(short = 'n', long)]
         dry_run: bool,
     },
+    /// Run a command on the files that match, with their paths after the command's own arguments
+    Exec {
+        #[command(flatten)]
+        filter: Filter,
+
+        /// The command to run, and its arguments, after --
+        #[arg(last = true, required = true, value_name = "COMMAND")]
+        command: Vec<OsString>,
+    },
 }
 
-/// Which files match: the options `find`, `stats` and `clean` share.
+/// Which files match: the options `find`, `stats`, `clean` and `exec` share.
 #[derive(Debug, Args)]
 pub struct Filter {
     /// The directories to search
@@ -184,7 +198,8 @@ impl Command {
         match self {
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
-            | Command::Clean { filter, .. } => filter,
+            | Command::Clean { filter, .. }
+            | Command::Exec { filter, .. } => filter,
         }
     }
 }
diff --git a/s9/src/main.rs b/s10/src/main.rs
index 63968c9..e6ab6b5 100644
--- a/s9/src/main.rs
+++ b/s10/src/main.rs
@@ -11,11 +11,12 @@ mod walk;
 
 use std::cmp::Reverse;
 use std::env;
+use std::ffi::OsString;
 use std::fs::File;
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::path::{Path, PathBuf};
-use std::process;
+use std::process::{self, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
 
 use clap::Parser;
@@ -25,8 +26,13 @@ use crate::walk::Found;
 
 fn main() {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
-    let mut out = BufWriter::new(io::stdout().lock());
-    match run(&cli, &mut out).and_then(|()| out.flush()) {
+    let result = if cli.pager {
+        paged(&cli)
+    } else {
+        let mut out = BufWriter::new(io::stdout().lock());
+        run(&cli, &mut out).and_then(|()| out.flush())
+    };
+    match result {
         Ok(()) => {}
         // whatever reads the output stopped reading, as `head` does once it has its lines
         Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
@@ -37,6 +43,25 @@ fn main() {
     }
 }
 
+/// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
+/// that isn't set, and waits for the pager to quit.
+fn paged(cli: &Cli) -> io::Result<()> {
+    let pager = env::var("PAGER").unwrap_or_default();
+    let mut words = pager.split_whitespace();
+    let program = words.next().unwrap_or("less");
+    let mut child = process::Command::new(program)
+        .args(words)
+        .stdin(Stdio::piped())
+        .spawn()
+        .map_err(|e| io::Error::new(e.kind(), format!("can't run the pager, {program}: {e}")))?;
+    let mut out = BufWriter::new(child.stdin.take().expect("stdin is piped"));
+    let written = run(cli, &mut out).and_then(|()| out.flush());
+    // closing the pipe ends the pager's input; the terminal is the pager's until it quits
+    drop(out);
+    child.wait()?;
+    written
+}
+
 /// Runs the command, and writes what it prints to `out`.
 fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
     match &cli.command {
@@ -120,10 +145,33 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
                 writeln!(out, "to {}", run.display())?;
             }
         }
+        Command::Exec { filter, command } => {
+            let found = walk::find(filter, cli.zero_terminated)?;
+            exec(command, &found)?;
+        }
     }
     Ok(())
 }
 
+/// Runs the command once, with the files' paths after its own arguments; with no files, it isn't
+/// run at all.
+fn exec(command: &[OsString], found: &[Found]) -> io::Result<()> {
+    let (program, args) = command.split_first().expect("clap requires a command");
+    if found.is_empty() {
+        return Ok(());
+    }
+    let status = process::Command::new(program)
+        .args(args)
+        .args(found.iter().map(|f| &f.path))
+        .status()
+        .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", program.display())))?;
+    if status.success() {
+        Ok(())
+    } else {
+        Err(io::Error::other(format!("{}: {status}", program.display())))
+    }
+}
+
 /// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
 /// at a time.
 fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
DIFF
  [ "$1" -ge 11 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s10/Cargo.toml b/s11/Cargo.toml
index 6691fe9..e2861e7 100644
--- a/s10/Cargo.toml
+++ b/s11/Cargo.toml
@@ -4,7 +4,11 @@ version = "0.1.0"
 edition = "2024"
 
 [dependencies]
+anstream = "1.0.0"
+anstyle = "1.0.14"
 clap = { version = "4.6.7", features = ["derive"] }
+ctrlc = "3.5.2"
+indicatif = "0.18.6"
 serde = { version = "1.0.229", features = ["derive"] }
 serde_json = "1.0.154"
 toml = "1.1.8"
diff --git a/s11/examples/exits.rs b/s11/examples/exits.rs
new file mode 100644
index 0000000..5909b3f
--- /dev/null
+++ b/s11/examples/exits.rs
@@ -0,0 +1,18 @@
+//! Ends the way its argument says, with a line in a `BufWriter` that hasn't been written out yet.
+
+use std::env;
+use std::io::{self, BufWriter, Write};
+use std::process::{self, ExitCode};
+
+fn main() -> ExitCode {
+    let how = env::args().nth(1).unwrap_or_default();
+    let mut out = BufWriter::new(io::stdout());
+    writeln!(out, "a line in the buffer").expect("the buffer has room");
+    match how.as_str() {
+        "return" => ExitCode::from(3),
+        "exit" => process::exit(3),
+        "exit-300" => process::exit(300),
+        "panic" => panic!("something went wrong"),
+        _ => ExitCode::SUCCESS,
+    }
+}
diff --git a/s11/examples/result.rs b/s11/examples/result.rs
new file mode 100644
index 0000000..659df30
--- /dev/null
+++ b/s11/examples/result.rs
@@ -0,0 +1,10 @@
+//! `main` returns a `Result`, and the `?` returns the error from it.
+
+use std::fs::File;
+use std::io;
+
+fn main() -> io::Result<()> {
+    File::open("/nope/counts.txt")?;
+    println!("opened it");
+    Ok(())
+}
diff --git a/s11/examples/tty.rs b/s11/examples/tty.rs
new file mode 100644
index 0000000..6ff565f
--- /dev/null
+++ b/s11/examples/tty.rs
@@ -0,0 +1,11 @@
+//! Says whether standard output and standard error are terminals.
+
+use std::io::{self, IsTerminal};
+
+fn main() {
+    println!(
+        "stdout: {}, stderr: {}",
+        io::stdout().is_terminal(),
+        io::stderr().is_terminal()
+    );
+}
diff --git a/s10/src/clean.rs b/s11/src/clean.rs
index 4c182a3..7736ba0 100644
--- a/s10/src/clean.rs
+++ b/s11/src/clean.rs
@@ -4,7 +4,10 @@ use std::fs;
 use std::io::{self, Write};
 use std::path::{Path, PathBuf};
 
+use indicatif::{ProgressBar, ProgressStyle};
+
 use crate::walk::Found;
+use crate::{interrupt, report};
 
 /// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` writes to
 /// `out` what it would do. Returns how many files it cleaned and their total size. A file it can't
@@ -16,7 +19,21 @@ pub fn clean(
     out: &mut impl Write,
 ) -> io::Result<(usize, u64)> {
     let (mut count, mut bytes) = (0, 0);
+    // a dry run writes a line for each file, which the bar would draw over
+    let bar = if dry_run {
+        ProgressBar::hidden()
+    } else {
+        ProgressBar::new(found.len() as u64).with_style(
+            ProgressStyle::with_template("[{bar:40}] {pos}/{len} files")
+                .expect("the template is valid")
+                .progress_chars("#>-"),
+        )
+    };
     for f in found {
+        // Ctrl-C stops the clean between two files, never in the middle of one
+        if interrupt::requested() {
+            break;
+        }
         let done = match trash {
             Some(run) => match destination(run, &f.path) {
                 Ok(to) if dry_run => {
@@ -37,9 +54,12 @@ pub fn clean(
                 count += 1;
                 bytes += f.size;
             }
-            Err(e) => eprintln!("sweep: {}: {e}", f.path.display()),
+            // the message goes where the bar is, and the bar is drawn again below it
+            Err(e) => bar.suspend(|| report::skipped(format!("{}: {e}", f.path.display()))),
         }
+        bar.inc(1);
     }
+    bar.finish_and_clear();
     Ok((count, bytes))
 }
 
diff --git a/s10/src/cli.rs b/s11/src/cli.rs
index ad5c71c..b4ea3c3 100644
--- a/s10/src/cli.rs
+++ b/s11/src/cli.rs
@@ -7,9 +7,18 @@ use std::time::Duration;
 use clap::error::ErrorKind;
 use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};
 
+/// What `--help` says after the options: what sweep's exit status means.
+const EXIT_STATUS: &str = "\
+Exit status:
+  0    sweep did everything it was asked to
+  1    an error stopped sweep
+  2    the command line was wrong
+  3    sweep finished, but skipped files it couldn't read or clean
+  130  Ctrl-C stopped sweep";
+
 /// Find the files that clutter a directory tree, and clean them up.
 #[derive(Debug, Parser)]
-#[command(version, about)]
+#[command(version, about, after_help = EXIT_STATUS)]
 pub struct Cli {
     /// Say more about what's happening; repeat for more
     #[arg(short, long, action = clap::ArgAction::Count, global = true)]
diff --git a/s11/src/interrupt.rs b/s11/src/interrupt.rs
new file mode 100644
index 0000000..96bd1c6
--- /dev/null
+++ b/s11/src/interrupt.rs
@@ -0,0 +1,24 @@
+//! Ctrl-C: the first asks sweep to stop when it next can, and a second stops it at once.
+
+use std::io;
+use std::process;
+use std::sync::atomic::{AtomicBool, Ordering};
+
+/// Whether Ctrl-C has been pressed since `catch`.
+static REQUESTED: AtomicBool = AtomicBool::new(false);
+
+/// From now on, Ctrl-C asks sweep to stop instead of ending it; `requested` says whether it has.
+pub fn catch() -> io::Result<()> {
+    ctrlc::set_handler(|| {
+        // swap returns what the flag was: true when this is the second Ctrl-C
+        if REQUESTED.swap(true, Ordering::Relaxed) {
+            process::exit(crate::INTERRUPTED.into());
+        }
+    })
+    .map_err(io::Error::other)
+}
+
+/// Whether Ctrl-C has asked sweep to stop.
+pub fn requested() -> bool {
+    REQUESTED.load(Ordering::Relaxed)
+}
diff --git a/s10/src/main.rs b/s11/src/main.rs
index e6ab6b5..4c9de62 100644
--- a/s10/src/main.rs
+++ b/s11/src/main.rs
@@ -3,7 +3,9 @@
 mod clean;
 mod cli;
 mod git;
+mod interrupt;
 mod json;
+mod report;
 mod rules;
 mod show;
 mod stats;
@@ -16,7 +18,7 @@ use std::fs::File;
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::path::{Path, PathBuf};
-use std::process::{self, Stdio};
+use std::process::{self, ExitCode, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
 
 use clap::Parser;
@@ -24,28 +26,37 @@ use clap::Parser;
 use crate::cli::{Cli, Command, Sort};
 use crate::walk::Found;
 
-fn main() {
+/// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
+/// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
+const SKIPPED: u8 = 3;
+
+/// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
+/// reports for a program that SIGINT ended.
+const INTERRUPTED: u8 = 130;
+
+fn main() -> ExitCode {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
     let result = if cli.pager {
         paged(&cli)
     } else {
         let mut out = BufWriter::new(io::stdout().lock());
-        run(&cli, &mut out).and_then(|()| out.flush())
+        run(&cli, &mut out).and_then(|code| out.flush().map(|()| code))
     };
     match result {
-        Ok(()) => {}
+        Ok(code) if code == ExitCode::SUCCESS && report::any_skipped() => ExitCode::from(SKIPPED),
+        Ok(code) => code,
         // whatever reads the output stopped reading, as `head` does once it has its lines
-        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
+        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => ExitCode::SUCCESS,
         Err(e) => {
-            eprintln!("sweep: {e}");
-            process::exit(1);
+            report::error(e);
+            ExitCode::FAILURE
         }
     }
 }
 
 /// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
 /// that isn't set, and waits for the pager to quit.
-fn paged(cli: &Cli) -> io::Result<()> {
+fn paged(cli: &Cli) -> io::Result<ExitCode> {
     let pager = env::var("PAGER").unwrap_or_default();
     let mut words = pager.split_whitespace();
     let program = words.next().unwrap_or("less");
@@ -55,15 +66,15 @@ fn paged(cli: &Cli) -> io::Result<()> {
         .spawn()
         .map_err(|e| io::Error::new(e.kind(), format!("can't run the pager, {program}: {e}")))?;
     let mut out = BufWriter::new(child.stdin.take().expect("stdin is piped"));
-    let written = run(cli, &mut out).and_then(|()| out.flush());
+    let written = run(cli, &mut out).and_then(|code| out.flush().map(|()| code));
     // closing the pipe ends the pager's input; the terminal is the pager's until it quits
     drop(out);
     child.wait()?;
     written
 }
 
-/// Runs the command, and writes what it prints to `out`.
-fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
+/// Runs the command, writes what it prints to `out`, and returns sweep's exit status.
+fn run(cli: &Cli, out: &mut impl Write) -> io::Result<ExitCode> {
     match &cli.command {
         Command::Find { filter, sort, json } => {
             let mut found = walk::find(filter, cli.zero_terminated)?;
@@ -73,7 +84,8 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
                 Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
             }
             if *json {
-                return print_json(&found, out);
+                print_json(&found, out)?;
+                return Ok(ExitCode::SUCCESS);
             }
             // with -z, each path is written as its bytes and ends with a NUL, for programs to read
             let end = if cli.zero_terminated { b'\0' } else { b'\n' };
@@ -132,6 +144,8 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
                     .unwrap_or_default();
                 Some(dir.join(now.as_secs().to_string()))
             };
+            // from here on, Ctrl-C lets the file being cleaned finish, and stops the clean there
+            interrupt::catch()?;
             let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run, out)?;
             let done = match (*dry_run, &trash) {
                 (true, _) => "would clean",
@@ -144,13 +158,20 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
             {
                 writeln!(out, "to {}", run.display())?;
             }
+            if interrupt::requested() {
+                // the lines above are in out's buffer: they go first, then the message
+                out.flush()?;
+                let left = found.len() - count;
+                report::error(format!("interrupted, {} not cleaned", show::files(left)));
+                return Ok(ExitCode::from(INTERRUPTED));
+            }
         }
         Command::Exec { filter, command } => {
             let found = walk::find(filter, cli.zero_terminated)?;
             exec(command, &found)?;
         }
     }
-    Ok(())
+    Ok(ExitCode::SUCCESS)
 }
 
 /// Runs the command once, with the files' paths after its own arguments; with no files, it isn't
diff --git a/s11/src/report.rs b/s11/src/report.rs
new file mode 100644
index 0000000..890fd39
--- /dev/null
+++ b/s11/src/report.rs
@@ -0,0 +1,29 @@
+//! Messages for the person running sweep, on standard error.
+
+use std::fmt::Display;
+use std::sync::atomic::{AtomicBool, Ordering};
+
+use anstyle::{AnsiColor, Style};
+
+/// How `sweep:` looks in front of a message: bold and red, like clap's `error:`.
+const PREFIX: Style = AnsiColor::Red.on_default().bold();
+
+/// Whether sweep has skipped a file it couldn't read or clean.
+static SKIPPED: AtomicBool = AtomicBool::new(false);
+
+/// Reports a file that sweep couldn't read or clean, and remembers that it skipped one.
+pub fn skipped(message: impl Display) {
+    SKIPPED.store(true, Ordering::Relaxed);
+    error(message);
+}
+
+/// Whether sweep has skipped any files so far.
+pub fn any_skipped() -> bool {
+    SKIPPED.load(Ordering::Relaxed)
+}
+
+/// Writes a message to standard error, after `sweep:`, which is in colour when standard error is
+/// a terminal that shows colour.
+pub fn error(message: impl Display) {
+    anstream::eprintln!("{PREFIX}sweep:{PREFIX:#} {message}");
+}
diff --git a/s10/src/walk.rs b/s11/src/walk.rs
index d9989be..bdce311 100644
--- a/s10/src/walk.rs
+++ b/s11/src/walk.rs
@@ -11,8 +11,8 @@ use std::time::Duration;
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
-use crate::git;
 use crate::rules::Rules;
+use crate::{git, report};
 
 /// A file that matched, with what the filters found out about it.
 #[derive(Debug)]
@@ -62,7 +62,7 @@ fn walk(filter: &Filter) -> Vec<Found> {
             match entry.and_then(|e| filter.check(&e)) {
                 Ok(Some(f)) => found.push(f),
                 Ok(None) => {}
-                Err(e) => eprintln!("sweep: {e}"),
+                Err(e) => report::skipped(e),
             }
         }
     }
@@ -88,7 +88,7 @@ fn listed(filter: &Filter, list: &Path, end: u8) -> io::Result<Vec<Found>> {
                 }
             }
             Ok(_) => {}
-            Err(e) => eprintln!("sweep: {}: {e}", path.display()),
+            Err(e) => report::skipped(format!("{}: {e}", path.display())),
         }
     }
     Ok(found)
DIFF
  [ "$1" -ge 12 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s11/src/cli.rs b/s12/src/cli.rs
index b4ea3c3..5a17c0a 100644
--- a/s11/src/cli.rs
+++ b/s12/src/cli.rs
@@ -5,7 +5,7 @@ use std::path::PathBuf;
 use std::time::Duration;
 
 use clap::error::ErrorKind;
-use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};
+use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum};
 
 /// What `--help` says after the options: what sweep's exit status means.
 const EXIT_STATUS: &str = "\
@@ -36,6 +36,10 @@ pub struct Cli {
     #[arg(long, global = true)]
     pub pager: bool,
 
+    /// When to colour sweep's messages
+    #[arg(long, global = true, value_enum, value_name = "WHEN", default_value_t = ColorChoice::Auto)]
+    pub color: ColorChoice,
+
     #[command(subcommand)]
     pub command: Command,
 }
diff --git a/s11/src/main.rs b/s12/src/main.rs
index 4c9de62..281e29c 100644
--- a/s11/src/main.rs
+++ b/s12/src/main.rs
@@ -17,6 +17,7 @@ use std::ffi::OsString;
 use std::fs::File;
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
+use std::os::unix::process::ExitStatusExt;
 use std::path::{Path, PathBuf};
 use std::process::{self, ExitCode, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
@@ -36,6 +37,12 @@ const INTERRUPTED: u8 = 130;
 
 fn main() -> ExitCode {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
+    // --color is clap's ColorChoice; anstream's macros read a global ColorChoice of anstream's own
+    anstream::ColorChoice::write_global(match cli.color {
+        clap::ColorChoice::Auto => anstream::ColorChoice::Auto,
+        clap::ColorChoice::Always => anstream::ColorChoice::Always,
+        clap::ColorChoice::Never => anstream::ColorChoice::Never,
+    });
     let result = if cli.pager {
         paged(&cli)
     } else {
@@ -168,29 +175,47 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<ExitCode> {
         }
         Command::Exec { filter, command } => {
             let found = walk::find(filter, cli.zero_terminated)?;
-            exec(command, &found)?;
+            return exec(command, &found);
         }
     }
     Ok(ExitCode::SUCCESS)
 }
 
-/// Runs the command once, with the files' paths after its own arguments; with no files, it isn't
-/// run at all.
-fn exec(command: &[OsString], found: &[Found]) -> io::Result<()> {
+/// Runs the command once, with the files' paths after its own arguments, and returns the exit status
+/// to end with, as `env` does: the command's own, or 128 and the signal's number when a signal ended
+/// it, or 127 when it can't be found, or 126 when it can't be run. With no files, it isn't run at
+/// all. While it runs, Ctrl-C is the command's to handle.
+fn exec(command: &[OsString], found: &[Found]) -> io::Result<ExitCode> {
     let (program, args) = command.split_first().expect("clap requires a command");
     if found.is_empty() {
-        return Ok(());
+        return Ok(ExitCode::SUCCESS);
     }
+    // the terminal sends Ctrl-C to the command too: sweep waits to see what the command does
+    interrupt::catch()?;
     let status = process::Command::new(program)
         .args(args)
         .args(found.iter().map(|f| &f.path))
-        .status()
-        .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", program.display())))?;
-    if status.success() {
-        Ok(())
-    } else {
-        Err(io::Error::other(format!("{}: {status}", program.display())))
+        .status();
+    let status = match status {
+        Ok(status) => status,
+        Err(e) => {
+            report::error(format!("{}: {e}", program.display()));
+            let code = if e.kind() == io::ErrorKind::NotFound {
+                127
+            } else {
+                126
+            };
+            return Ok(ExitCode::from(code));
+        }
+    };
+    if let Some(code) = status.code() {
+        // the command has said what went wrong, if anything did; on Unix, a status is 0 to 255
+        return Ok(ExitCode::from(code as u8));
     }
+    // a signal ended the command, which had no chance to say so
+    report::error(format!("{}: {status}", program.display()));
+    let signal = status.signal().unwrap_or_default();
+    Ok(ExitCode::from(128 + signal as u8))
 }
 
 /// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
DIFF
  [ "$1" -ge 13 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s12/Cargo.toml b/s13/Cargo.toml
index e2861e7..87ecfcb 100644
--- a/s12/Cargo.toml
+++ b/s13/Cargo.toml
@@ -6,8 +6,11 @@ edition = "2024"
 [dependencies]
 anstream = "1.0.0"
 anstyle = "1.0.14"
-clap = { version = "4.6.7", features = ["derive"] }
+clap = { version = "4.6.7", features = ["derive", "env"] }
+clap_complete = "4.6.11"
+clap_mangen = "0.3.3"
 ctrlc = "3.5.2"
+directories = "6.0.0"
 indicatif = "0.18.6"
 serde = { version = "1.0.229", features = ["derive"] }
 serde_json = "1.0.154"
diff --git a/s13/examples/dirs.rs b/s13/examples/dirs.rs
new file mode 100644
index 0000000..042f78e
--- /dev/null
+++ b/s13/examples/dirs.rs
@@ -0,0 +1,16 @@
+//! Prints the directories the `directories` crate gives a program named sweep on this system, and
+//! the user's own directories they're made from.
+
+use directories::{BaseDirs, ProjectDirs};
+
+fn main() {
+    let base = BaseDirs::new().expect("there's a home directory");
+    println!("home:   {}", base.home_dir().display());
+    println!("config: {}", base.config_dir().display());
+    println!("data:   {}", base.data_dir().display());
+    println!("cache:  {}", base.cache_dir().display());
+    let sweep = ProjectDirs::from("", "", "sweep").expect("there's a home directory");
+    println!("sweep's config: {}", sweep.config_dir().display());
+    println!("sweep's data:   {}", sweep.data_dir().display());
+    println!("sweep's cache:  {}", sweep.cache_dir().display());
+}
diff --git a/s12/src/cli.rs b/s13/src/cli.rs
index 5a17c0a..acb6d8f 100644
--- a/s12/src/cli.rs
+++ b/s13/src/cli.rs
@@ -5,7 +5,7 @@ use std::path::PathBuf;
 use std::time::Duration;
 
 use clap::error::ErrorKind;
-use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum};
+use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};
 
 /// What `--help` says after the options: what sweep's exit status means.
 const EXIT_STATUS: &str = "\
@@ -81,7 +81,8 @@ pub enum Command {
         #[arg(long, requires = "yes")]
         delete: bool,
 
-        /// Move the files to this directory instead of the trash
+        /// Move the files to this directory instead of the trash; without it, SWEEP_TRASH_DIR or
+        /// the config file's trash-dir does the same
         #[arg(long, value_name = "DIR", conflicts_with = "delete")]
         trash_dir: Option<PathBuf>,
 
@@ -102,6 +103,17 @@ pub enum Command {
         #[arg(last = true, required = true, value_name = "COMMAND")]
         command: Vec<OsString>,
     },
+    /// Print a script that completes sweep's arguments in SHELL, for SHELL to load
+    Completions {
+        /// The shell to complete in
+        shell: clap_complete::Shell,
+    },
+    /// Write sweep's man pages to DIR: sweep.1, and one for each command
+    Man {
+        /// The directory to write them to, like ~/.cargo/share/man/man1
+        #[arg(value_name = "DIR", value_hint = ValueHint::DirPath)]
+        dir: PathBuf,
+    },
 }
 
 /// Which files match: the options `find`, `stats`, `clean` and `exec` share.
@@ -206,13 +218,14 @@ fn split_number(s: &str) -> (&str, &str) {
 }
 
 impl Command {
-    /// Which files the command works on: every command has a filter.
-    fn filter(&self) -> &Filter {
+    /// Which files the command works on: `completions` and `man` work on none.
+    fn filter(&self) -> Option<&Filter> {
         match self {
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
             | Command::Clean { filter, .. }
-            | Command::Exec { filter, .. } => filter,
+            | Command::Exec { filter, .. } => Some(filter),
+            Command::Completions { .. } | Command::Man { .. } => None,
         }
     }
 }
@@ -227,8 +240,8 @@ impl Cli {
                 "the argument '--quiet' cannot be used with '--verbose'",
             ));
         }
-        let filter = self.command.filter();
-        if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
+        if let Some(filter) = self.command.filter()
+            && let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
             && smaller <= larger
         {
             return Err(Cli::command().error(
diff --git a/s13/src/config.rs b/s13/src/config.rs
new file mode 100644
index 0000000..568377c
--- /dev/null
+++ b/s13/src/config.rs
@@ -0,0 +1,106 @@
+//! The config file: settings for every run, in `config.toml` in sweep's config directory.
+
+use std::env;
+use std::fs;
+use std::io;
+use std::path::PathBuf;
+
+use directories::ProjectDirs;
+use serde::Deserialize;
+
+use crate::cli::Command;
+
+/// What the config file can set. A key it leaves out is sweep's default, and the command line wins
+/// over the file.
+#[derive(Debug, Default, Deserialize)]
+#[serde(default, rename_all = "kebab-case", deny_unknown_fields)]
+pub struct Config {
+    /// Where `clean` moves files, when there's no `--trash-dir` and no `SWEEP_TRASH_DIR`; `~/` in
+    /// front is the home directory
+    trash_dir: Option<PathBuf>,
+    /// Names to skip, as with `-x`, as well as the ones on the command line
+    exclude: Vec<String>,
+}
+
+/// sweep's directories on this system: on Linux, `sweep` in the XDG base directories.
+pub fn dirs() -> Option<ProjectDirs> {
+    ProjectDirs::from("", "", "sweep")
+}
+
+/// Reads the config file, `config.toml` in sweep's config directory. A file that isn't there is an
+/// empty config: sweep works without one.
+pub fn load() -> io::Result<Config> {
+    let Some(dirs) = dirs() else {
+        return Ok(Config::default());
+    };
+    let path = dirs.config_dir().join("config.toml");
+    let text = match fs::read_to_string(&path) {
+        Ok(text) => text,
+        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Config::default()),
+        Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
+    };
+    toml::from_str(&text).map_err(|e| {
+        // toml's message ends with a newline, after the line it points at
+        let message = format!("{}: {}", path.display(), e.to_string().trim_end());
+        io::Error::new(io::ErrorKind::InvalidData, message)
+    })
+}
+
+impl Config {
+    /// Adds the file's settings to the command's: its names to skip to the command line's, and a
+    /// trash directory, when the command line has none, from `SWEEP_TRASH_DIR` or else the file.
+    pub fn apply(self, command: &mut Command) {
+        match command {
+            Command::Clean {
+                filter, trash_dir, ..
+            } => {
+                filter.exclude.extend(self.exclude);
+                if trash_dir.is_none() {
+                    *trash_dir = env::var_os("SWEEP_TRASH_DIR")
+                        .filter(|dir| !dir.is_empty())
+                        .map(PathBuf::from)
+                        .or(self.trash_dir.map(expand_home));
+                }
+            }
+            Command::Find { filter, .. }
+            | Command::Stats { filter, .. }
+            | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
+            Command::Completions { .. } | Command::Man { .. } => {}
+        }
+    }
+}
+
+/// A path from the file with `~` in front of it, which a shell would have expanded: `~/trash` is
+/// `trash` in the home directory.
+fn expand_home(path: PathBuf) -> PathBuf {
+    match path.strip_prefix("~") {
+        Ok(rest) => env::home_dir().unwrap_or_default().join(rest),
+        Err(_) => path,
+    }
+}
+
+#[cfg(test)]
+mod tests {
+    use super::*;
+
+    #[test]
+    fn home_is_expanded() {
+        let home = env::home_dir().unwrap();
+        assert_eq!(expand_home("~/trash".into()), home.join("trash"));
+        assert_eq!(
+            expand_home("/var/trash".into()),
+            PathBuf::from("/var/trash")
+        );
+        // only ~ itself is the home directory, as `~user` is someone else's
+        assert_eq!(
+            expand_home("~user/trash".into()),
+            PathBuf::from("~user/trash")
+        );
+    }
+
+    #[test]
+    fn unknown_keys_are_errors() {
+        let e = toml::from_str::<Config>("trash_dir = \"/var/trash\"").unwrap_err();
+        assert!(e.to_string().contains("unknown field `trash_dir`"), "{e}");
+    }
+}
diff --git a/s12/src/main.rs b/s13/src/main.rs
index 281e29c..a90bffb 100644
--- a/s12/src/main.rs
+++ b/s13/src/main.rs
@@ -2,6 +2,7 @@
 
 mod clean;
 mod cli;
+mod config;
 mod git;
 mod interrupt;
 mod json;
@@ -14,7 +15,7 @@ mod walk;
 use std::cmp::Reverse;
 use std::env;
 use std::ffi::OsString;
-use std::fs::File;
+use std::fs::{self, File};
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::os::unix::process::ExitStatusExt;
@@ -22,7 +23,7 @@ use std::path::{Path, PathBuf};
 use std::process::{self, ExitCode, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
 
-use clap::Parser;
+use clap::{CommandFactory, Parser};
 
 use crate::cli::{Cli, Command, Sort};
 use crate::walk::Found;
@@ -36,13 +37,21 @@ const SKIPPED: u8 = 3;
 const INTERRUPTED: u8 = 130;
 
 fn main() -> ExitCode {
-    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
+    let mut cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
     // --color is clap's ColorChoice; anstream's macros read a global ColorChoice of anstream's own
     anstream::ColorChoice::write_global(match cli.color {
         clap::ColorChoice::Auto => anstream::ColorChoice::Auto,
         clap::ColorChoice::Always => anstream::ColorChoice::Always,
         clap::ColorChoice::Never => anstream::ColorChoice::Never,
     });
+    // the config file fills in what the command line leaves out
+    match config::load() {
+        Ok(config) => config.apply(&mut cli.command),
+        Err(e) => {
+            report::error(e);
+            return ExitCode::FAILURE;
+        }
+    }
     let result = if cli.pager {
         paged(&cli)
     } else {
@@ -177,6 +186,18 @@ fn run(cli: &Cli, out: &mut impl Write) -> io::Result<ExitCode> {
             let found = walk::find(filter, cli.zero_terminated)?;
             return exec(command, &found);
         }
+        Command::Completions { shell } => {
+            // generate panics when it can't write; writing to a Vec can't fail, and write_all
+            // returns an error as every other write here does
+            let mut script = Vec::new();
+            clap_complete::generate(*shell, &mut Cli::command(), "sweep", &mut script);
+            out.write_all(&script)?;
+        }
+        Command::Man { dir } => {
+            fs::create_dir_all(dir)
+                .and_then(|()| clap_mangen::generate_to(Cli::command(), dir))
+                .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", dir.display())))?;
+        }
     }
     Ok(ExitCode::SUCCESS)
 }
@@ -228,12 +249,10 @@ fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
     Ok(())
 }
 
-/// The trash directory when there's no `--trash-dir`: `sweep/trash` in `$XDG_DATA_HOME`, or in
-/// `~/.local/share` when that isn't set, or isn't an absolute path.
+/// The trash directory when there's no `--trash-dir`: `trash` in sweep's data directory, which is
+/// `sweep` in `$XDG_DATA_HOME`, or in `~/.local/share` when that isn't set or isn't absolute.
 fn default_trash() -> PathBuf {
-    let data = env::var_os("XDG_DATA_HOME")
-        .map(PathBuf::from)
-        .filter(|dir| dir.is_absolute())
-        .unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".local/share"));
-    data.join("sweep/trash")
+    config::dirs()
+        .map(|dirs| dirs.data_dir().join("trash"))
+        .unwrap_or_default()
 }
DIFF
  [ "$1" -ge 14 ] || return 0
  git apply -p2 <<'DIFF' || return 1
diff --git a/s13/src/cli.rs b/s14/src/cli.rs
index acb6d8f..6e68515 100644
--- a/s13/src/cli.rs
+++ b/s14/src/cli.rs
@@ -5,7 +5,8 @@ use std::path::PathBuf;
 use std::time::Duration;
 
 use clap::error::ErrorKind;
-use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};
+use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};
+use serde::Deserialize;
 
 /// What `--help` says after the options: what sweep's exit status means.
 const EXIT_STATUS: &str = "\
@@ -36,9 +37,13 @@ pub struct Cli {
     #[arg(long, global = true)]
     pub pager: bool,
 
-    /// When to colour sweep's messages
-    #[arg(long, global = true, value_enum, value_name = "WHEN", default_value_t = ColorChoice::Auto)]
-    pub color: ColorChoice,
+    /// When to colour sweep's messages; without it, the config file's color, or else auto
+    #[arg(long, global = true, value_enum, value_name = "WHEN")]
+    pub color: Option<Color>,
+
+    /// Read the settings from FILE instead of config.toml in sweep's config directory
+    #[arg(long, global = true, value_name = "FILE", env = "SWEEP_CONFIG")]
+    pub config: Option<PathBuf>,
 
     #[command(subcommand)]
     pub command: Command,
@@ -164,6 +169,19 @@ pub struct Filter {
     pub smaller_than: Option<u64>,
 }
 
+/// When to colour sweep's messages: `--color WHEN` on the command line, and `color = "WHEN"` in the
+/// config file.
+#[derive(Clone, Copy, Debug, ValueEnum, Deserialize)]
+#[serde(rename_all = "lowercase")]
+pub enum Color {
+    /// When standard error is a terminal that shows colour
+    Auto,
+    /// Always
+    Always,
+    /// Never
+    Never,
+}
+
 /// The orders `find --sort` can list files in.
 #[derive(Clone, Copy, Debug, ValueEnum)]
 pub enum Sort {
diff --git a/s13/src/config.rs b/s14/src/config.rs
index 568377c..3da3552 100644
--- a/s13/src/config.rs
+++ b/s14/src/config.rs
@@ -3,12 +3,12 @@
 use std::env;
 use std::fs;
 use std::io;
-use std::path::PathBuf;
+use std::path::{Path, PathBuf};
 
 use directories::ProjectDirs;
 use serde::Deserialize;
 
-use crate::cli::Command;
+use crate::cli::{Color, Command};
 
 /// What the config file can set. A key it leaves out is sweep's default, and the command line wins
 /// over the file.
@@ -20,6 +20,8 @@ pub struct Config {
     trash_dir: Option<PathBuf>,
     /// Names to skip, as with `-x`, as well as the ones on the command line
     exclude: Vec<String>,
+    /// When to colour sweep's messages, when there's no `--color`
+    pub color: Option<Color>,
 }
 
 /// sweep's directories on this system: on Linux, `sweep` in the XDG base directories.
@@ -27,16 +29,22 @@ pub fn dirs() -> Option<ProjectDirs> {
     ProjectDirs::from("", "", "sweep")
 }
 
-/// Reads the config file, `config.toml` in sweep's config directory. A file that isn't there is an
-/// empty config: sweep works without one.
-pub fn load() -> io::Result<Config> {
-    let Some(dirs) = dirs() else {
-        return Ok(Config::default());
+/// Reads the config file: `file`, or else `config.toml` in sweep's config directory. The one in the
+/// config directory may be missing, which is an empty config, but a file sweep was told to read has
+/// to be there.
+pub fn load(file: Option<&Path>) -> io::Result<Config> {
+    let (path, required) = match file {
+        Some(file) => (file.to_path_buf(), true),
+        None => match dirs() {
+            Some(dirs) => (dirs.config_dir().join("config.toml"), false),
+            None => return Ok(Config::default()),
+        },
     };
-    let path = dirs.config_dir().join("config.toml");
     let text = match fs::read_to_string(&path) {
         Ok(text) => text,
-        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Config::default()),
+        Err(e) if e.kind() == io::ErrorKind::NotFound && !required => {
+            return Ok(Config::default());
+        }
         Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
     };
     toml::from_str(&text).map_err(|e| {
diff --git a/s13/src/main.rs b/s14/src/main.rs
index a90bffb..af4ef09 100644
--- a/s13/src/main.rs
+++ b/s14/src/main.rs
@@ -25,7 +25,7 @@ use std::time::{SystemTime, UNIX_EPOCH};
 
 use clap::{CommandFactory, Parser};
 
-use crate::cli::{Cli, Command, Sort};
+use crate::cli::{Cli, Color, Command, Sort};
 use crate::walk::Found;
 
 /// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
@@ -38,20 +38,22 @@ const INTERRUPTED: u8 = 130;
 
 fn main() -> ExitCode {
     let mut cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
-    // --color is clap's ColorChoice; anstream's macros read a global ColorChoice of anstream's own
-    anstream::ColorChoice::write_global(match cli.color {
-        clap::ColorChoice::Auto => anstream::ColorChoice::Auto,
-        clap::ColorChoice::Always => anstream::ColorChoice::Always,
-        clap::ColorChoice::Never => anstream::ColorChoice::Never,
-    });
+    // --color, when it's there, decides how a mistake in the config file looks
+    set_color(cli.color.unwrap_or(Color::Auto));
     // the config file fills in what the command line leaves out
-    match config::load() {
-        Ok(config) => config.apply(&mut cli.command),
+    let config = match config::load(cli.config.as_deref()) {
+        Ok(config) => config,
         Err(e) => {
             report::error(e);
             return ExitCode::FAILURE;
         }
+    };
+    if cli.color.is_none()
+        && let Some(color) = config.color
+    {
+        set_color(color);
     }
+    config.apply(&mut cli.command);
     let result = if cli.pager {
         paged(&cli)
     } else {
@@ -70,6 +72,16 @@ fn main() -> ExitCode {
     }
 }
 
+/// Sets when sweep's messages are in colour: anstream's macros, which `report::error` uses, read a
+/// choice that the whole program shares.
+fn set_color(color: Color) {
+    anstream::ColorChoice::write_global(match color {
+        Color::Auto => anstream::ColorChoice::Auto,
+        Color::Always => anstream::ColorChoice::Always,
+        Color::Never => anstream::ColorChoice::Never,
+    });
+}
+
 /// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
 /// that isn't set, and waits for the pager to quit.
 fn paged(cli: &Cli) -> io::Result<ExitCode> {
DIFF
}
