---
id: files-and-paths
title: "Files, paths and directory trees"
summary: "A path on Linux is a string of bytes, not text, and a directory tree has hidden entries, symbolic links, names that aren't UTF-8 and directories nobody can read. This lesson takes paths apart with `Path`, lists a directory with `fs::read_dir`, then gives `sweep` a walk over the tree with walkdir: files picked by size, age and extension from their metadata, errors reported without stopping, and a `clean` that moves files to a trash directory, which fails across file systems until it copies instead."
minutes: 55
objectives:
  - "Take a path apart with `Path`'s methods, and say why a path is an `OsStr`, not a `str`"
  - "List a directory with `fs::read_dir`, and walk a tree with walkdir, skipping whole directories with `filter_entry`"
  - "Read a file's size, modification time and permissions from its `Metadata`"
  - "Report an entry that can't be read on standard error, and carry on"
  - "Split a binary crate into modules, with `pub` on what the other modules use"
  - "Move a file with `fs::rename`, and fall back to a copy when it crosses file systems"
sources:
  - title: "std::path"
    url: https://doc.rust-lang.org/std/path/index.html
  - title: "std::fs"
    url: https://doc.rust-lang.org/std/fs/index.html
  - title: "std::fs::read_dir"
    url: https://doc.rust-lang.org/std/fs/fn.read_dir.html
  - title: "walkdir"
    url: https://docs.rs/walkdir/latest/walkdir/
  - title: "std::fs::Metadata"
    url: https://doc.rust-lang.org/std/fs/struct.Metadata.html
resources:
  - title: "rename(2)"
    url: https://man7.org/linux/man-pages/man2/rename.2.html
    kind: reference
    note: "The system call behind `fs::rename` on Linux: what it does in one step, what it replaces, and the errors it returns, `EXDEV` among them."
  - title: "The Rust Programming Language: Separating Modules into Different Files"
    url: https://doc.rust-lang.org/book/ch07-05-separating-modules-into-different-files.html
    kind: article
    note: "How a `mod` declaration finds its file, which is how `sweep` splits into `cli.rs`, `walk.rs` and the rest."
---

## A tree to clean up

Lesson 1 left `sweep` printing what it parsed. This lesson makes `find` walk the directories it's given and list the files that match, and makes `clean` move them to a trash directory or delete them. It starts from `~/lab/sweep` as lesson 1 left it, with both practice tasks done: `Filter` has `smaller_than`, and `clean` has `--trash-dir` and `--yes`. If you skipped them, their solutions are in lesson 1's practice tasks. The commands use lesson 1's alias. In a new terminal, define it again:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
```

A tool that cleans up needs something to clean up, with the cases that trip such tools up. This script makes one, in `~/lab/mess`. Write it to `~/lab/mess.sh` and run it, then list what it made with `find`:

```console runnable
$ cat /home/learner/lab/mess.sh
# mess.sh: makes ~/lab/mess, a directory tree with clutter in it, for sweep to find
cd ~/lab || exit 1
[ -d mess/locked ] && chmod 755 mess/locked
rm -rf mess && mkdir mess && cd mess || exit 1
mkdir -p app/src app/target/debug/deps logs notes .cache/thumbs locked
printf 'fn main() {}\n' > app/src/main.rs
truncate -s 6M app/target/debug/app
truncate -s 300K app/target/debug/deps/app-3f2a.d
truncate -s 1M logs/build.log
truncate -s 2M logs/test.log
truncate -s 3M logs/run.log
truncate -s 20K .cache/thumbs/a.tmp
echo "buy milk" > notes/todo.txt
cp notes/todo.txt notes/todo.txt~
touch notes/.todo.txt.swp
echo "menu" > "notes/$(printf 'caf\351').txt"
ln -s ../logs notes/logs
echo "old" > locked/old.log
touch -d '10 days ago' logs/build.log app/target/debug/app
touch -d '3 hours ago' logs/test.log
chmod 000 locked
$ sh ~/lab/mess.sh
$ cd ~/lab/mess && find . -printf '%M %8s %TY-%Tm-%Td  %p\n' | sort -k 4
find: './locked': Permission denied
drwxr-xr-x     4096 2026-10-15  .
drwxr-xr-x     4096 2026-10-15  ./.cache
drwxr-xr-x     4096 2026-10-15  ./.cache/thumbs
-rw-r--r--    20480 2026-10-15  ./.cache/thumbs/a.tmp
drwxr-xr-x     4096 2026-10-15  ./app
drwxr-xr-x     4096 2026-10-15  ./app/src
-rw-r--r--       13 2026-10-15  ./app/src/main.rs
drwxr-xr-x     4096 2026-10-15  ./app/target
drwxr-xr-x     4096 2026-10-15  ./app/target/debug
-rw-r--r--  6291456 2026-10-05  ./app/target/debug/app
drwxr-xr-x     4096 2026-10-15  ./app/target/debug/deps
-rw-r--r--   307200 2026-10-15  ./app/target/debug/deps/app-3f2a.d
d---------     4096 2026-10-15  ./locked
drwxr-xr-x     4096 2026-10-15  ./logs
-rw-r--r--  1048576 2026-10-05  ./logs/build.log
-rw-r--r--  3145728 2026-10-15  ./logs/run.log
-rw-r--r--  2097152 2026-10-15  ./logs/test.log
drwxr-xr-x     4096 2026-10-15  ./notes
-rw-r--r--        0 2026-10-15  ./notes/.todo.txt.swp
-rw-r--r--        5 2026-10-15  ./notes/caf�.txt
lrwxrwxrwx        7 2026-10-15  ./notes/logs
-rw-r--r--        9 2026-10-15  ./notes/todo.txt
-rw-r--r--        9 2026-10-15  ./notes/todo.txt~
```

- `truncate -s 6M` makes a file of that size without writing anything: a sparse file, whose size is 6 MiB and which takes almost no disk space. `sweep` reads sizes from a file's metadata, so these count as their full size.
- `app/target` is build output, and `logs` has three logs. `touch -d '10 days ago'` sets the modification time of `build.log` and `app` back ten days, and `test.log` three hours, so `--older-than` has something to find. In the listing, those two show `2026-10-05`, ten days before the day of the run.
- `.cache` and `notes/.todo.txt.swp` start with a dot, so they're hidden: `ls` doesn't show them, and `sweep` skips them unless it's given `--hidden`.
- `todo.txt~` is an editor's backup, and its extension, as you'll see, isn't `txt`.
- `printf 'caf\351'` is `caf` and the byte 0xE9, which lesson 1 passed as an argument. Here it's a file name. It isn't valid UTF-8, and `find` printed it as `caf�.txt`: the terminal showed the replacement character for the byte it couldn't decode.
- `notes/logs` is a symbolic link to `../logs`, the `l` in `lrwxrwxrwx`. Its size, 7, is the length of the target's path. A program that follows it sees the logs twice.
- `chmod 000 locked` takes every permission off `locked`, `d---------`, so nobody but root can list it, and `find` said so on standard error. `old.log` is in there.

`find`'s `-printf` prints `%M`, the type and permissions as `ls -l` writes them, `%8s`, the size in bytes right-aligned in 8 columns, the modification date, then `%p`, the path. `sort -k 4` sorts the lines by the fourth column, the path.

## Paths

A path is a file name, or names joined with `/`, and on Linux, like an argument, it's a string of bytes that can be anything but a zero byte. A `/` separates names, and nothing else in it means anything to the kernel. So Rust has a type for paths that isn't `String`. The `std::path` docs: "This module provides two types, PathBuf and Path (akin to String and str), for working with paths abstractly. These types are thin wrappers around OsString and OsStr respectively". `PathBuf` owns its path and can grow, like `String`, and `Path` is a borrowed slice of one, like `str`.

A file in a package's `examples` directory is a program of its own, with its own `main`, that can use the package's dependencies. `cargo run --example NAME` builds and runs `examples/NAME.rs`, which makes the directory a good place to try something out without touching `src`. This one asks `Path` about a few paths, without looking at the file system:

```console runnable
$ cat examples/paths.rs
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
$ cargo run -q --example paths
"logs/build.log"
  parent Some("logs"), file_name Some("build.log")
  file_stem Some("build"), extension Some("log")
  to_str Some("logs/build.log"), display logs/build.log
"notes/todo.txt~"
  parent Some("notes"), file_name Some("todo.txt~")
  file_stem Some("todo"), extension Some("txt~")
  to_str Some("notes/todo.txt~"), display notes/todo.txt~
".cache"
  parent Some(""), file_name Some(".cache")
  file_stem Some(".cache"), extension None
  to_str Some(".cache"), display .cache
"/home/learner/lab"
  parent Some("/home/learner"), file_name Some("lab")
  file_stem Some("lab"), extension None
  to_str Some("/home/learner/lab"), display /home/learner/lab
"notes/caf\xE9.txt"
  parent Some("notes"), file_name Some("caf\xE9.txt")
  file_stem Some("caf\xE9"), extension Some("txt")
  to_str None, display notes/caf�.txt
join: /home/learner/lab/mess/logs
strip_prefix: Ok("mess/logs")
starts_with: false
with_extension: logs/build.gz
```

- `parent` is everything before the last name, and `file_name` is the last name. For `logs/build.log`, those are `logs` and `build.log`.
- `file_stem` and `extension` split the last name at its last dot. `build.log` has the extension `log`. `todo.txt~` has the extension `txt~`: the extension is whatever follows the last dot, so `sweep find -e txt` won't find the backup.
- `.cache` has no extension, and its stem is the whole name. The docs list that case: the stem is "The entire file name if the file name begins with . and has no other .s within". A dot at the start of a name makes it hidden. It doesn't start an extension.
- The parent of `.cache` is `Some("")`, an empty path, not `None`: a relative name has a parent, which is the empty path in front of it. `None` is for a path that ends in a root, like `/`, or is empty itself.
- `to_str` returns a `&str` if the path is valid UTF-8, and `None` for `caf\xE9.txt`. `Debug`, `{:?}`, writes the byte as `\xE9`, and `display()` writes the replacement character, `�`. The docs warn about `display`: "This may perform lossy conversion, depending on the platform." The path itself is intact: `file_stem` and `extension` worked on its bytes.
- `join` adds names with a `/` between them. `strip_prefix` takes a leading path off, and returns an error if it's not there. `starts_with` is false for `/home/learner/la`, though the string starts with it, because it "Only considers whole path components to match." `la` isn't `lab`.
- `with_extension` returns the path with its extension replaced.

The example builds a path that isn't UTF-8 from bytes, with `OsStr::from_bytes`. That's a method of the `OsStrExt` trait in `std::os::unix::ffi`, which only exists on Unix, where any bytes but zero can be a path. On Windows paths are made of 16-bit units, and a program that wants to build one from raw data uses the Windows trait instead.

## Listing a directory

`fs::read_dir` lists one directory. This example prints each entry's name, with a `/` after directories and an `@` after symbolic links, like `ls -F`:

```console runnable
$ cat examples/ls.rs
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
$ cargo run -q --example ls -- ~/lab/mess
locked/
logs/
app/
notes/
.cache/
$ cargo run -q --example ls -- ~/lab/mess/notes
.todo.txt.swp
logs@
todo.txt
todo.txt~
caf�.txt
$ cargo run -q --example ls -- ~/lab/mess/locked; echo "exit status: $?"
Error: Os { code: 13, kind: PermissionDenied, message: "Permission denied" }
exit status: 1
```

- `read_dir` returns an iterator whose items are `io::Result<DirEntry>`, so reading each entry can fail too, after the directory opened. `entry?` passes such an error up.
- `entry.file_type()` describes the entry itself. `notes/logs` is a symbolic link, so it's marked `@`, not `/`: the link isn't followed. On Linux the type usually comes from the directory listing itself, without asking the file system about each file.
- `entry.file_name()` is an `OsString`, the name without the directory, and `display()` prints it, lossily, as `caf�.txt`.
- `.cache` and `.todo.txt.swp` are there. Hiding names that start with a dot is a convention of `ls` and shells, not of the file system, and `read_dir` returns every entry. Its docs: "Entries for the current and parent directories (typically . and ..) are skipped."
- The order isn't alphabetical: `locked`, `logs`, `app`, `notes`, `.cache` is the order the file system keeps the entries in. "The order in which read_dir returns entries can change between calls. If reproducible ordering is required, the entries should be explicitly sorted."
- `locked` can't be read, so `read_dir` failed, `main` returned the error, and Rust printed it after `Error:` with `{:?}` and exited with status 1. It has the system's error number, 13, which is `EACCES`, its kind and its message. It doesn't have the path: an `io::Error` doesn't know which file it was about. With one directory that's fine. In a walk over thousands, an error without a path says nothing useful.

`read_dir` and a recursive function are enough to walk a tree, and `read_dir`'s docs have one. A walk that's usable needs more: a limit on depth, a way to skip a directory without reading it, symbolic links that aren't followed, or are followed without going round a loop, errors that name their path, and not running out of file descriptors in a deep tree. The walkdir crate has all of it.

## Splitting sweep into modules

`src/main.rs` holds the whole parser, about 200 lines with its tests, and this lesson adds the walk, the clean and a module of helpers. Each goes in a file of its own, as [[modules-and-crates]] did. The parser moves to `src/cli.rs` first. `mv` renames the file, and `diff -u` shows what changed in it:

```console runnable
$ mv src/main.rs src/cli.rs
$ diff -u /var/tmp/main-before.rs src/cli.rs
--- /var/tmp/main-before.rs	2026-10-15 22:17:44.399461005 +0000
+++ src/cli.rs	2026-10-15 22:17:44.400461005 +0000
@@ -1,4 +1,4 @@
-//! sweep: finds the files that clutter a directory tree, and cleans them up.
+//! The command line: sweep's arguments, and how they're parsed.
 
 use std::path::PathBuf;
 use std::time::Duration;
@@ -9,21 +9,21 @@
 /// Find the files that clutter a directory tree, and clean them up.
 #[derive(Debug, Parser)]
 #[command(version, about)]
-struct Cli {
+pub struct Cli {
     /// Say more about what's happening; repeat for more
     #[arg(short, long, action = clap::ArgAction::Count, global = true)]
-    verbose: u8,
+    pub verbose: u8,
 
     /// Print only errors
     #[arg(short, long, global = true, conflicts_with = "verbose")]
-    quiet: bool,
+    pub quiet: bool,
 
     #[command(subcommand)]
-    command: Command,
+    pub command: Command,
 }
 
 #[derive(Debug, Subcommand)]
-enum Command {
+pub enum Command {
     /// List the files that match
     Find {
         #[command(flatten)]
@@ -63,43 +63,43 @@
 
 /// Which files match: the options `find`, `stats` and `clean` share.
 #[derive(Debug, Args)]
-struct Filter {
+pub struct Filter {
     /// The directories to search
     #[arg(default_value = ".")]
-    paths: Vec<PathBuf>,
+    pub paths: Vec<PathBuf>,
 
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
-    extensions: Vec<String>,
+    pub extensions: Vec<String>,
 
     /// Look in hidden files and directories too
     #[arg(long)]
-    hidden: bool,
+    pub hidden: bool,
 
     /// Skip files and directories with this name
     #[arg(short = 'x', long)]
-    exclude: Vec<String>,
+    pub exclude: Vec<String>,
 
     /// How many directories deep to look; 1 is only the paths themselves
     #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
-    max_depth: Option<u32>,
+    pub max_depth: Option<u32>,
 
     /// Only files larger than this, like 500, 10K, 5M or 1G
     #[arg(long, value_name = "SIZE", value_parser = parse_size)]
-    larger_than: Option<u64>,
+    pub larger_than: Option<u64>,
 
     /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
     #[arg(long, value_name = "AGE", value_parser = parse_age)]
-    older_than: Option<Duration>,
+    pub older_than: Option<Duration>,
 
     /// Only files smaller than this, like 500, 10K, 5M or 1G
     #[arg(long, value_name = "SIZE", value_parser = parse_size)]
-    smaller_than: Option<u64>,
+    pub smaller_than: Option<u64>,
 }
 
 /// The orders `find --sort` can list files in.
 #[derive(Clone, Copy, Debug, ValueEnum)]
-enum Sort {
+pub enum Sort {
     /// By path, A to Z
     Path,
     /// Largest first
@@ -164,7 +164,7 @@
 impl Cli {
     /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
     /// commands, so neither command sees both.
-    fn validate(self) -> Result<Cli, clap::Error> {
+    pub fn validate(self) -> Result<Cli, clap::Error> {
         if self.quiet && self.verbose > 0 {
             return Err(Cli::command().error(
                 ErrorKind::ArgumentConflict,
@@ -186,11 +186,6 @@
     }
 }
 
-fn main() {
-    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
-    println!("{cli:#?}");
-}
-
 #[cfg(test)]
 mod tests {
     use super::*;
```

- The first doc comment now describes the module, not the program.
- A module's items are private to it and the modules inside it. `main.rs` is the crate's root and `cli` a module inside it, so `main.rs` can't use what `cli` doesn't make `pub`. `Cli`, `Command`, `Filter` and `Sort` get `pub`, and so do the fields other modules read, and `validate`.
- A struct's fields have their own `pub`, each. An enum's variants, and their fields, are public when the enum is.
- `parse_size`, `parse_age`, `split_number` and `Command::filter` stay private: only `cli.rs` uses them. The tests stay in `cli.rs`, and `use super::*` still reaches everything in it, private or not, because `tests` is a module inside `cli`.
- `main` is gone. Until a new `src/main.rs` declares `mod cli;`, the package doesn't build.

## walkdir

`cargo add` adds walkdir:

```console runnable
$ cargo add walkdir
    Updating crates.io index
      Adding walkdir v2.5.0 to dependencies
    Updating crates.io index
     Locking 3 packages to highest Rust 1.99.0 compatible versions
      Adding same-file v1.0.6
      Adding walkdir v2.5.0
      Adding winapi-util v0.1.11
```

walkdir 2.5.0 brings `same-file`, which tells whether two paths are the same file, for finding loops when it follows symbolic links, and `winapi-util`, which is only built on Windows. The crate's docs: "Several options are exposed to control iteration, such as whether to follow symbolic links (default off), limit the maximum number of simultaneous open file descriptors and the ability to efficiently skip descending into directories."

## Walking the tree

The walk goes in `src/walk.rs`, sizes and ages written for people in `src/show.rs`, and a new `src/main.rs` declares the three modules and runs `find`:

```console runnable
$ cat src/walk.rs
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
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the entries that
    /// aren't hidden, or all of them with `--hidden`.
    fn enters(&self, entry: &DirEntry) -> bool {
        self.hidden || is_visible(entry.file_name())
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
$ cat src/show.rs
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
$ cat src/main.rs
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod cli;
mod show;
mod walk;

use std::cmp::Reverse;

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
        Command::Clean { .. } => todo!("clean"),
    }
}
$ sweep find ~/lab/mess
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
/home/learner/lab/mess/app/src/main.rs
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/app/target/debug/deps/app-3f2a.d
/home/learner/lab/mess/logs/build.log
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
/home/learner/lab/mess/notes/todo.txt~
```

`walk.rs` first:

- `Found` is a file that matched, with what the filters found out about it. `find` returns them all in a `Vec`, so `main` can sort them before it prints anything.
- `WalkDir::new(root)` starts a walk at a path. `max_depth` limits how deep it goes. The path given is depth 0, and its entries are depth 1, so `--max-depth 1` lists the files directly in the path and no deeper. `max_depth` takes and returns the `WalkDir`, a builder, so the `if let` assigns it back.
- `into_iter()` makes the iterator, and `filter_entry(|e| filter.enters(e))` wraps it: an entry `enters` returns `false` for is skipped, and if it's a directory, so is everything in it. walkdir's docs use it for this job, hidden files: "This uses the filter_entry iterator adapter to avoid yielding hidden files and directories efficiently (i.e. without recursing into hidden directories)".
- Each item is a `walkdir::Result<DirEntry>`. `and_then` passes an entry to `check` and an error through, which leaves three cases: a file that matched, an entry that didn't, and an error. An error is printed on standard error, and the loop goes on to the next entry. A tool that stops at the first unreadable directory is no use on a real disk, and one that skips it silently hides that its answer is incomplete.
- `enters` lets in what isn't hidden, or everything with `--hidden`. `is_visible` looks at the name's first byte, with `as_encoded_bytes`, so it doesn't care whether the rest is UTF-8. walkdir's own example converts the name with `to_str`, which gives up on a name that isn't UTF-8.
- `enters`, `check` and `matches` are methods of `Filter`, defined in `walk.rs`. An `impl` block can be in any module of the crate, and its private methods are private to the module the block is in, so `cli.rs` doesn't see them.
- `check` only takes regular files: `entry.file_type()` describes the entry without following symbolic links, as `read_dir`'s did, so a link is neither a file nor a directory to go into. `entry.metadata()` returns the file's metadata, or a walkdir error, which `?` returns as it is.
- `matches` is one `&&` chain, a condition for each filter. `Option::is_none_or` is `true` for `None`, so a filter that wasn't given lets everything through, and for `Some(n)` it's whatever the closure says. The comparisons are strict: `--larger-than 1M` means more than 1 MiB. An extension is compared as an `OsStr` with `OsStr::new(x)`, so a file whose name isn't UTF-8 can still match.
- `Found::new` reads the metadata. `len()` is the size in bytes. `modified()` is the modification time, a `SystemTime`, and `elapsed()` is how long ago that was. `elapsed()` fails if the time is in the future, and so does `modified()` on a platform that doesn't record it, and both become zero with `unwrap_or_default`. `permissions().mode()` comes from the `PermissionsExt` trait, Unix only: the `st_mode` field, file type and permission bits together, like `0o100644`.

`show.rs` has two functions:

- `size` divides by 1024 until the number is below 1024, then writes it with one decimal under 10, `6.0M`, and none above, `300K`, as `ls -lh` does.
- `age` matches the seconds against ranges, `0..60` and so on, which leave out their end, and writes the age in its largest whole unit.

`main.rs` declares the modules with `mod`, and each `mod name;` is the file `src/name.rs`. `use crate::cli::{...}` names the items it uses from the parser. `match &cli.command` matches on a reference, so `filter` and `sort` are references too, and `walk::find` takes a `&Filter`. `find` gets the files, the `match` on `sort` sorts them, and the loop prints one line each: the path, or with `-v`, the permission bits in octal, the size, the age and the path. Sorting by path compares one name at a time. `Reverse(f.size)` flips the order of the sizes, so `sort_by_key` puts the largest first. `stats` and `clean` are still `todo!()`.

`sweep find ~/lab/mess` walks the mess:

- The error came first: it was printed during the walk, and the files after it, sorted. It names the path, `locked`, which walkdir's errors carry and `io::Error`s don't, and its message is the system's, with the number, 13.
- Nine files. The hidden ones aren't there, `notes/logs` isn't followed, and `locked/old.log` couldn't be reached.
- `caf�.txt` is there, printed with `display()`, so lossily.

## The dot that hid everything

`find`'s paths default to `.`, so in the directory to clean, `sweep find` is all it should take:

```console runnable
$ cd ~/lab/mess && sweep find; echo "exit status: $?"
exit status: 0
```

Nothing, and exit status 0: the worst way to fail, because it looks like success. The walk starts with the path itself, at depth 0, and its name is `.`, which starts with a dot. `enters` said it's hidden, and `filter_entry` skipped it and everything in it, which was everything. walkdir's hidden-files example would do the same, given `.`. The paths `sweep` is given are what the user asked for, so `enters` lets them in whatever their names, and only looks at the names below them:

```rust
    /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
    /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`.
    fn enters(&self, entry: &DirEntry) -> bool {
        entry.depth() == 0 || self.hidden || is_visible(entry.file_name())
    }
```

Run again, it finds the nine files:

```console runnable
$ cd ~/lab/mess && sweep find
sweep: IO error for operation on ./locked: Permission denied (os error 13)
./app/src/main.rs
./app/target/debug/app
./app/target/debug/deps/app-3f2a.d
./logs/build.log
./logs/run.log
./logs/test.log
./notes/caf�.txt
./notes/todo.txt
./notes/todo.txt~
```

The paths start with `./`: walkdir builds each path by joining names onto the one it was given, so they're relative to the current directory, as the path given was.

## Errors and output, apart

The error is on standard error, and the files on standard output, so a script that counts files can throw the errors away:

```console runnable
$ sweep find ~/lab/mess 2> /dev/null | wc -l
9
$ sweep find ~/lab/mess 2>&1 > /dev/null
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
```

Nine lines with standard error thrown away, and with standard output thrown away, only the error.

## A name that isn't UTF-8

`-e txt` compares extensions as `OsStr`s, so it found the file whose name isn't UTF-8. But the path it printed isn't that file's:

```console runnable
$ sweep find ~/lab/mess -e txt
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
$ sweep find ~/lab/mess -e txt | grep caf | od -c
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
0000000   /   h   o   m   e   /   l   e   a   r   n   e   r   /   l   a
0000020   b   /   m   e   s   s   /   n   o   t   e   s   /   c   a   f
0000040 357 277 275   .   t   x   t  \n
0000050
$ ls ~/lab/mess/notes | od -c | head -n 2
0000000   c   a   f 351   .   t   x   t  \n   l   o   g   s  \n   t   o
0000020   d   o   .   t   x   t  \n   t   o   d   o   .   t   x   t   ~
```

`od -c` shows each byte, and in octal the ones that aren't printable ASCII. `sweep` printed `357 277 275`, the three bytes of `U+FFFD` in UTF-8, where the name has one byte, `351`, which is 0xE9, as `ls` shows: `ls` writes names as they are when its output isn't a terminal. `display()` does what the docs for `to_string_lossy` say: "Any non-UTF-8 sequences are replaced with U+FFFD REPLACEMENT CHARACTER." For a person reading the output, that's right. For a script that reads `sweep`'s output and passes each line to `rm`, the path names a file that doesn't exist. Lesson 3 adds output that writes the bytes as they are.

## Symbolic links

`notes/logs` points at `../logs`. walkdir doesn't follow links unless it's told to, so `sweep find ~/lab/mess/notes` didn't list the logs:

```console runnable
$ ls -l ~/lab/mess/notes
total 12
-rw-r--r-- 1 learner learner 5 Oct 15 22:17 caf�.txt
lrwxrwxrwx 1 learner learner 7 Oct 15 22:17 logs -> ../logs
-rw-r--r-- 1 learner learner 9 Oct 15 22:17 todo.txt
-rw-r--r-- 1 learner learner 9 Oct 15 22:17 todo.txt~
$ sweep find ~/lab/mess/notes
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
/home/learner/lab/mess/notes/todo.txt~
```

With `follow_links(true)`, walkdir would go into `notes/logs` and list the three logs a second time, under `notes/logs/`, and `clean` would try to move them twice. A link that points to one of its own parents would be a loop. walkdir detects those when it follows links, with `same-file`, and returns an error for them rather than walking forever.

## What the metadata says

`-v` prints the permission bits, the size and the age before each path, and `--hidden` lets in the hidden files:

```console runnable
$ sweep find -v --hidden ~/lab/mess
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
644   20K   1s /home/learner/lab/mess/.cache/thumbs/a.tmp
644    13   1s /home/learner/lab/mess/app/src/main.rs
644  6.0M  10d /home/learner/lab/mess/app/target/debug/app
644  300K   1s /home/learner/lab/mess/app/target/debug/deps/app-3f2a.d
644  1.0M  10d /home/learner/lab/mess/logs/build.log
644  3.0M   1s /home/learner/lab/mess/logs/run.log
644  2.0M   3h /home/learner/lab/mess/logs/test.log
644     0   1s /home/learner/lab/mess/notes/.todo.txt.swp
644     5   1s /home/learner/lab/mess/notes/caf�.txt
644     9   1s /home/learner/lab/mess/notes/todo.txt
644     9   1s /home/learner/lab/mess/notes/todo.txt~
$ stat -c '%a %s %y %n' ~/lab/mess/logs/build.log
644 1048576 2026-10-05 22:17:44.176922797 +0000 /home/learner/lab/mess/logs/build.log
```

- `644` is `rw-r--r--`: `mode & 0o777` dropped the file type bits from `0o100644`, and `{:03o}` printed the rest as three octal digits.
- The sizes are what the metadata says, `meta.len()`: 6 MiB for the sparse `app`, though it takes almost no space on disk.
- The ages are `1s` for what the script just made, `3h` for `test.log` and `10d` for `build.log` and `app`, as `touch -d` set them.
- `.cache/thumbs/a.tmp` and `notes/.todo.txt.swp` are listed now. `locked` is still unreadable.

`stat` reads the same metadata: the permissions, the size in bytes, the modification time, ten days before the run, to the nanosecond, and the path.

## Filters

The filters lesson 1 parsed work now:

```console runnable
$ sweep find ~/lab/mess -e log --larger-than 1M
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
$ sweep find ~/lab/mess --older-than 7d -v
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
644  6.0M  10d /home/learner/lab/mess/app/target/debug/app
644  1.0M  10d /home/learner/lab/mess/logs/build.log
$ sweep find ~/lab/mess --max-depth 2 --hidden
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
/home/learner/lab/mess/logs/build.log
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
/home/learner/lab/mess/notes/.todo.txt.swp
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
/home/learner/lab/mess/notes/todo.txt~
$ sweep find ~/lab/mess --smaller-than 1K --hidden -v --sort age
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
644    13   1s /home/learner/lab/mess/app/src/main.rs
644     5   1s /home/learner/lab/mess/notes/caf�.txt
644     9   1s /home/learner/lab/mess/notes/todo.txt~
644     9   1s /home/learner/lab/mess/notes/todo.txt
644     0   1s /home/learner/lab/mess/notes/.todo.txt.swp
```

- `-e log --larger-than 1M` found `run.log` and `test.log`. `build.log` is exactly 1 MiB, 1048576 bytes, and the comparison is strict.
- `--older-than 7d` found the two files ten days old.
- `--max-depth 2` lists `~/lab/mess`'s entries and theirs, so `logs/build.log` and `notes/.todo.txt.swp`, at depth 2, are there, and `app/src/main.rs` and `.cache/thumbs/a.tmp`, at depth 3, aren't.
- `--smaller-than 1K --sort age` lists the five small files, least recently changed first. They were all made in the same second, so the order depends on finer differences. `main.rs` was written a few milliseconds before the rest. The four in `notes` can have the same time, since the file system here keeps times to the millisecond, and then their ages differ by microseconds: `Found::new` calls `elapsed()` for each file as the walk reaches it, so a file reached later looks older. Those come out in the reverse of the walk's order.

`--sort size` puts the largest first. With the error thrown away, `head` keeps the four largest:

```console runnable
$ sweep find ~/lab/mess -v --sort size 2> /dev/null | head -n 4
644  6.0M  10d /home/learner/lab/mess/app/target/debug/app
644  3.0M   1s /home/learner/lab/mess/logs/run.log
644  2.0M   3h /home/learner/lab/mess/logs/test.log
644  1.0M  10d /home/learner/lab/mess/logs/build.log
```

## Cleaning up

`clean` moves the files that match into a trash directory, `~/.local/share/sweep/trash` unless `--trash-dir` gives another, so a mistake can be undone. With `--delete -y`, it deletes them. With `-n`, it says what it would do. It goes in `src/clean.rs`, and `main.rs` gets its arm:

```console runnable
$ cat src/clean.rs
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

/// Moves a file to `to`, making the directories it needs.
fn move_file(from: &Path, to: &Path) -> io::Result<()> {
    if let Some(dir) = to.parent() {
        fs::create_dir_all(dir)?;
    }
    fs::rename(from, to)
}
$ sed -n '/Command::Clean {/,$p' src/main.rs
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
$ sweep clean -n -e log ~/lab/mess 2> /dev/null
would move /home/learner/lab/mess/logs/run.log to /home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess/logs/run.log
would move /home/learner/lab/mess/logs/test.log to /home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess/logs/test.log
would move /home/learner/lab/mess/logs/build.log to /home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess/logs/build.log
would clean 3 files, 6.0M
```

`clean.rs`:

- `clean` takes the files, where to move them, or `None` to delete them, and whether it's a dry run, and returns the number of files it cleaned and their total size. Like the walk, a file it can't clean is reported on standard error, and the others are still cleaned.
- `destination` is where a file goes: the run's directory, joined with the file's whole absolute path, so the trash shows where each file came from. `fs::canonicalize` makes the path absolute and resolves `..` and symbolic links, by asking the file system. `Path`'s own methods don't, as the `std::path` docs say: "These methods do not resolve .. components or symlinks."
- `strip_prefix("/")` matters. `join` adds a path as `PathBuf::push` does, and `push`'s docs say: "If path is absolute, it replaces the current path." Without it, `run.join(abs)` would be the file's own path, `rename` would move the file onto itself, which succeeds and does nothing, and `clean` would report it moved.
- `move_file` makes the directories the destination needs with `create_dir_all`, which does nothing for those that exist, then renames the file.

`main.rs` gets `mod clean;` and the imports the arm uses:

```rust
use std::cmp::Reverse;
use std::env;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};
```

`show.rs` gets a function that writes a count of files the way people do:

```rust
/// A number of files: `1 file`, `2 files`.
pub fn files(n: usize) -> String {
    if n == 1 {
        "1 file".to_string()
    } else {
        format!("{n} files")
    }
}
```

The arm:

- `trash` is `None` with `--delete`. Otherwise it's a directory for this run inside the trash, named by the time it ran in seconds since 1970, so cleans don't mix, and the newest is last. `SystemTime::now().duration_since(UNIX_EPOCH)` fails only for a clock set before 1970.
- `trash.as_deref()` turns the `Option<PathBuf>` into the `Option<&Path>` that `clean` takes.
- The summary line says what was done, `would clean`, `moved` or `deleted`, then how many files and how much. The `to` line, which names the run's directory, is only printed when files were moved.
- `default_trash` is `~/.local/share/sweep/trash`. `env::home_dir` returns the home directory, from `$HOME` on Linux. `~/.local/share` is where the XDG convention keeps a user's application data. Lesson 7 finds it with a crate instead.

The dry run lists three moves and moves nothing. `clean` doesn't sort, so they're in the walk's order, and each destination is the run's directory, `1792102666`, followed by the file's whole path.

## A move that isn't a rename

The real thing, for the log that's more than a week old:

```console runnable
$ sweep clean -e log --older-than 7d ~/lab/mess
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
sweep: /home/learner/lab/mess/logs/build.log: Invalid cross-device link (os error 18)
moved 0 files, 0
$ find ~/.local/share/sweep
/home/learner/.local/share/sweep
/home/learner/.local/share/sweep/trash
/home/learner/.local/share/sweep/trash/1792102666
/home/learner/.local/share/sweep/trash/1792102666/home
/home/learner/.local/share/sweep/trash/1792102666/home/learner
/home/learner/.local/share/sweep/trash/1792102666/home/learner/lab
/home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess
/home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess/logs
```

`Invalid cross-device link (os error 18)` is `EXDEV`, and nothing was moved. The directories were made, by `create_dir_all`, before `rename` failed, so the trash has an empty path down to `logs`. `rename` changes names in directories, and never moves a file's data, so it only works within one file system. `stat` and `findmnt` show that the trash is on another one:

```console runnable
$ stat -c '%d %n' ~/lab ~/.local/share
91 /home/learner/lab
65025 /home/learner/.local/share
$ findmnt -n -o TARGET,FSTYPE -T ~/lab; findmnt -n -o TARGET,FSTYPE -T ~/.local/share
/ overlay
/home/learner/.local/share ext4
```

- `%d` is the number of the device a file is on: 91 for `~/lab` and 65025 for `~/.local/share`.
- `findmnt -T` finds the mount a path is on. `~/lab` is on `/`, the sandbox's overlay file system, and `~/.local/share` is a file system of its own, mounted there.

`mv` falls back to copying the file and removing the original when it gets `EXDEV`, and `move_file` has to do the same:

```rust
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
```

- `Err(e) if e.kind() == io::ErrorKind::CrossesDevices` is an arm with a guard: it only matches that error kind, which is `EXDEV`. `moved => moved` returns anything else, success or another error, as it is.
- `fs::copy` copies the contents, and its docs say it "will also copy the permission bits of the original file to the destination file", but not its times: the copy's modification time would be now. So the time is read before the copy, and set on the copy after. `File::options().write(true).open(to)` opens the copy without `File::create`'s truncation, which would empty it, and `set_modified` sets the time.
- `remove_file` comes last. If anything before it fails, the original is still there, and the worst case, a failure between the copy and the removal, leaves two copies. Removing first and copying second could lose the file.

The same clean again, and what's in the trash now:

```console runnable
$ sweep clean -e log --older-than 7d ~/lab/mess 2> /dev/null
moved 1 file, 1.0M
to /home/learner/.local/share/sweep/trash/1792102666
$ find ~/.local/share/sweep -type f -printf '%TY-%Tm-%Td %s %p\n'
2026-10-05 1048576 /home/learner/.local/share/sweep/trash/1792102666/home/learner/lab/mess/logs/build.log
$ sweep find ~/lab/mess -e log 2> /dev/null
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
```

- `moved 1 file, 1.0M`, and the run's directory. It has the same name as before, because the runs were in the same second.
- The copy in the trash has the size, 1048576, and the date, 2026-10-05, of the original.
- `build.log` is gone from `~/lab/mess/logs`.

## Deleting

`--delete` needs `--yes`, which lesson 1's practice task made clap check. With both, the hidden `.tmp` and `.swp` files are deleted:

```console runnable
$ sweep clean --hidden -e tmp,swp --delete ~/lab/mess
error: the following required arguments were not provided:
  --yes

Usage: sweep clean --yes --hidden --ext <EXT> --delete <PATHS>...

For more information, try '--help'.
$ sweep clean --hidden -e tmp,swp --delete -y ~/lab/mess 2> /dev/null
deleted 2 files, 20K
$ sweep find --hidden ~/lab/mess 2> /dev/null
/home/learner/lab/mess/app/src/main.rs
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/app/target/debug/deps/app-3f2a.d
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
/home/learner/lab/mess/notes/todo.txt~
```

- Without `--yes`, it's clap's error, and its usage line is built from the arguments given, with the missing one in front.
- `-e tmp,swp` is two extensions, split at the comma. The two files are `a.tmp`, 20K, and the empty `.todo.txt.swp`.
- They're gone from the listing.

## Checked, then used

The walk reads each file's metadata, and the clean acts on the file later. In between, another program can delete it, replace it or change it. The `std::fs` docs call this a race: "This occurs when a program checks a condition (like file existence or permissions) and then uses the result of that check to make a decision, but the condition may have changed between the check and the use." `sweep` can't make the walk and the clean one step. What it can do is make each operation fail safely. A file that disappeared makes `rename` or `remove_file` fail with `NotFound`, which is reported, and the rest go on. `rename` replaces a file that's already at the destination, but each run has its own directory, so only a file cleaned twice in the same second, with the same path, could be replaced. A program that must never replace a file creates it with `File::create_new`, which fails if the file is already there, in one step, as the docs suggest.

## The locked directory

`chmod` gives `locked` its permissions back, and the walk gets into it:

```console runnable
$ chmod 755 ~/lab/mess/locked && sweep find ~/lab/mess -e log
/home/learner/lab/mess/locked/old.log
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
```

No error, and `locked/old.log` is found.

Last, clippy and rustfmt:

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
```

| Module | What it does |
|---|---|
| `cli.rs` | the arguments, and how they're parsed and checked |
| `walk.rs` | the walk, and the filters that pick the files |
| `show.rs` | sizes, ages and counts written for people |
| `clean.rs` | moving files to the trash, or deleting them |
| `main.rs` | the modules, and an arm for each subcommand |

The practice tasks finish `find`'s filters and the third subcommand: `--exclude`, which lesson 1 parsed and nothing uses yet, and `stats`, which is still `todo!()`.
## Check yourself

```quiz
id: dot-root
question: "Before the fix, `sweep find` in `~/lab/mess` printed nothing and exited with status 0. Why?"
options:
  - text: "The walk starts with the path itself, `.`, whose name starts with a dot, so `filter_entry` skipped it and everything under it"
    correct: true
  - text: "`WalkDir::new` doesn't accept relative paths"
    why: "It does: after the fix, the same `.` walked the tree, and printed paths starting with `./`."
  - text: "The `locked` directory stopped the walk"
    why: "An error is printed and the walk goes on, as it did with `~/lab/mess`. And there was no error at all, because the walk never got into the directory."
explain: "The path given is depth 0 of the walk, so `enters` now lets in anything at depth 0, whatever its name, and only applies the hidden rule below it. Printing nothing with status 0 looks like success, which is why it's the worst way to fail."
```

```quiz
id: filter-entry-prunes
question: "Why does `find` skip hidden entries with walkdir's `filter_entry`, rather than `.filter()` on the iterator?"
options:
  - text: "`filter_entry` doesn't go into a directory it skips; `.filter()` would hide `.cache` itself but still walk into it and yield `a.tmp`, which isn't hidden"
    correct: true
  - text: "`.filter()` can't be used on walkdir's iterator"
    why: "It can: the walk is an ordinary `Iterator`. It just filters the items it yields, and the walk underneath still goes everywhere."
  - text: "They do the same thing, and `filter_entry` is only faster"
    why: "It's faster, because it doesn't read what it skips, but the results differ too: a visible file in a hidden directory gets through `.filter()`."
explain: "A file in a hidden directory has a visible name of its own, like `.cache/thumbs/a.tmp`. Only skipping the whole directory keeps it out, and that's also why `--exclude` belongs in `enters`."
```

```quiz
id: lossy-display
question: "`sweep find -e txt` printed `notes/caf�.txt`. What goes wrong if a script passes that line to `rm`?"
options:
  - text: "`display()` replaced the byte 0xE9 with the three bytes of U+FFFD, so the line names a file that doesn't exist"
    correct: true
  - text: "Nothing: the terminal shows `�`, but the bytes are the file's"
    why: "`od -c` showed the bytes `357 277 275` in `sweep`'s output, where `ls` wrote the file's one byte, `351`."
  - text: "`rm` refuses names that aren't UTF-8"
    why: "`rm` takes any bytes, like the kernel. The problem is that it gets the wrong bytes."
explain: "`Path::display` is for people, and is allowed to be lossy. The path itself, an `OsStr`, kept the byte: `-e txt` matched the file because the comparison was on `OsStr`s. Lesson 3 writes paths as raw bytes."
```

```quiz
id: exdev
question: "Moving `build.log` into `~/.local/share/sweep/trash` with `fs::rename` failed with `Invalid cross-device link (os error 18)`. Why?"
options:
  - text: "`~/.local/share` is a different file system from `~/lab`, and `rename` only changes directory entries within one file system"
    correct: true
  - text: "The trash directory didn't exist"
    why: "`create_dir_all` had made it: `find` listed the empty directories after the failed clean."
  - text: "`rename` can't move files between directories"
    why: "It can, within one file system: the directories are just names pointing at the same data. The device numbers, 91 and 65025, show there were two."
explain: "`mv` handles `EXDEV` by copying and removing, and `move_file` does the same: `fs::copy`, then the modification time, which `copy` doesn't keep, then `remove_file`, last, so a failure never loses the file."
```

```quiz
id: join-absolute
question: "`destination` joins the file's absolute path onto the run's directory after `strip_prefix(\"/\")`. What would happen without the `strip_prefix`?"
options:
  - text: "`join` with an absolute path replaces the whole path, so the destination would be the file itself, the rename would succeed and do nothing, and `clean` would report the file moved"
    correct: true
  - text: "The trash would have a `//` in its paths, which Linux ignores"
    why: "`join` doesn't concatenate strings. An absolute argument replaces what it's joined to."
  - text: "`join` would panic on an absolute path"
    why: "It doesn't panic: replacing is its documented behavior for an absolute path."
explain: "`rename` from a file to the same file succeeds without doing anything, so this bug would never show up as an error, only as files that are never cleaned."
```

```quiz
id: symlink-not-followed
question: "`notes/logs` is a symbolic link to `../logs`. Why doesn't `sweep find ~/lab/mess` list the three logs twice?"
options:
  - text: "walkdir doesn't follow symbolic links by default, and `check` only takes entries whose own type is a regular file"
    correct: true
  - text: "walkdir noticed that both paths are the same directory"
    why: "It only checks for loops when it follows links, with `follow_links(true)`. By default it doesn't go into links at all."
  - text: "`sort_by` removed the duplicates"
    why: "Sorting doesn't remove anything, and the duplicates would have different paths, under `notes/logs/`."
explain: "`entry.file_type()` describes the link itself, as `read_dir`'s did, so the link is neither a file to list nor a directory to walk. Following links would list the logs twice, and `clean` would try to move them twice."
```

```quiz
id: strict-larger
question: "`sweep find ~/lab/mess -e log --larger-than 1M` listed `run.log` and `test.log`, and not `build.log`. Why?"
options:
  - text: "`build.log` is exactly 1 MiB, 1048576 bytes, and `--larger-than` keeps only files larger than that"
    correct: true
  - text: "`build.log` is more than seven days old"
    why: "There was no `--older-than` in that command, so age didn't matter."
  - text: "`1M` means a million bytes, and `build.log` is smaller"
    why: "`parse_size` reads `M` as 1024 * 1024, so `1M` is 1048576, the same as `build.log`'s size."
explain: "`matches` uses `f.size > n` and `f.size < n`, so a file at the boundary matches neither `--larger-than` nor `--smaller-than` with that size."
```
## Practice

```task
id: exclude-names
title: Skipping by name
goal: |
  Lesson 1 parsed `-x`/`--exclude NAME` into `Filter`'s `exclude`, and nothing uses it yet. Make the walk skip every file and directory with a name it gives, in `~/lab/sweep`'s `src/walk.rs`:

  - `sweep find -x target` lists nothing from a directory named `target`, at any depth, and no file named `target` either. `-x` can be repeated: `-x target -x notes` skips both names.
  - An excluded directory isn't read at all, so a directory `sweep` can't read is no error once it's excluded.
  - The paths `sweep` is given are never skipped, whatever their names, as with hidden names. `sweep find -x target app/target` lists what's in `app/target`.
  - Hidden entries stay as they are: skipped without `--hidden`, and with `--hidden`, still subject to `--exclude`.

  `cargo test` still passes.
hints:
  - "`enters` decides which entries the walk looks at and goes into, through `filter_entry`. A name refused there keeps the walk out of the whole directory, which a check on each file's name in `matches` can't do."
  - "`entry.file_name()` is an `&OsStr`, and `OsStr::new(x)` makes one from a `String`, so `name != OsStr::new(x)` compares them. `self.exclude.iter().all(...)` is true when no name matches, and also for an empty list."
  - "`&&` binds tighter than `||`: `a || b || c && d` is `a || b || (c && d)`, so the exclude check would only run when `b`, `--hidden`, is false. Parentheses group it the way you mean."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 3
checks:
  - name: "`-x target` skips the directories named `target`, what's in them, and files named `target`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-x; [ -d $F/locked ] && chmod 755 $F/locked; rm -rf $F
      mkdir -p $F/target $F/app/target/debug $F/app/src $F/notes $F/.cache $F/locked
      touch $F/target/a.o $F/app/target/debug/b.o $F/app/src/main.rs $F/notes/target $F/notes/todo.txt $F/.cache/c.o $F/locked/old.o
      chmod 000 $F/locked
      $b find -x target $F 2> /dev/null
    expect: "/var/tmp/sweep-x/app/src/main.rs\n/var/tmp/sweep-x/notes/todo.txt"
    timeout: 180
  - name: "`-x` can be repeated"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-x; [ -d $F/locked ] && chmod 755 $F/locked; rm -rf $F
      mkdir -p $F/target $F/app/target/debug $F/app/src $F/notes $F/.cache $F/locked
      touch $F/target/a.o $F/app/target/debug/b.o $F/app/src/main.rs $F/notes/target $F/notes/todo.txt $F/.cache/c.o $F/locked/old.o
      chmod 000 $F/locked
      $b find -x target -x notes $F 2> /dev/null
    expect: "/var/tmp/sweep-x/app/src/main.rs"
    timeout: 180
  - name: "An excluded directory isn't read at all"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-x; [ -d $F/locked ] && chmod 755 $F/locked; rm -rf $F
      mkdir -p $F/target $F/app/target/debug $F/app/src $F/notes $F/.cache $F/locked
      touch $F/target/a.o $F/app/target/debug/b.o $F/app/src/main.rs $F/notes/target $F/notes/todo.txt $F/.cache/c.o $F/locked/old.o
      chmod 000 $F/locked
      n1=$($b find $F 2>&1 > /dev/null | grep -c 'Permission denied')
      n2=$($b find -x locked $F 2>&1 > /dev/null | grep -c 'Permission denied')
      chmod 755 $F/locked; echo "errors without and with -x locked: $n1 $n2"
    expect: "errors without and with -x locked: 1 0"
    timeout: 180
  - name: "A path that's given is never skipped"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-x; [ -d $F/locked ] && chmod 755 $F/locked; rm -rf $F
      mkdir -p $F/target $F/app/target/debug $F/app/src $F/notes $F/.cache $F/locked
      touch $F/target/a.o $F/app/target/debug/b.o $F/app/src/main.rs $F/notes/target $F/notes/todo.txt $F/.cache/c.o $F/locked/old.o
      chmod 000 $F/locked
      $b find -x target $F/target 2> /dev/null
    expect: "/var/tmp/sweep-x/target/a.o"
    timeout: 180
  - name: "`--hidden` lets hidden entries in, and `--exclude` still applies"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-x; [ -d $F/locked ] && chmod 755 $F/locked; rm -rf $F
      mkdir -p $F/target $F/app/target/debug $F/app/src $F/notes $F/.cache $F/locked
      touch $F/target/a.o $F/app/target/debug/b.o $F/app/src/main.rs $F/notes/target $F/notes/todo.txt $F/.cache/c.o $F/locked/old.o
      chmod 000 $F/locked
      $b find --hidden -x target $F 2> /dev/null
    expect: "/var/tmp/sweep-x/.cache/c.o\n/var/tmp/sweep-x/app/src/main.rs\n/var/tmp/sweep-x/notes/todo.txt"
    timeout: 180
  - name: "`cargo test` passes"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      log=$(cargo test --offline -q --target-dir $T 2>&1) && echo "tests: pass" || printf '%s\n' "$log" | grep -E 'panicked|^error' | head -n 3
    expect: "tests: pass"
    timeout: 240
solution: |
  cd /home/learner/lab/sweep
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
```

```task
id: stats
title: Counting by extension
goal: |
  `sweep stats` is still `todo!()`. Make it count the files that match its filters, by extension, in a new module, `src/stats.rs`:

  - One line for each extension, in order, sorted as strings: the extension, the number of files with it, and their total size as `show::size` writes it, separated by spaces. Files with no extension count under `-`.
  - Then a last line for all of them: `total`, the number of files, and their total size.
  - `stats` takes the same filters as `find`, so `sweep stats -e log --larger-than 1M` counts only the logs larger than 1M. When nothing matches, the only line is `total 0 0`.

  How many spaces go between the columns is up to you: line them up. `cargo test` still passes.
hints:
  - "`std::collections::BTreeMap` keeps its keys in order, so a `BTreeMap<String, (usize, u64)>` from extension to count and size iterates in the order the lines need. `map.entry(key).or_default()` returns a `&mut (usize, u64)` that starts at `(0, 0)`."
  - "`f.path.extension()` is an `Option<&OsStr>`. `to_string_lossy()` turns an `OsStr` into a `Cow<str>`, and `into_owned()` into the `String` the map wants as a key."
  - "A new file needs `mod stats;` in `main.rs`. Inside it, `crate::show` and `crate::walk::Found` name the other modules, and `Found`'s fields are already `pub`."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 3
checks:
  - name: "A line for each extension, in order, then the total"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "- 1 10\nlog 3 4.0K\nmd 1 7\ntmp 1 300\nzip 1 5\ntotal 7 4.3K"
    timeout: 180
  - name: "The filters apply"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats -e log --larger-than 1K $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
      $b stats --hidden -e log $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "log 1 2.0K\ntotal 1 2.0K\nlog 4 4.0K\ntotal 4 4.0K"
    timeout: 180
  - name: "Nothing matched: only the total"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats -e zzz $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "total 0 0"
    timeout: 180
  - name: "`cargo test` passes"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      log=$(cargo test --offline -q --target-dir $T 2>&1) && echo "tests: pass" || printf '%s\n' "$log" | grep -E 'panicked|^error' | head -n 3
    expect: "tests: pass"
    timeout: 240
solution: |
  cd /home/learner/lab/sweep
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
```
