---
id: config-and-distribution
title: "Config and distribution"
summary: "A tool that people use every day needs settings they don't have to type each time, documentation they can read in `man`, and a way to install it. This lesson finds `sweep`'s directories with the `directories` crate, reads a TOML config file from them, lets an environment variable and the command line override it, writes man pages with `clap_mangen` and shell completions with `clap_complete`, installs `sweep` with `cargo install` and sets up `man` and zsh to find what it wrote, and builds a static binary for the musl target that runs on a Linux system without the C library it was built against."
minutes: 60
objectives:
  - "Find a program's config, data and cache directories with the `directories` crate, and say how they follow `XDG_CONFIG_HOME` and `XDG_DATA_HOME` on Linux"
  - "Read an optional TOML config file into a struct with serde, reject unknown keys, and report a mistake with the file's path"
  - "Layer settings so the command line wins over an environment variable, which wins over the config file, and see where clap's `env` fits in"
  - "Generate man pages with `clap_mangen` and shell completions with `clap_complete` from the same clap definition, at run time"
  - "Install a tool with `cargo install --path`, and put its man pages and completions where `man` and zsh look"
  - "Build a statically linked binary for a `-musl` target, and check how it's linked with `file`, `readelf` and `ldd`"
sources:
  - title: "Crate directories"
    url: https://docs.rs/directories/latest/directories/
  - title: "Command Line Applications in Rust: Using config files"
    url: https://rust-cli.github.io/book/in-depth/config-files.html
  - title: "Serde: Container attributes"
    url: https://serde.rs/container-attrs.html
  - title: "Crate toml"
    url: https://docs.rs/toml/latest/toml/
  - title: "Module clap::_derive"
    url: https://docs.rs/clap/latest/clap/_derive/index.html
  - title: "Command Line Applications in Rust: Rendering documentation for your CLI apps"
    url: https://rust-cli.github.io/book/in-depth/docs.html
  - title: "Crate clap_mangen"
    url: https://docs.rs/clap_mangen/latest/clap_mangen/
  - title: "Crate clap_complete"
    url: https://docs.rs/clap_complete/latest/clap_complete/
  - title: "cargo install"
    url: https://doc.rust-lang.org/cargo/commands/cargo-install.html
  - title: "man(1)"
    url: https://man7.org/linux/man-pages/man1/man.1.html
  - title: "manpath(5)"
    url: https://man7.org/linux/man-pages/man5/manpath.5.html
  - title: "Command Line Applications in Rust: Packaging and distributing a Rust tool"
    url: https://rust-cli.github.io/book/tutorial/packaging.html
resources:
  - title: "XDG Base Directory Specification"
    url: https://specifications.freedesktop.org/basedir-spec/latest/
    kind: spec
    note: "Where `XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `XDG_CACHE_HOME` come from, their defaults, and the rule that a relative path in one of them is ignored."
  - title: "Rust platform support"
    url: https://doc.rust-lang.org/rustc/platform-support.html
    kind: reference
    note: "Every target `rustup` can install, `x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl` among them, and the tier each one is in."
  - title: "cargo-dist"
    url: https://opensource.axo.dev/cargo-dist/
    kind: tool
    note: "Builds a tool for several targets in CI, uploads the archives to a release, and writes install scripts, which is the CLI book's binary releases step done for you."
  - title: "zsh: Completion System"
    url: https://zsh.sourceforge.io/Doc/Release/Completion-System.html
    kind: reference
    note: "How `compinit` finds the `_name` files in `fpath` that start with `#compdef`, which is what `sweep completions zsh` writes."
---
## Settings for every run

`sweep` now does what a cleanup tool needs to do, for a script as well as for a person. What's left is what makes a tool pleasant to use every day: settings that you don't have to type on every run, documentation that `man` can show, completions that the shell offers when you press Tab, and a way to install it, so it's a command like any other instead of a `cargo run`. This lesson starts from `~/lab/sweep` as lesson 6 left it, with both practice tasks done: `sweep exec` exits as the command did, and `--color` chooses when messages are coloured. If you skipped them, their solutions are in lesson 6's practice tasks. In a new terminal, define the alias again, make lesson 2's mess again with its script, and go to `~/lab/sweep`, where this lesson's commands run:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ sh ~/lab/mess.sh
$ cd ~/lab/sweep
```

Here's a setting you'd type again and again. The mess has a Rust project in `app`, and its `target` directory is full of build output:

```console runnable
$ sweep find --larger-than 1M ~/lab/mess/app ~/lab/mess/logs
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
$ sweep find --larger-than 1M -x target ~/lab/mess/app ~/lab/mess/logs
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
```

- The first `find` lists the 1M files in `app` and `logs`, and `app/target/debug/app` is one of them. Build output can always be built again, so it's clutter, but it isn't the clutter you're looking for.
- `-x target` leaves out every directory named `target`, and the list is down to the two logs. To get that on every run, you'd type `-x target` on every run.

A config file is where a setting like that goes: a file that the program reads on every run, so the person using it says once what they want. Two questions come first. Where does the file go, and what's in it?

## Where a program keeps its files

Lesson 5 made `sweep`'s trash follow the XDG Base Directory Specification by hand: `XDG_DATA_HOME` when it's set to an absolute path, or else `~/.local/share`. The specification has a variable like that for each kind of file: `XDG_CONFIG_HOME` for settings, which defaults to `~/.config`, and `XDG_CACHE_HOME` for files that can be made again, which defaults to `~/.cache`. Other systems have conventions of their own: macOS keeps them under `~/Library`, and Windows in the folders it calls known folders. The `directories` crate knows all of them. Its docs say it uses "the XDG base directory and the XDG user directory specifications on Linux", "the Known Folder system on Windows", and "the Standard Directories on macOS". Add it, and save this as `examples/dirs.rs`, which prints what it finds on this system:

```console runnable
$ cargo add directories
    Updating crates.io index
      Adding directories v6.0.0 to dependencies
    Updating crates.io index
     Locking 7 packages to highest Rust 1.99.0 compatible versions
      Adding directories v6.0.0
      Adding dirs-sys v0.5.0
      Adding libredox v0.1.25
      Adding option-ext v0.2.0
      Adding redox_users v0.5.3
      Adding thiserror v2.0.21
      Adding thiserror-impl v2.0.21
$ cat examples/dirs.rs
//! Prints the directories the `directories` crate gives a program named sweep on this system, and
//! the user's own directories they're made from.

use directories::{BaseDirs, ProjectDirs};

fn main() {
    let base = BaseDirs::new().expect("there's a home directory");
    println!("home:   {}", base.home_dir().display());
    println!("config: {}", base.config_dir().display());
    println!("data:   {}", base.data_dir().display());
    println!("cache:  {}", base.cache_dir().display());
    let sweep = ProjectDirs::from("", "", "sweep").expect("there's a home directory");
    println!("sweep's config: {}", sweep.config_dir().display());
    println!("sweep's data:   {}", sweep.data_dir().display());
    println!("sweep's cache:  {}", sweep.cache_dir().display());
}
$ cargo run -q --example dirs
home:   /home/learner
config: /home/learner/.config
data:   /home/learner/.local/share
cache:  /home/learner/.cache
sweep's config: /home/learner/.config/sweep
sweep's data:   /home/learner/.local/share/sweep
sweep's cache:  /home/learner/.cache/sweep
$ XDG_CONFIG_HOME=/var/tmp/conf cargo run -q --example dirs | grep config
config: /var/tmp/conf
sweep's config: /var/tmp/conf/sweep
$ XDG_DATA_HOME=data cargo run -q --example dirs | grep data
data:   /home/learner/.local/share
sweep's data:   /home/learner/.local/share/sweep
```

- `cargo add` added `directories` 6.0.0, and `Cargo.lock` got six more crates that it depends on. `dirs-sys` does the work for each system. Some, like `redox_users` and `libredox`, are only for Redox, an operating system written in Rust: `Cargo.lock` lists the dependencies for every system, and `cargo` builds only the ones for the system it builds for.
- `BaseDirs::new()` finds the user's own directories. It returns an `Option`: `None` when there's no home directory to find them from, which is why the example calls `expect`. `home_dir`, `config_dir`, `data_dir` and `cache_dir` each return a `&Path`, and `display()` prints it, as in lesson 2.
- `ProjectDirs::from("", "", "sweep")` takes three names: a qualifier, like `com` in `com.example`, an organization and the program's own name. macOS and Windows use the first two to name the directories, and Linux uses only the last one, so they're empty here. Its `config_dir`, `data_dir` and `cache_dir` are the user's directories with `sweep` at the end: `~/.config/sweep`, `~/.local/share/sweep` and `~/.cache/sweep`.
- With `XDG_CONFIG_HOME=/var/tmp/conf`, the config directories move there: `/var/tmp/conf` and `/var/tmp/conf/sweep`. Someone who keeps their settings in another directory sets the variable once, and every program that follows the convention finds them.
- `XDG_DATA_HOME=data` is a relative path, which the specification says to ignore, and the crate ignored it: the data directories are in `~/.local/share` as before. That's the check that lesson 5's `default_trash` did with `is_absolute`, which `directories` does for each variable.

So `sweep`'s config file goes in `~/.config/sweep`, as `config.toml`: TOML, which you've been writing in every `Cargo.toml`, and which lesson 4's `--rules` file already uses.

## A config file

`src/config.rs` is a new module that finds the file, reads it with serde and `toml`, as lesson 4 read the rules file, and adds its settings to the command line's. `main` loads it after the colour is set, so a mistake in the file is reported as `--color` says, and `default_trash` uses the same `directories` crate for the trash:

```console runnable
$ cat src/config.rs
//! The config file: settings for every run, in `config.toml` in sweep's config directory.

use std::env;
use std::fs;
use std::io;
use std::path::PathBuf;

use directories::ProjectDirs;
use serde::Deserialize;

use crate::cli::Command;

/// What the config file can set. A key it leaves out is sweep's default, and the command line wins
/// over the file.
#[derive(Debug, Default, Deserialize)]
#[serde(default, rename_all = "kebab-case", deny_unknown_fields)]
pub struct Config {
    /// Where `clean` moves files, when there's no `--trash-dir`; `~/` in front is the home
    /// directory
    trash_dir: Option<PathBuf>,
    /// Names to skip, as with `-x`, as well as the ones on the command line
    exclude: Vec<String>,
}

/// sweep's directories on this system: on Linux, `sweep` in the XDG base directories.
pub fn dirs() -> Option<ProjectDirs> {
    ProjectDirs::from("", "", "sweep")
}

/// Reads the config file, `config.toml` in sweep's config directory. A file that isn't there is an
/// empty config: sweep works without one.
pub fn load() -> io::Result<Config> {
    let Some(dirs) = dirs() else {
        return Ok(Config::default());
    };
    let path = dirs.config_dir().join("config.toml");
    let text = match fs::read_to_string(&path) {
        Ok(text) => text,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Config::default()),
        Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
    };
    toml::from_str(&text).map_err(|e| {
        // toml's message ends with a newline, after the line it points at
        let message = format!("{}: {}", path.display(), e.to_string().trim_end());
        io::Error::new(io::ErrorKind::InvalidData, message)
    })
}

impl Config {
    /// Adds the file's settings to the command's: its names to skip to the command line's, and its
    /// trash directory, when the command line has none.
    pub fn apply(self, command: &mut Command) {
        match command {
            Command::Clean {
                filter, trash_dir, ..
            } => {
                filter.exclude.extend(self.exclude);
                if trash_dir.is_none() {
                    *trash_dir = self.trash_dir.map(expand_home);
                }
            }
            Command::Find { filter, .. }
            | Command::Stats { filter, .. }
            | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
        }
    }
}

/// A path from the file with `~` in front of it, which a shell would have expanded: `~/trash` is
/// `trash` in the home directory.
fn expand_home(path: PathBuf) -> PathBuf {
    match path.strip_prefix("~") {
        Ok(rest) => env::home_dir().unwrap_or_default().join(rest),
        Err(_) => path,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn home_is_expanded() {
        let home = env::home_dir().unwrap();
        assert_eq!(expand_home("~/trash".into()), home.join("trash"));
        assert_eq!(
            expand_home("/var/trash".into()),
            PathBuf::from("/var/trash")
        );
        // only ~ itself is the home directory, as `~user` is someone else's
        assert_eq!(
            expand_home("~user/trash".into()),
            PathBuf::from("~user/trash")
        );
    }

    #[test]
    fn unknown_keys_are_errors() {
        let e = toml::from_str::<Config>("trash_dir = \"/var/trash\"").unwrap_err();
        assert!(e.to_string().contains("unknown field `trash_dir`"), "{e}");
    }
}
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-16 00:52:47.293829006 +0000
+++ src/main.rs	2026-10-16 00:52:47.314829006 +0000
@@ -2,6 +2,7 @@
 
 mod clean;
 mod cli;
+mod config;
 mod git;
 mod interrupt;
 mod json;
@@ -36,13 +37,21 @@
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
@@ -228,12 +237,10 @@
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
$ cargo test -q config

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s

$ mkdir -p ~/.config/sweep
$ cat ~/.config/sweep/config.toml
# sweep's settings for every run; the command line wins over them
trash-dir = "~/lab/trash"
exclude = ["target"]
$ sweep find --larger-than 1M ~/lab/mess/app ~/lab/mess/logs
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
$ sweep clean -e log ~/lab/mess/logs
moved 3 files, 6.0M
to /home/learner/lab/trash/1792111968
$ find ~/lab/trash -type f
/home/learner/lab/trash/1792111968/home/learner/lab/mess/logs/run.log
/home/learner/lab/trash/1792111968/home/learner/lab/mess/logs/test.log
/home/learner/lab/trash/1792111968/home/learner/lab/mess/logs/build.log
$ sh ~/lab/mess.sh
$ sed -i 's/trash-dir/trash_dir/' ~/.config/sweep/config.toml
$ sweep find ~/lab/mess/logs; echo $?
sweep: /home/learner/.config/sweep/config.toml: TOML parse error at line 2, column 1
  |
2 | trash_dir = "~/lab/trash"
  | ^^^^^^^^^
unknown field `trash_dir`, expected `trash-dir` or `exclude`
1
$ sed -i 's/trash_dir/trash-dir/' ~/.config/sweep/config.toml
```

- `Config` has two settings: `trash_dir`, where `clean` moves files when there's no `--trash-dir`, and `exclude`, names to skip, as with `-x`. Both are private to the module: only `apply` reads them.
- `#[serde(default)]` lets the file leave any key out. Serde's docs: "When deserializing, any missing fields should be filled in from the struct's implementation of Default." `Config` derives `Default`, so a missing `trash-dir` is `None` and a missing `exclude` is an empty `Vec`. An empty file is a valid config, and so is no file at all.
- `rename_all = "kebab-case"` names the keys as TOML files usually do, with hyphens, like `Cargo.toml`'s `rust-version`: the field `trash_dir` is the key `trash-dir`.
- `deny_unknown_fields` turns a key that `Config` doesn't have into an error. Serde's docs: "Always error during deserialization when encountering unknown fields. When this attribute is not present, by default unknown fields are ignored for self-describing formats like JSON." Without it, a typo in a key is ignored without a word, and the setting just doesn't happen, which is hard to notice.
- `dirs()` wraps `ProjectDirs::from`, so `load` and `main` ask for `sweep`'s directories the same way.
- `load` returns an empty `Config` when there are no directories, or no file: `NotFound` is the only error that it turns into a default. Any other read error, like a file that can't be read, is returned with the file's path in front, the way `sweep` reports every path. A parse error is returned the same way. `toml`'s message ends with a newline, which `trim_end` takes off, so `sweep:`'s message doesn't end in an empty line.
- `apply(self, command)` takes the config by value and adds it to the parsed command line. Every command has a filter, and the file's `exclude` names are added to the filter's, so `-x` on the command line adds to the file's list instead of replacing it. `trash_dir` only fills in a `--trash-dir` that the command line left out: the command line wins.
- `expand_home` turns a `~/` in front of the path into the home directory. On the command line, the shell expands `~` before `sweep` sees it. Nothing expands it in a file: `trash-dir = "~/lab/trash"` is a string with a `~` in it. `strip_prefix("~")` works on whole components, so `~/trash` matches and `~user/trash` doesn't: `~user` is another user's home in a shell, which `expand_home` leaves alone.
- The two tests check `expand_home`, and that a key with an underscore is an error. rustfmt wrapped two `assert_eq!` lines that were too long.
- In `main.rs`, `cli` is now `mut`, since `apply` changes `cli.command`. A config that can't be read is reported with `report::error`, and `sweep` exits with 1, before doing anything else.
- `default_trash` is `trash` in `sweep`'s data directory, with `env` and `is_absolute` gone: `directories` does both.
- `cargo test -q config` runs the tests whose names contain `config`, which is every test in the `config` module: `config::tests::home_is_expanded` and `config::tests::unknown_keys_are_errors`. The other three were filtered out.

The rest of the commands give `sweep` a config. `mkdir -p` makes its directory, and `cat` shows `~/.config/sweep/config.toml`, three lines to save there with your editor:

- The `#` line is a comment, as in any TOML file.
- `trash-dir` uses `~/`, which `expand_home` expands.
- `exclude` is an array of strings, which serde reads into the `Vec<String>`.

Then run the same `find` as before, without `-x`, and a `clean` of the logs:

- `find` left out `app/target` without being asked: the file's `exclude` did it.
- `clean` moved the three logs to `~/lab/trash`, the file's `trash-dir`, into a directory named for the time of the run, as before. `find` on the trash shows that the files kept their whole path under it.
- `sh ~/lab/mess.sh` makes the mess again, with the logs back.

The last three commands make a typo in the file: `sed -i` changes `trash-dir` to `trash_dir` in place. Then `find`, which doesn't even use the trash directory, fails:

- The message has the file's path, then `toml`'s report: the line and column, the line itself with the key underlined, and serde's `unknown field` message, which lists the keys that `Config` does have.
- The exit status is 1. Every command reads the whole file first, so a mistake in it stops every command, until it's fixed. That's on purpose: a `sweep clean` that ignored a broken `trash-dir` would put the files somewhere the person didn't expect.
- The second `sed` puts the hyphen back.

The CLI book's chapter on config files suggests a crate that does all of this in one call: "The easiest crate to use for this is confy." It finds the directory, and reads and writes the file through serde. But the book adds: "This is incredibly easy to use for which you of course surrender configurability." `sweep` needs a few things it doesn't do: an error for a missing directory that's different from a missing file, a message with the path, and the `~` in `trash-dir`.

## An environment variable

A config file is for settings that hold on every run. An environment variable is for settings that hold for a while: in one terminal, for one script, or for one command, with the variable in front of it. clap can read an option from a variable when it isn't on the command line, with `env` in the option's `#[arg]`. Its derive reference says it "needs env feature enabled", so add the feature, and give `--trash-dir` a variable, `SWEEP_TRASH_DIR`:

```console runnable
$ cargo add clap -F env
    Updating crates.io index
      Adding clap v4.6.7 to dependencies
             Features:
             + color
             + derive
             + env
             + error-context
             + help
             + std
             + suggestions
             + usage
             - cargo
             - debug
             - deprecated
             - string
             - unicode
             - unstable-derive-ui-tests
             - unstable-doc
             - unstable-ext
             - unstable-markdown
             - unstable-styles
             - unstable-v5
             - wrap_help
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-16 00:52:49.117829006 +0000
+++ src/cli.rs	2026-10-16 00:52:49.129829006 +0000
@@ -82,7 +82,12 @@
         delete: bool,
 
         /// Move the files to this directory instead of the trash
-        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
+        #[arg(
+            long,
+            value_name = "DIR",
+            conflicts_with = "delete",
+            env = "SWEEP_TRASH_DIR"
+        )]
         trash_dir: Option<PathBuf>,
 
         /// Don't ask before deleting: --delete needs it
$ sweep clean -h | grep -A 1 -e --trash-dir
      --trash-dir <DIR>      Move the files to this directory instead of the trash [env: SWEEP_TRASH_DIR=]
  -y, --yes                  Don't ask before deleting: --delete needs it
$ SWEEP_TRASH_DIR=~/lab/trash2 sweep clean -e log ~/lab/mess/logs
moved 3 files, 6.0M
to /home/learner/lab/trash2/1792111970
$ sh ~/lab/mess.sh
$ SWEEP_TRASH_DIR=~/lab/trash2 sweep clean --delete -y -e log ~/lab/mess/logs; echo $?
error: the argument '--delete' cannot be used with '--trash-dir <DIR>'

Usage: sweep clean --delete --yes --ext <EXT> <PATHS>...

For more information, try '--help'.
2
```

- `cargo add clap -F env` added the `env` feature to the `clap` that's already in `Cargo.toml`. The list shows every feature of `clap`: `+` for the ones that are on, `-` for the rest.
- The `#[arg]` has four parts now, and rustfmt put one on each line, since the line was too long.
- `clean -h` shows the variable after the option's help: `[env: SWEEP_TRASH_DIR=]`. When the variable is set, the value appears after the `=`.
- With `SWEEP_TRASH_DIR=~/lab/trash2` in front of the command, the logs went to `trash2`: the variable won over the config file's `trash-dir`, because `apply` only fills in an option that's empty, and clap had filled it in from the variable. The shell expanded the `~`, as it does after the `=` of an assignment.

The last command shows the problem. With the variable set, `clean --delete -y` fails, with exit status 2: `error: the argument '--delete' cannot be used with '--trash-dir <DIR>'`. Lesson 1's `conflicts_with = "delete"` says that `--trash-dir` and `--delete` don't go together, and clap counts a value from the environment as if it had been typed. Someone who sets `SWEEP_TRASH_DIR` in their `.zshrc` could never use `--delete` again, without unsetting it first.

## Layers

So the variable is better read by `sweep` itself, in `apply`, where it can be the setting it's meant to be: a default that `--trash-dir` and `--delete` both win over. The `env` goes from the `#[arg]`, and the option's help says where else a trash directory can come from, since clap no longer knows. The `env` feature stays on, for the first practice task:

```console runnable
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-16 00:52:50.896829007 +0000
+++ src/cli.rs	2026-10-16 00:52:50.900829007 +0000
@@ -81,13 +81,9 @@
         #[arg(long, requires = "yes")]
         delete: bool,
 
-        /// Move the files to this directory instead of the trash
-        #[arg(
-            long,
-            value_name = "DIR",
-            conflicts_with = "delete",
-            env = "SWEEP_TRASH_DIR"
-        )]
+        /// Move the files to this directory instead of the trash; without it, SWEEP_TRASH_DIR or
+        /// the config file's trash-dir does the same
+        #[arg(long, value_name = "DIR", conflicts_with = "delete")]
         trash_dir: Option<PathBuf>,
 
         /// Don't ask before deleting: --delete needs it
$ diff -u /var/tmp/config-before.rs src/config.rs
--- /var/tmp/config-before.rs	2026-10-16 00:52:50.896829007 +0000
+++ src/config.rs	2026-10-16 00:52:50.910829007 +0000
@@ -15,8 +15,8 @@
 #[derive(Debug, Default, Deserialize)]
 #[serde(default, rename_all = "kebab-case", deny_unknown_fields)]
 pub struct Config {
-    /// Where `clean` moves files, when there's no `--trash-dir`; `~/` in front is the home
-    /// directory
+    /// Where `clean` moves files, when there's no `--trash-dir` and no `SWEEP_TRASH_DIR`; `~/` in
+    /// front is the home directory
     trash_dir: Option<PathBuf>,
     /// Names to skip, as with `-x`, as well as the ones on the command line
     exclude: Vec<String>,
@@ -47,8 +47,8 @@
 }
 
 impl Config {
-    /// Adds the file's settings to the command's: its names to skip to the command line's, and its
-    /// trash directory, when the command line has none.
+    /// Adds the file's settings to the command's: its names to skip to the command line's, and a
+    /// trash directory, when the command line has none, from `SWEEP_TRASH_DIR` or else the file.
     pub fn apply(self, command: &mut Command) {
         match command {
             Command::Clean {
@@ -56,7 +56,10 @@
             } => {
                 filter.exclude.extend(self.exclude);
                 if trash_dir.is_none() {
-                    *trash_dir = self.trash_dir.map(expand_home);
+                    *trash_dir = env::var_os("SWEEP_TRASH_DIR")
+                        .filter(|dir| !dir.is_empty())
+                        .map(PathBuf::from)
+                        .or(self.trash_dir.map(expand_home));
                 }
             }
             Command::Find { filter, .. }
$ sh ~/lab/mess.sh; mv ~/.config/sweep/config.toml ~/lab/config.toml
$ sweep clean -e log ~/lab/mess/logs | tail -n 1
to /home/learner/.local/share/sweep/trash/1792111971
$ sh ~/lab/mess.sh; mv ~/lab/config.toml ~/.config/sweep/config.toml
$ sweep clean -e log ~/lab/mess/logs | tail -n 1
to /home/learner/lab/trash/1792111971
$ sh ~/lab/mess.sh
$ SWEEP_TRASH_DIR=~/lab/trash2 sweep clean -e log ~/lab/mess/logs | tail -n 1
to /home/learner/lab/trash2/1792111971
$ sh ~/lab/mess.sh
$ SWEEP_TRASH_DIR=~/lab/trash2 sweep clean --trash-dir ~/lab/trash3 -e log ~/lab/mess/logs | tail -n 1
to /home/learner/lab/trash3/1792111971
$ sh ~/lab/mess.sh
$ SWEEP_TRASH_DIR=~/lab/trash2 sweep clean --delete -y -e log ~/lab/mess/logs
deleted 3 files, 6.0M
$ sh ~/lab/mess.sh
```

- `--trash-dir`'s help names the variable and the file's key. clap shows a doc comment's text in `-h` and `--help`, so this is what a person reading the help sees.
- `apply` fills in an empty `trash_dir` from `SWEEP_TRASH_DIR` first, and then from the file. `env::var_os` returns an `OsString`, since a path can be any bytes. `filter(|dir| !dir.is_empty())` treats an empty variable like one that isn't set, as the XDG variables are treated, so `SWEEP_TRASH_DIR=` in front of a command switches it off for that command. `or` takes the file's directory only when there's no variable.
- `tail -n 1` keeps the last line of `clean`'s output, `to` and the directory.

The five runs are the four layers, from the bottom up, and the conflict that's gone:

1. With the config file moved out of the way, there's no setting anywhere, and the trash is `sweep`'s data directory, `~/.local/share/sweep/trash`.
2. With the file back, its `trash-dir` wins over the default: `~/lab/trash`.
3. `SWEEP_TRASH_DIR` wins over the file: `trash2`.
4. `--trash-dir` wins over the variable: `trash3`.
5. With the variable set, `--delete -y` deletes the three files, with no conflict. `apply` filled in `trash_dir` from the variable, as it does for every `clean`, after clap had checked the command line, and `main` ignores `trash_dir` when there's `--delete`, as it always has.

The command line wins over the environment, which wins over the config file, which wins over the program's defaults. Most tools that have all four work in that order: the closer a setting is to the command being run, the more it says about what the person wants now.

## Man pages

`--help` is for a quick reminder. A man page is the manual that Unix systems have had from the start, which `man` shows, and searches. The CLI book: "Both can be automatically generated when using clap, via clap_mangen crate." `clap_mangen` turns the same `Command` that clap parses with into a man page, written in roff, the typesetting language that `man` formats. Add it, and a `man` command that writes `sweep`'s pages to a directory:

```console runnable
$ cargo add clap_mangen
    Updating crates.io index
      Adding clap_mangen v0.3.3 to dependencies
             Features:
             - debug
             - env
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
      Adding clap_mangen v0.3.3
      Adding roff v1.1.1
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-16 00:52:52.190829008 +0000
+++ src/cli.rs	2026-10-16 00:52:52.400829008 +0000
@@ -5,7 +5,7 @@
 use std::time::Duration;
 
 use clap::error::ErrorKind;
-use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum};
+use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};
 
 /// What `--help` says after the options: what sweep's exit status means.
 const EXIT_STATUS: &str = "\
@@ -103,6 +103,12 @@
         #[arg(last = true, required = true, value_name = "COMMAND")]
         command: Vec<OsString>,
     },
+    /// Write sweep's man pages to DIR: sweep.1, and one for each command
+    Man {
+        /// The directory to write them to, like ~/.cargo/share/man/man1
+        #[arg(value_name = "DIR", value_hint = ValueHint::DirPath)]
+        dir: PathBuf,
+    },
 }
 
 /// Which files match: the options `find`, `stats`, `clean` and `exec` share.
@@ -207,13 +213,14 @@
 }
 
 impl Command {
-    /// Which files the command works on: every command has a filter.
-    fn filter(&self) -> &Filter {
+    /// Which files the command works on: `man` works on none.
+    fn filter(&self) -> Option<&Filter> {
         match self {
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
             | Command::Clean { filter, .. }
-            | Command::Exec { filter, .. } => filter,
+            | Command::Exec { filter, .. } => Some(filter),
+            Command::Man { .. } => None,
         }
     }
 }
@@ -228,8 +235,8 @@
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
$ diff -u /var/tmp/config-before.rs src/config.rs
--- /var/tmp/config-before.rs	2026-10-16 00:52:52.191829008 +0000
+++ src/config.rs	2026-10-16 00:52:52.408829008 +0000
@@ -65,6 +65,7 @@
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
             | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
+            Command::Man { .. } => {}
         }
     }
 }
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-16 00:52:52.192829008 +0000
+++ src/main.rs	2026-10-16 00:52:52.430829008 +0000
@@ -15,7 +15,7 @@
 use std::cmp::Reverse;
 use std::env;
 use std::ffi::OsString;
-use std::fs::File;
+use std::fs::{self, File};
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::os::unix::process::ExitStatusExt;
@@ -23,7 +23,7 @@
 use std::process::{self, ExitCode, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
 
-use clap::Parser;
+use clap::{CommandFactory, Parser};
 
 use crate::cli::{Cli, Command, Sort};
 use crate::walk::Found;
@@ -186,6 +186,11 @@
             let found = walk::find(filter, cli.zero_terminated)?;
             return exec(command, &found);
         }
+        Command::Man { dir } => {
+            fs::create_dir_all(dir)
+                .and_then(|()| clap_mangen::generate_to(Cli::command(), dir))
+                .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", dir.display())))?;
+        }
     }
     Ok(ExitCode::SUCCESS)
 }
$ sweep man ~/lab/man1
$ ls ~/lab/man1
sweep-clean.1
sweep-exec.1
sweep-find.1
sweep-man.1
sweep-stats.1
sweep.1
$ head -n 6 ~/lab/man1/sweep.1
.ie \n(.g .ds Aq \(aq
.el .ds Aq '
.TH sweep 1  "sweep 0.1.0" 
.SH NAME
sweep \- Find the files that clutter a directory tree, and clean them up
.SH SYNOPSIS
$ man -l ~/lab/man1/sweep.1 | head -n 20
sweep(1)                    General Commands Manual                    sweep(1)

NAME
       sweep - Find the files that clutter a directory tree, and clean them up

SYNOPSIS
       sweep  [-v|--verbose]...  [-q|--quiet]  [-z|--zero-terminated] [--pager]
       [--color] [-h|--help] [-V|--version] <subcommands>

DESCRIPTION
       Find the files that clutter a directory tree, and clean them up

OPTIONS
       -v, --verbose
              Say more about what's happening; repeat for more

       -q, --quiet
              Print only errors

       -z, --zero-terminated
$ man -l ~/lab/man1/sweep.1 | tail -n 22
       sweep-clean(1)
              Move the files that match to the trash

       sweep-exec(1)
              Run a command on the files that match, with their paths after the
              command's own arguments

       sweep-man(1)
              Write sweep's man pages to DIR: sweep.1, and one for each command

EXTRA
       Exit status:
         0    sweep did everything it was asked to
         1    an error stopped sweep
         2    the command line was wrong
         3    sweep finished, but skipped files it couldn't read or clean
         130  Ctrl-C stopped sweep

VERSION
       v0.1.0

                                  sweep 0.1.0                          sweep(1)
$ man -l ~/lab/man1/sweep-clean.1 | head -n 16
sweep-clean(1)              General Commands Manual              sweep-clean(1)

NAME
       sweep-clean - Move the files that match to the trash

SYNOPSIS
       sweep  clean  [--from]  [-v|--verbose]...  [-q|--quiet] [--rules] [--ig-
       nored] [-z|--zero-terminated] [-e|--ext] [--pager] [--color]  [--hidden]
       [-x|--exclude]      [--max-depth]     [--larger-than]     [--older-than]
       [--smaller-than]  [--delete]  [--trash-dir]  [-y|--yes]   [-n|--dry-run]
       [-h|--help] [PATHS]

DESCRIPTION
       Move the files that match to the trash

OPTIONS
$ sweep man /usr/local/share/man/man1; echo $?
sweep: /usr/local/share/man/man1: Permission denied (os error 13)
1
```

- `cargo add clap_mangen` added 0.3.3, with `roff`, which writes the roff.
- `Man` is a new command, with one argument, `dir`. `value_hint = ValueHint::DirPath` tells the shell completions later in this lesson that the argument is a directory.
- `man` doesn't look at any files, so it has no `Filter`, and every `match` on the commands needs an arm for it. `filter()` returns an `Option` now, `None` for `man`. In `validate`, the `if let` chain gets the filter first, and checks the sizes only when there is one. In `apply`, `man` gets nothing from the file.
- `Command::Man` in `run` makes the directory, with any missing parents, and `generate_to` writes the pages into it. `Cli::command()` is the `Command` that clap built from the derive, through `CommandFactory`, as in lesson 1's `validate`. `map_err` puts the directory in front of any error, as `sweep` does with every path.

`generate_to` is the function to "Generate manual page files for the command with all subcommands". `ls` shows what it wrote: `sweep.1` for `sweep` itself, and a page for each command, named with a hyphen, like `sweep-clean.1`. The `.1` is the manual's section. `man`'s own page lists them, and section 1 is "Executable programs or shell commands".

`head` shows the start of `sweep.1`'s roff. Each line that starts with `.` is a request:

- The first two lines set up how an apostrophe is printed, which differs between `groff`, which formats pages on Linux, and other formatters.
- `.TH` is the title: the name, the section and the text at the bottom of each page, `sweep 0.1.0`, from `Cargo.toml`.
- `.SH` starts a section. `NAME`'s line is `sweep`, a hyphen, written `\-`, and the description from `Cli`'s doc comment.

`man -l` shows a page from a file. `man`'s docs: "Format and display local manual files instead of searching through the system's manual collection." Through a pipe, `man` writes the formatted page instead of opening a pager:

- `NAME`, `SYNOPSIS`, `DESCRIPTION` and `OPTIONS` come from what clap knows: the synopsis has every global option, the description is the doc comment, and each option has its help.
- The end of the page lists the commands, each with its help, and a pointer to its page: `sweep-clean(1)` is the `clean` page in section 1. `EXTRA` is lesson 6's `after_help`, the exit statuses, and `VERSION` is `Cargo.toml`'s.
- `sweep-clean.1` is the page for `clean`, with every option that `clean` takes in its synopsis, global options included.

The last command writes into `/usr/local/share/man/man1`, which belongs to root, and fails, with the directory in the message and exit status 1. The pages need to go somewhere of your own that `man` searches, which the section on installing finds.

The CLI book does this differently: "Secondly, you need to use a build.rs to generate the manual file at compile time from the definition of your app in code." `clap_mangen`'s own docs start the same way: "We're going to assume you want to generate your man page as part of your development rather than your shipped program having a flag to generate it." A build script writes the page into `OUT_DIR`, a directory that Cargo makes for it deep inside `target`, where a release script or a packager has to go and find it. `cargo install` doesn't: it installs only the binary, as the section on installing shows, so the page would stay in a `target` directory that nobody looks in. A command in the program itself costs `clap_mangen` and `roff` in the binary, but whoever installs `sweep` can write its pages wherever their `man` looks. `clap_mangen` also suggests a third place: "Tip: Consider a cargo xtask instead of a build.rs to reduce build costs." An `xtask` is a small program in the same workspace that you run with `cargo`, for jobs like this one, which keeps `clap_mangen` out of both the build and the binary.

## Completions

The CLI book suggests shipping one more kind of file with a tool: "How about we ship a man page in addition to that README file and config files that add completions of the possible flags to your shell?" Completions are what a shell offers when you press Tab, and each shell has its own language for them. `clap_complete` writes them for five shells from the same `Command`. Add it, and a `completions` command that prints them:

```console runnable
$ cargo add clap_complete
    Updating crates.io index
      Adding clap_complete v4.6.11 to dependencies
             Features:
             - debug
             - unstable-doc
             - unstable-dynamic
             - unstable-shell-tests
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding clap_complete v4.6.11
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-16 00:52:54.201829009 +0000
+++ src/cli.rs	2026-10-16 00:52:54.231829009 +0000
@@ -103,6 +103,11 @@
         #[arg(last = true, required = true, value_name = "COMMAND")]
         command: Vec<OsString>,
     },
+    /// Print a script that completes sweep's arguments in SHELL, for SHELL to load
+    Completions {
+        /// The shell to complete in
+        shell: clap_complete::Shell,
+    },
     /// Write sweep's man pages to DIR: sweep.1, and one for each command
     Man {
         /// The directory to write them to, like ~/.cargo/share/man/man1
@@ -213,14 +218,14 @@
 }
 
 impl Command {
-    /// Which files the command works on: `man` works on none.
+    /// Which files the command works on: `completions` and `man` work on none.
     fn filter(&self) -> Option<&Filter> {
         match self {
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
             | Command::Clean { filter, .. }
             | Command::Exec { filter, .. } => Some(filter),
-            Command::Man { .. } => None,
+            Command::Completions { .. } | Command::Man { .. } => None,
         }
     }
 }
$ diff -u /var/tmp/config-before.rs src/config.rs
--- /var/tmp/config-before.rs	2026-10-16 00:52:54.202829009 +0000
+++ src/config.rs	2026-10-16 00:52:54.239829009 +0000
@@ -65,7 +65,7 @@
             Command::Find { filter, .. }
             | Command::Stats { filter, .. }
             | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
-            Command::Man { .. } => {}
+            Command::Completions { .. } | Command::Man { .. } => {}
         }
     }
 }
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-16 00:52:54.203829009 +0000
+++ src/main.rs	2026-10-16 00:52:54.246829009 +0000
@@ -186,6 +186,9 @@
             let found = walk::find(filter, cli.zero_terminated)?;
             return exec(command, &found);
         }
+        Command::Completions { shell } => {
+            clap_complete::generate(*shell, &mut Cli::command(), "sweep", out);
+        }
         Command::Man { dir } => {
             fs::create_dir_all(dir)
                 .and_then(|()| clap_mangen::generate_to(Cli::command(), dir))
$ sweep completions zsh | head -n 24
#compdef sweep

autoload -U is-at-least

_sweep() {
    typeset -A opt_args
    typeset -a _arguments_options
    local ret=1

    if is-at-least 5.2; then
        _arguments_options=(-s -S -C)
    else
        _arguments_options=(-s -C)
    fi

    local context curcontext="$curcontext" state line
    _arguments "${_arguments_options[@]}" : \
'--color=[When to colour sweep'\''s messages]:WHEN:(auto always never)' \
'*-v[Say more about what'\''s happening; repeat for more]' \
'*--verbose[Say more about what'\''s happening; repeat for more]' \
'(-v --verbose)-q[Print only errors]' \
'(-v --verbose)--quiet[Print only errors]' \
'-z[End each path with a NUL byte instead of a newline, in what sweep prints and reads]' \
'--zero-terminated[End each path with a NUL byte instead of a newline, in what sweep prints and reads]' \
$ sweep completions zsh | grep -A 2 -e '--sort='
'--sort=[How to order the files]:SORT:((path\:"By path, A to Z"
size\:"Largest first"
age\:"Least recently changed first"))' \
$ sweep completions zsh > /dev/full; echo $?

thread 'main' (218830) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/clap_complete-4.6.11/src/aot/shells/shell.rs:86:14:
failed to write completion file: Os { code: 28, kind: StorageFull, message: "No space left on device" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
101
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-16 00:52:55.368829009 +0000
+++ src/main.rs	2026-10-16 00:52:55.372829009 +0000
@@ -187,7 +187,11 @@
             return exec(command, &found);
         }
         Command::Completions { shell } => {
-            clap_complete::generate(*shell, &mut Cli::command(), "sweep", out);
+            // generate panics when it can't write; writing to a Vec can't fail, and write_all
+            // returns an error as every other write here does
+            let mut script = Vec::new();
+            clap_complete::generate(*shell, &mut Cli::command(), "sweep", &mut script);
+            out.write_all(&script)?;
         }
         Command::Man { dir } => {
             fs::create_dir_all(dir)
$ sweep completions zsh > /dev/full; echo $?
sweep: No space left on device (os error 28)
1
$ sweep completions nushell
error: invalid value 'nushell' for '<SHELL>'
  [possible values: bash, elvish, fish, powershell, zsh]

For more information, try '--help'.
```

- `cargo add clap_complete` added 4.6.11.
- `Completions` takes a `clap_complete::Shell`, an enum with a variant for each shell it supports, which implements `ValueEnum`, so clap checks the name and lists the choices.
- `completions` has no filter either, so it joins `man`'s arms in `filter()` and `apply`.
- `clap_complete::generate` takes the shell, the `Command`, the name of the program it completes, and where to write. `out` is `run`'s standard output.

The zsh script starts with `#compdef sweep`, which tells zsh that the function in this file completes `sweep`. `_arguments` takes a line for each option: the option, its help in brackets, and what follows it. `--color` takes `WHEN`, one of `auto`, `always` and `never`, from `--color`'s `ValueEnum`. The `grep` shows `--sort`'s values, each with its doc comment as the description that zsh shows next to it.

`/dev/full` is a device that fails every write, with the error a full disk gives. Writing the completions there panicked: `generate` doesn't return an error when it can't write, it panics, with its own message and the source file and line inside `clap_complete`, and the exit status is 101, a panic's, as lesson 6 showed. Writing into a `Vec<u8>` can't fail, so the fix generates the script into a `Vec`, and writes it with `write_all`, whose error `?` returns, as every other write in `run` does. Now `/dev/full` gets `sweep: No space left on device (os error 28)`, and exit status 1.

`nushell` isn't one of `Shell`'s values, and clap lists the five that are. `clap_complete`'s docs point to another crate for it: "clap_complete_nushell for nushell shell completion support".

## Installing

`sweep` has been `cargo run` all along, through the alias. `cargo install` builds a crate and copies its binaries to a directory that's on your `PATH`, so it's a command like `ls`. The CLI book: "It will download the crate by default, compile all the binary targets it contains (in “release” mode, so it might take a while) and copy them into the ~/.cargo/bin/ directory." `--path` installs from a directory instead of from crates.io:

```console runnable
$ cargo install --path ~/lab/sweep
  Installing sweep v0.1.0 (/home/learner/lab/sweep)
    Updating crates.io index
     Locking 80 packages to highest Rust 1.99.0 compatible versions
   Compiling proc-macro2 v1.0.107
…
   Compiling sweep v0.1.0 (/home/learner/lab/sweep)
    Finished `release` profile [optimized] target(s) in 11.05s
  Installing /home/learner/.cargo/bin/sweep
   Installed package `sweep v0.1.0 (/home/learner/lab/sweep)` (executable `sweep`)
$ command -v sweep
alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ unalias sweep
$ command -v sweep
/home/learner/.cargo/bin/sweep
$ sweep --version
sweep 0.1.0
$ cargo install --list | grep -A 1 sweep
sweep v0.1.0 (/home/learner/lab/sweep):
    sweep
$ sweep man ~/.cargo/share/man/man1
$ manpath
/home/learner/.cargo/share/man:/usr/local/man:/usr/local/share/man:/usr/share/man
$ man -w sweep sweep-clean
/home/learner/.cargo/share/man/man1/sweep.1
/home/learner/.cargo/share/man/man1/sweep-clean.1
```

- `cargo install --path ~/lab/sweep` built `sweep` with the `release` profile, with optimizations on, which takes longer than a debug build, and then installed `~/.cargo/bin/sweep`. `cargo install`'s docs: "all executables are installed into the installation root's bin folder", and the root is `--root`, or `CARGO_INSTALL_ROOT`, or `install.root` in a Cargo config, or `CARGO_HOME`, or else `$HOME/.cargo`. None of the first four is set here.
- `Locking 80 packages` shows that `cargo install` worked out the dependencies' versions again, instead of using `~/lab/sweep/Cargo.lock`. Its docs: "By default, the Cargo.lock file that is included with the package will be ignored." And: "The --locked flag can be used to force Cargo to use the packaged Cargo.lock file if it is available." With `--locked`, you get the versions you tested with.
- The build happened in `~/lab/sweep/target`: "When using --path, by default it will use target directory in the workspace of the local crate unless --target-dir is specified." So `target/release/sweep` is there too, which the last section of this lesson uses.
- `command -v sweep` says what `sweep` runs: the alias, which a shell looks at before `PATH`. `unalias sweep` removes it for this terminal, and now `sweep` is `~/.cargo/bin/sweep`, which is on your terminal's `PATH`, since that's where `rustup` put `cargo` too. `sweep --version` runs the installed binary, with no `cargo` in between.
- `cargo install --list` lists what `cargo install` has installed: the package, with where it came from, and its binaries under it. `cargo uninstall sweep` removes them.

The man pages go next to it. `man` doesn't look in a fixed list of directories: it looks at your `PATH`. `manpath(5)`: "If there is no MANPATH_MAP line in the configuration file for a given path_element, then it adds all of path_element/../man, path_element/man, path_element/../share/man, and path_element/share/man that exist as directories to the search path." `~/.cargo/bin` is on the `PATH`, so `~/.cargo/bin/../share/man`, which is `~/.cargo/share/man`, is searched, once it exists:

- `sweep man ~/.cargo/share/man/man1` writes the pages there, making the directories. Pages for section 1 go in a `man1` directory.
- `manpath` prints the directories `man` searches, and `~/.cargo/share/man` is first, as `~/.cargo/bin` comes first in the `PATH`.
- `man -w` prints which file `man` would show for each name: "Don't actually display the manual page, but do print the location of the source nroff file that would be formatted." `man sweep` and `man sweep-clean` now work like any other command's page.

`cargo uninstall` only removes what `cargo install` put there, so the man pages are yours to remove, with `rm -r ~/.cargo/share/man`, when you uninstall `sweep`.

## Completions in zsh

Your terminal runs zsh, with oh-my-zsh. zsh's completion system loads a function named `_sweep` from a file named `_sweep` in one of the directories in `fpath`, a list like `PATH`, when it first completes `sweep`. oh-my-zsh starts the completion system, which reads `fpath` once, so a directory has to be in `fpath` before `.zshrc` sources oh-my-zsh:

```console runnable
$ mkdir -p ~/.zfunc && sweep completions zsh > ~/.zfunc/_sweep
$ sed -i '/^source $ZSH\/oh-my-zsh.sh/i fpath=(~/.zfunc $fpath)' ~/.zshrc
$ grep -n -B 1 'oh-my-zsh.sh' ~/.zshrc
79-fpath=(~/.zfunc $fpath)
80:source $ZSH/oh-my-zsh.sh
$ sweep cl<Tab>
$ sweep clean
$ sweep find --sort <Tab>
age   -- Least recently changed first
path  -- By path, A to Z
size  -- Largest first
$ sweep completions <Tab>
bash        elvish      fish        powershell  zsh
$ sweep clean --tr<Tab>
$ sweep clean --trash-dir=
$ sweep man <Tab>
examples/  src/       target/
```

- `~/.zfunc` is a directory for your own completion functions, and `_sweep` is the script, written there.
- `sed -i '/…/i …'` inserts a line before the line that matches: `fpath=(~/.zfunc $fpath)` puts `~/.zfunc` in front of the directories that are already in the list. The `/` in `$ZSH/oh-my-zsh.sh` is written `\/`, since `/` ends the pattern.
- `grep -n -B 1` shows the new line, 79, right before oh-my-zsh's at 80.

Open a new terminal, which reads `.zshrc` again, and try Tab. Each `<Tab>` is where Tab was pressed, and the line after it is what zsh did:

- `sweep cl` became `sweep clean`, the only command that starts with `cl`.
- After `--sort`, zsh listed the three orders, each with its description from the doc comments.
- After `completions`, it listed the five shells.
- `--tr` became `--trash-dir=`, ready for the directory.
- After `man`, it offered only directories, from `~/lab/sweep`: `examples/`, `src/` and `target/`, because of `ValueHint::DirPath`. Files like `Cargo.toml` aren't offered.

The script is a copy of the options as they were when you generated it: after you add an option to `sweep`, generate it again, and the new option completes in the next terminal. For bash, the script goes in `~/.local/share/bash-completion/completions/sweep`, and for fish, in `~/.config/fish/completions/sweep.fish`.

## A static binary

`cargo install` needs Rust on the machine, and builds from source. The CLI book: "Since it will always compile your source from scratch, users of your tool will need to have Rust, cargo, and all other system dependencies that your project requires installed on their machine." The other way is to hand people the binary. Here's what the release binary needs at run time:

```console runnable
$ file target/release/sweep
target/release/sweep: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=ae05d44102e95c7c393623ed7b10ca18f1e1e1b5, for GNU/Linux 3.7.0, not stripped
$ readelf -d target/release/sweep | grep NEEDED
 0x0000000000000001 (NEEDED)             Shared library: [libgcc_s.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libm.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
$ rustup target list --installed
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
wasm32-wasip2
$ cargo build --release --target aarch64-unknown-linux-musl
   Compiling libc v0.2.190
…
   Compiling sweep v0.1.0 (/home/learner/lab/sweep)
    Finished `release` profile [optimized] target(s) in 8.75s
$ file target/aarch64-unknown-linux-musl/release/sweep
target/aarch64-unknown-linux-musl/release/sweep: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, BuildID[sha1]=6c26da8a963c5fcb8655eff4b6008943aee503f1, not stripped
$ readelf -d target/aarch64-unknown-linux-musl/release/sweep

There is no dynamic section in this file.
$ ldd target/aarch64-unknown-linux-musl/release/sweep
	not a dynamic executable
$ ls -l target/release/sweep target/aarch64-unknown-linux-musl/release/sweep
-rwxr-xr-x 2 learner learner 2626144 Oct 16 00:53 target/aarch64-unknown-linux-musl/release/sweep
-rwxr-xr-x 2 learner learner 2526800 Oct 16 00:53 target/release/sweep
$ target/aarch64-unknown-linux-musl/release/sweep --version
sweep 0.1.0
```

- `file` says `dynamically linked`, with an interpreter, `/lib/ld-linux-aarch64.so.1`: the dynamic loader, which the kernel runs first, and which loads the shared libraries the binary needs. This sandbox runs on 64-bit ARM, `aarch64`. On a PC, it's `x86_64`.
- `readelf -d` prints the binary's dynamic section, and its `NEEDED` entries are the libraries the loader has to find: `libc.so.6`, the GNU C library, glibc, with `libm`, its maths library, and `libgcc_s`, which unwinding a panic uses. Every Rust dependency is compiled into the binary, so these are all there is. Most Linux systems have glibc, but not all: Alpine Linux, which many container images are built on, uses musl, another C library, and this binary won't start there. A binary also needs a glibc at least as new as the one it was built against.
- The CLI book's answer: "on Linux we can compile for the current system or the x86_64-unknown-linux-musl target and not depend on default system libraries." A target is what `rustc` compiles for, named architecture, vendor, system and C library. The `-musl` targets link musl into the binary.
- `rustup target list --installed` shows the targets that this toolchain has its standard library for: the sandbox's own, `aarch64-unknown-linux-gnu`, and `aarch64-unknown-linux-musl`, which the sandbox comes with, and `wasm32-wasip2`, for a later lesson. On your own machine, `rustup target add` installs one.
- `cargo build --release --target aarch64-unknown-linux-musl` compiles everything again, for the new target, into `target/aarch64-unknown-linux-musl/release`: each target has a directory of its own.

The musl binary:

- `file` says `statically linked`, with no interpreter.
- `readelf -d` finds no dynamic section at all, and `ldd`, which lists a binary's shared libraries, says it isn't a dynamic executable.
- It's about 100K bigger than the glibc one, `2626104` bytes against `2526792`: the parts of musl that `sweep` uses are inside it now.
- It runs, and it would run the same on any 64-bit ARM Linux system, whatever C library the system has, or none.

The CLI book's order for distributing a tool is the order of this lesson's last two sections, and one more step: "Start with cargo install and add binary releases before finally distributing your tool using system package managers." A binary release is an archive with the binary, the man pages and the completions in it, built for each target on a CI service, and put where people can download it.

## Checking the code

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

clippy and rustfmt have nothing to say, and the five tests pass. `sweep` reads its settings from a config file in its config directory, takes `SWEEP_TRASH_DIR` from the environment, and lets the command line win over both. It writes its own man pages and completions, and it's installed, as a command like any other, or as one static binary that runs on any Linux system for its architecture.

The installed `sweep` is a copy of the code as it was when you installed it: a change to `~/lab/sweep` reaches it only when you run `cargo install --path ~/lab/sweep` again. For the practice tasks, define the alias again in your terminal, so `sweep` runs the code as it is now.

## Check yourself

```quiz
id: relative-xdg
question: "`XDG_DATA_HOME=data cargo run -q --example dirs` printed `~/.local/share` as the data directory. Why?"
options:
  - text: "`data` is a relative path, which the XDG specification says to ignore, so `directories` used the default"
    correct: true
  - text: "There's no directory named `data` in `~/lab/sweep`, so the crate fell back to the default"
    why: "The crate never looks at whether the directory exists: `XDG_CONFIG_HOME=/var/tmp/conf` was used, and nothing made `/var/tmp/conf` either."
  - text: "`directories` only reads `XDG_CONFIG_HOME`, and uses fixed paths for the rest"
    why: "It reads each variable: an absolute path in `XDG_DATA_HOME` would have moved the data directories, as `/var/tmp/conf` moved the config ones."
explain: "Every path in the XDG variables has to be absolute. Lesson 5's `default_trash` checked that with `is_absolute`; `directories` does it for every variable."
```

```quiz
id: deny-unknown
question: "With `trash_dir` instead of `trash-dir` in the config file, every `sweep` command failed with exit status 1. What would happen without `deny_unknown_fields`?"
options:
  - text: "Every command would work, and `clean` would quietly use the default trash, since serde ignores a key that `Config` doesn't have"
    correct: true
  - text: "serde would match `trash_dir` to the `trash_dir` field, since that's the field's name in Rust"
    why: "`rename_all = \"kebab-case\"` means the field is read only from `trash-dir`. Without `deny_unknown_fields`, `trash_dir` is just a key that nothing reads."
  - text: "toml would report the line, since the key isn't valid TOML"
    why: "`trash_dir = \"~/lab/trash\"` is valid TOML. Only `Config` knows which keys it has, and serde's attribute is what turns an unknown one into an error."
explain: "Serde's docs: unknown fields are ignored by default for self-describing formats. For a config file, an error with the line and the expected keys is better than a setting that silently doesn't happen."
```

```quiz
id: config-missing
question: "There's no `~/.config/sweep/config.toml` on a new system. What does `config::load` do, and why?"
options:
  - text: "It returns `Config::default()`: `NotFound` is the one error it turns into an empty config, since `sweep` works without a file"
    correct: true
  - text: "It returns an error, and `sweep` exits with 1, so the person knows to make the file"
    why: "That would make every new user write a file first. The `NotFound` arm returns the default instead."
  - text: "It creates an empty file, so the next run finds one"
    why: "`load` only reads. Nothing in `sweep` writes to the config directory."
explain: "Any other read error, like a file that can't be read, is still an error, with the path in front. Only a file that isn't there at all means there's nothing to set."
```

```quiz
id: tilde-in-file
question: "Why does `config.rs` need `expand_home` for `trash-dir = \"~/lab/trash\"`, when `--trash-dir ~/lab/trash` works without it?"
options:
  - text: "On the command line, the shell expands `~` before `sweep` sees it; in a file, nothing does, and `~` is just a character in a string"
    correct: true
  - text: "`PathBuf` expands `~` only for paths that come from `clap`"
    why: "`PathBuf` never expands anything. A path that starts with `~` is a relative path to a directory named `~`."
  - text: "TOML strings can't hold a `/`, so the file needs a shorter form"
    why: "TOML strings hold any text. The file's string is `~/lab/trash`, exactly as written."
explain: "`strip_prefix(\"~\")` matches the whole first component, so `~/trash` is expanded and `~user/trash` isn't, as the test checks."
```

```quiz
id: env-conflict
question: "With `env = \"SWEEP_TRASH_DIR\"` on `--trash-dir`, `SWEEP_TRASH_DIR=~/lab/trash2 sweep clean --delete -y …` failed with exit status 2. Why?"
options:
  - text: "clap counts a value from the environment as if the option had been typed, so `--trash-dir`'s `conflicts_with = \"delete\"` rejected the command line"
    correct: true
  - text: "The variable pointed at a directory that didn't exist yet"
    why: "The same variable worked a moment before, without `--delete`, and the trash directory is made when files are moved."
  - text: "`--delete` reads `SWEEP_TRASH_DIR` too, and refuses to delete when it's set"
    why: "`--delete` doesn't read any variable. The error is clap's, about two arguments that can't be used together."
explain: "That's why the variable moved to `apply`: there, it fills in an empty `trash_dir` after clap's checks, and `--delete` and `--trash-dir` both still win over it."
```

```quiz
id: layer-order
question: "The config file says `trash-dir = \"~/lab/trash\"`, and `SWEEP_TRASH_DIR` is `~/lab/trash2`. Where does `sweep clean --trash-dir ~/lab/trash3 …` move the files?"
options:
  - text: "`~/lab/trash3`: the command line wins over the environment, which wins over the file"
    correct: true
  - text: "`~/lab/trash2`: the environment wins, since it's set for the whole terminal"
    why: "`apply` only fills in `trash_dir` when it's empty, and `--trash-dir` filled it."
  - text: "`~/lab/trash`: the config file wins, since it's the setting meant for every run"
    why: "The file is the lowest layer above the default: it's what holds when nothing closer to the command says otherwise."
explain: "The closer a setting is to the command being run, the more it says about what the person wants now: a typed option, then a variable, then the file, then `sweep`'s own default."
```

```quiz
id: man-at-runtime
question: "Why does `sweep` write its man pages with a `sweep man DIR` command, instead of with a build script, as the CLI book and `clap_mangen`'s docs do?"
options:
  - text: "A build script writes the pages into `OUT_DIR` inside `target`, and `cargo install` installs only the binary, so whoever installs `sweep` would never get them"
    correct: true
  - text: "`clap_mangen` can't be used from a build script"
    why: "Both the CLI book and `clap_mangen`'s own example use it from `build.rs`."
  - text: "Man pages generated at build time are out of date by the time the program runs"
    why: "A build script runs on each build that needs it, from the same `Cli`, so its pages match the binary built with them."
explain: "The cost is `clap_mangen` and `roff` in the binary. `clap_mangen` suggests an `xtask` as a third way, which keeps them out of both the build and the binary."
```

```quiz
id: generate-panics
question: "`sweep completions zsh > /dev/full` first exited with 101, and after the fix with 1. What did the fix change?"
options:
  - text: "`generate` panics when it can't write, so the script is generated into a `Vec<u8>`, which can't fail, and written with `write_all`, whose error `?` returns"
    correct: true
  - text: "It checks for a full disk before generating the script"
    why: "Nothing checks first. The write to `/dev/full` still fails; what changed is that the error is returned instead of panicking."
  - text: "It catches the panic with `catch_unwind` and turns it into exit status 1"
    why: "The fix doesn't panic at all: writing to a `Vec` can't fail, and the real write is one `sweep` handles like every other."
explain: "101 is a panic's status, with a message about a file inside `clap_complete`. 1 is `sweep`'s error status, with `sweep:` and the system's message."
```

```quiz
id: manpath-from-path
question: "After `sweep man ~/.cargo/share/man/man1`, `man sweep` found the page without any setting. How?"
options:
  - text: "man-db looks at each directory in `PATH`, and searches the `share/man` next to it: `~/.cargo/bin/../share/man`"
    correct: true
  - text: "`cargo install` added `~/.cargo/share/man` to `MANPATH`"
    why: "`cargo install` only copies binaries, and `MANPATH` isn't set: `manpath` built the list itself."
  - text: "`man` searches the whole home directory for pages"
    why: "`man` only searches its search path. The pages in `~/lab/man1` weren't on it, which is why the man section showed them with `man -l` and the file's path."
explain: "`manpath(5)` lists the four directories it tries for each `PATH` entry, and adds the ones that exist. That's why the man pages go next to the binary's directory."
```

```quiz
id: musl-static
question: "`readelf -d` listed `libc.so.6` for `target/release/sweep`, and found no dynamic section in the `aarch64-unknown-linux-musl` build. What does that mean for running them elsewhere?"
options:
  - text: "The glibc build needs a compatible glibc on the system; the musl build has the C library it uses inside it, and runs on any Linux system for its architecture"
    correct: true
  - text: "The musl build runs on any architecture, since nothing in it depends on the system"
    why: "It's still 64-bit ARM machine code: a PC needs a build for `x86_64-unknown-linux-musl`."
  - text: "Neither runs without Rust installed, since Rust's standard library is a shared library"
    why: "Rust's standard library and every crate are linked into the binary. Only the C library was shared, and only in the glibc build."
explain: "`file` said `dynamically linked` with an interpreter for one, and `statically linked` for the other. The musl one is about 100K bigger, with musl's code in it."
```

## Practice

```task
id: config-file
title: Choose the config file
goal: |
  `sweep` reads one config file, `config.toml` in its config directory. To try a setting without changing that file, or to keep a file for each project, you'd name another one. Give `sweep` a way to, in `~/lab/sweep`'s `src/cli.rs`, `src/config.rs` and `src/main.rs`:

  - `--config FILE`, before or after the subcommand, reads FILE instead of the file in the config directory.
  - `SWEEP_CONFIG=FILE` does the same, through clap's `env`, and `--config` wins over it.
  - A file named either way has to be there: when it isn't, `sweep` says so, with the file's path, and exits with 1 before it does anything else. Without either, `sweep` reads the file in the config directory as it does now, and that file may be missing.
  - `sweep -h` lists the option as `--config <FILE>`, with `[env: SWEEP_CONFIG=]`.

  `cargo test` still passes.
hints:
  - "A field `config: Option<PathBuf>` in `Cli`, with `global = true` and `env = \"SWEEP_CONFIG\"`, is all of the command line's part: clap reads the variable when the option isn't there. Unlike `SWEEP_TRASH_DIR`, nothing conflicts with this one."
  - "`config::load` can take the file as an `Option<&Path>`, and `cli.config.as_deref()` turns an `Option<PathBuf>` into one."
  - "The two kinds of file differ only in what `NotFound` means: an empty config for the one in the config directory, an error for a file someone named. A `bool` next to the path can say which kind it is."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 13
checks:
  - name: "`--config FILE` is read instead of the config directory's file"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/xdg/sweep $C/none $C/data
      printf 'trash-dir = "%s"\n' $C/ta > $C/a.toml; printf 'trash-dir = "%s"\n' $C/tb > $C/b.toml
      printf 'trash-dir = "%s"\n' $C/tx > $C/xdg/sweep/config.toml
      unset SWEEP_CONFIG SWEEP_TRASH_DIR; export XDG_DATA_HOME=$C/data XDG_CONFIG_HOME=$C/none
      # mk: a file for clean to move; to: where the last line of clean's output says it moved it
      mk() { rm -rf $C/d; mkdir -p $C/d; truncate -s 1K $C/d/a.log; }
      to() { tail -n 1 | sed "s|^to $C/|to |; s|/[0-9]*\$||"; }
      mk; XDG_CONFIG_HOME=$C/xdg $b --config $C/a.toml clean -e log $C/d 2>&1 | to
    expect: "to ta"
    timeout: 180
  - name: "`SWEEP_CONFIG` names the file too, and `--config` wins over it"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/xdg/sweep $C/none $C/data
      printf 'trash-dir = "%s"\n' $C/ta > $C/a.toml; printf 'trash-dir = "%s"\n' $C/tb > $C/b.toml
      printf 'trash-dir = "%s"\n' $C/tx > $C/xdg/sweep/config.toml
      unset SWEEP_CONFIG SWEEP_TRASH_DIR; export XDG_DATA_HOME=$C/data XDG_CONFIG_HOME=$C/none
      # mk: a file for clean to move; to: where the last line of clean's output says it moved it
      mk() { rm -rf $C/d; mkdir -p $C/d; truncate -s 1K $C/d/a.log; }
      to() { tail -n 1 | sed "s|^to $C/|to |; s|/[0-9]*\$||"; }
      mk; SWEEP_CONFIG=$C/a.toml XDG_CONFIG_HOME=$C/xdg $b clean -e log $C/d 2>&1 | to
      mk; SWEEP_CONFIG=$C/a.toml XDG_CONFIG_HOME=$C/xdg $b --config $C/b.toml clean -e log $C/d 2>&1 | to
    expect: "to ta\nto tb"
    timeout: 180
  - name: "`--config` works after the subcommand too"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/xdg/sweep $C/none $C/data
      printf 'trash-dir = "%s"\n' $C/ta > $C/a.toml; printf 'trash-dir = "%s"\n' $C/tb > $C/b.toml
      printf 'trash-dir = "%s"\n' $C/tx > $C/xdg/sweep/config.toml
      unset SWEEP_CONFIG SWEEP_TRASH_DIR; export XDG_DATA_HOME=$C/data XDG_CONFIG_HOME=$C/none
      # mk: a file for clean to move; to: where the last line of clean's output says it moved it
      mk() { rm -rf $C/d; mkdir -p $C/d; truncate -s 1K $C/d/a.log; }
      to() { tail -n 1 | sed "s|^to $C/|to |; s|/[0-9]*\$||"; }
      mk; XDG_CONFIG_HOME=$C/xdg $b clean --config $C/b.toml -e log $C/d 2>&1 | to
    expect: "to tb"
    timeout: 180
  - name: "A file named with `--config` or `SWEEP_CONFIG` has to be there"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/xdg/sweep $C/none $C/data
      printf 'trash-dir = "%s"\n' $C/ta > $C/a.toml; printf 'trash-dir = "%s"\n' $C/tb > $C/b.toml
      printf 'trash-dir = "%s"\n' $C/tx > $C/xdg/sweep/config.toml
      unset SWEEP_CONFIG SWEEP_TRASH_DIR; export XDG_DATA_HOME=$C/data XDG_CONFIG_HOME=$C/none
      # mk: a file for clean to move; to: where the last line of clean's output says it moved it
      mk() { rm -rf $C/d; mkdir -p $C/d; truncate -s 1K $C/d/a.log; }
      to() { tail -n 1 | sed "s|^to $C/|to |; s|/[0-9]*\$||"; }
      mk; $b --config $C/nope.toml clean -e log $C/d > /dev/null 2> $C/err; st=$?
      case $(cat $C/err) in *"$C/nope.toml"*) echo "names the file, exit status $st" ;; *) echo "exit status $st, the error: $(cat $C/err)" ;; esac
      SWEEP_CONFIG=$C/nope.toml $b find $C/d > /dev/null 2> $C/err; st=$?
      case $(cat $C/err) in *"$C/nope.toml"*) echo "names the file, exit status $st" ;; *) echo "exit status $st, the error: $(cat $C/err)" ;; esac
      ls $C/d
    expect: "names the file, exit status 1\nnames the file, exit status 1\na.log"
    timeout: 180
  - name: "Without either, the config directory's file is read, and there may be none"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/xdg/sweep $C/none $C/data
      printf 'trash-dir = "%s"\n' $C/ta > $C/a.toml; printf 'trash-dir = "%s"\n' $C/tb > $C/b.toml
      printf 'trash-dir = "%s"\n' $C/tx > $C/xdg/sweep/config.toml
      unset SWEEP_CONFIG SWEEP_TRASH_DIR; export XDG_DATA_HOME=$C/data XDG_CONFIG_HOME=$C/none
      # mk: a file for clean to move; to: where the last line of clean's output says it moved it
      mk() { rm -rf $C/d; mkdir -p $C/d; truncate -s 1K $C/d/a.log; }
      to() { tail -n 1 | sed "s|^to $C/|to |; s|/[0-9]*\$||"; }
      mk; XDG_CONFIG_HOME=$C/xdg $b clean -e log $C/d 2>&1 | to
      mk; XDG_CONFIG_HOME=$C/none $b clean -e log $C/d 2>&1 | to
    expect: "to tx\nto data/sweep/trash"
    timeout: 180
  - name: "`sweep -h` lists `--config <FILE>` and its variable"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      unset SWEEP_CONFIG; $b -h | grep -o -e '--config <FILE>' -e '\[env: SWEEP_CONFIG=\]'
    expect: "--config <FILE>\n[env: SWEEP_CONFIG=]"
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
  cat > src/cli.rs <<'RS'
  //! The command line: sweep's arguments, and how they're parsed.

  use std::ffi::OsString;
  use std::path::PathBuf;
  use std::time::Duration;

  use clap::error::ErrorKind;
  use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};

  /// What `--help` says after the options: what sweep's exit status means.
  const EXIT_STATUS: &str = "\
  Exit status:
    0    sweep did everything it was asked to
    1    an error stopped sweep
    2    the command line was wrong
    3    sweep finished, but skipped files it couldn't read or clean
    130  Ctrl-C stopped sweep";

  /// Find the files that clutter a directory tree, and clean them up.
  #[derive(Debug, Parser)]
  #[command(version, about, after_help = EXIT_STATUS)]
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

      /// Send the output through a pager: $PAGER, or less when that isn't set
      #[arg(long, global = true)]
      pub pager: bool,

      /// When to colour sweep's messages
      #[arg(long, global = true, value_enum, value_name = "WHEN", default_value_t = ColorChoice::Auto)]
      pub color: ColorChoice,

      /// Read the settings from FILE instead of config.toml in sweep's config directory
      #[arg(long, global = true, value_name = "FILE", env = "SWEEP_CONFIG")]
      pub config: Option<PathBuf>,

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

          /// Print each file as a line of JSON, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Count the files that match, and add up their sizes, by extension
      Stats {
          #[command(flatten)]
          filter: Filter,

          /// Write the counts to FILE instead of standard output; - is standard output
          #[arg(short, long, value_name = "FILE")]
          output: Option<PathBuf>,

          /// Print the counts as one JSON object, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Move the files that match to the trash
      Clean {
          #[command(flatten)]
          filter: Filter,

          /// Delete the files instead of moving them to the trash
          #[arg(long, requires = "yes")]
          delete: bool,

          /// Move the files to this directory instead of the trash; without it, SWEEP_TRASH_DIR or
          /// the config file's trash-dir does the same
          #[arg(long, value_name = "DIR", conflicts_with = "delete")]
          trash_dir: Option<PathBuf>,

          /// Don't ask before deleting: --delete needs it
          #[arg(short, long)]
          yes: bool,

          /// Say what would be cleaned, and clean nothing
          #[arg(short = 'n', long)]
          dry_run: bool,
      },
      /// Run a command on the files that match, with their paths after the command's own arguments
      Exec {
          #[command(flatten)]
          filter: Filter,

          /// The command to run, and its arguments, after --
          #[arg(last = true, required = true, value_name = "COMMAND")]
          command: Vec<OsString>,
      },
      /// Print a script that completes sweep's arguments in SHELL, for SHELL to load
      Completions {
          /// The shell to complete in
          shell: clap_complete::Shell,
      },
      /// Write sweep's man pages to DIR: sweep.1, and one for each command
      Man {
          /// The directory to write them to, like ~/.cargo/share/man/man1
          #[arg(value_name = "DIR", value_hint = ValueHint::DirPath)]
          dir: PathBuf,
      },
  }

  /// Which files match: the options `find`, `stats`, `clean` and `exec` share.
  #[derive(Debug, Args)]
  pub struct Filter {
      /// The directories to search
      #[arg(default_value = ".")]
      pub paths: Vec<PathBuf>,

      /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
      #[arg(long, value_name = "FILE", conflicts_with = "paths")]
      pub from: Option<PathBuf>,

      /// Only files that match one of the rules in FILE, a TOML file of named filters
      #[arg(long, value_name = "FILE")]
      pub rules: Option<PathBuf>,

      /// Only files that git ignores, asking git in each directory searched
      #[arg(long, conflicts_with = "from")]
      pub ignored: bool,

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
  pub fn parse_size(s: &str) -> Result<u64, String> {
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
  pub fn parse_age(s: &str) -> Result<Duration, String> {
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
      /// Which files the command works on: `completions` and `man` work on none.
      fn filter(&self) -> Option<&Filter> {
          match self {
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Clean { filter, .. }
              | Command::Exec { filter, .. } => Some(filter),
              Command::Completions { .. } | Command::Man { .. } => None,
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
          if let Some(filter) = self.command.filter()
              && let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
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
  cat > src/config.rs <<'RS'
  //! The config file: settings for every run, in `config.toml` in sweep's config directory.

  use std::env;
  use std::fs;
  use std::io;
  use std::path::{Path, PathBuf};

  use directories::ProjectDirs;
  use serde::Deserialize;

  use crate::cli::Command;

  /// What the config file can set. A key it leaves out is sweep's default, and the command line wins
  /// over the file.
  #[derive(Debug, Default, Deserialize)]
  #[serde(default, rename_all = "kebab-case", deny_unknown_fields)]
  pub struct Config {
      /// Where `clean` moves files, when there's no `--trash-dir` and no `SWEEP_TRASH_DIR`; `~/` in
      /// front is the home directory
      trash_dir: Option<PathBuf>,
      /// Names to skip, as with `-x`, as well as the ones on the command line
      exclude: Vec<String>,
  }

  /// sweep's directories on this system: on Linux, `sweep` in the XDG base directories.
  pub fn dirs() -> Option<ProjectDirs> {
      ProjectDirs::from("", "", "sweep")
  }

  /// Reads the config file: `file`, or else `config.toml` in sweep's config directory. The one in the
  /// config directory may be missing, which is an empty config, but a file sweep was told to read has
  /// to be there.
  pub fn load(file: Option<&Path>) -> io::Result<Config> {
      let (path, required) = match file {
          Some(file) => (file.to_path_buf(), true),
          None => match dirs() {
              Some(dirs) => (dirs.config_dir().join("config.toml"), false),
              None => return Ok(Config::default()),
          },
      };
      let text = match fs::read_to_string(&path) {
          Ok(text) => text,
          Err(e) if e.kind() == io::ErrorKind::NotFound && !required => {
              return Ok(Config::default());
          }
          Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
      };
      toml::from_str(&text).map_err(|e| {
          // toml's message ends with a newline, after the line it points at
          let message = format!("{}: {}", path.display(), e.to_string().trim_end());
          io::Error::new(io::ErrorKind::InvalidData, message)
      })
  }

  impl Config {
      /// Adds the file's settings to the command's: its names to skip to the command line's, and a
      /// trash directory, when the command line has none, from `SWEEP_TRASH_DIR` or else the file.
      pub fn apply(self, command: &mut Command) {
          match command {
              Command::Clean {
                  filter, trash_dir, ..
              } => {
                  filter.exclude.extend(self.exclude);
                  if trash_dir.is_none() {
                      *trash_dir = env::var_os("SWEEP_TRASH_DIR")
                          .filter(|dir| !dir.is_empty())
                          .map(PathBuf::from)
                          .or(self.trash_dir.map(expand_home));
                  }
              }
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
              Command::Completions { .. } | Command::Man { .. } => {}
          }
      }
  }

  /// A path from the file with `~` in front of it, which a shell would have expanded: `~/trash` is
  /// `trash` in the home directory.
  fn expand_home(path: PathBuf) -> PathBuf {
      match path.strip_prefix("~") {
          Ok(rest) => env::home_dir().unwrap_or_default().join(rest),
          Err(_) => path,
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn home_is_expanded() {
          let home = env::home_dir().unwrap();
          assert_eq!(expand_home("~/trash".into()), home.join("trash"));
          assert_eq!(
              expand_home("/var/trash".into()),
              PathBuf::from("/var/trash")
          );
          // only ~ itself is the home directory, as `~user` is someone else's
          assert_eq!(
              expand_home("~user/trash".into()),
              PathBuf::from("~user/trash")
          );
      }

      #[test]
      fn unknown_keys_are_errors() {
          let e = toml::from_str::<Config>("trash_dir = \"/var/trash\"").unwrap_err();
          assert!(e.to_string().contains("unknown field `trash_dir`"), "{e}");
      }
  }
  RS
  cat > src/main.rs <<'RS'
  //! sweep: finds the files that clutter a directory tree, and cleans them up.

  mod clean;
  mod cli;
  mod config;
  mod git;
  mod interrupt;
  mod json;
  mod report;
  mod rules;
  mod show;
  mod stats;
  mod walk;

  use std::cmp::Reverse;
  use std::env;
  use std::ffi::OsString;
  use std::fs::{self, File};
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::os::unix::process::ExitStatusExt;
  use std::path::{Path, PathBuf};
  use std::process::{self, ExitCode, Stdio};
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::{CommandFactory, Parser};

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

  /// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
  /// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
  const SKIPPED: u8 = 3;

  /// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
  /// reports for a program that SIGINT ended.
  const INTERRUPTED: u8 = 130;

  fn main() -> ExitCode {
      let mut cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      // --color is clap's ColorChoice; anstream's macros read a global ColorChoice of anstream's own
      anstream::ColorChoice::write_global(match cli.color {
          clap::ColorChoice::Auto => anstream::ColorChoice::Auto,
          clap::ColorChoice::Always => anstream::ColorChoice::Always,
          clap::ColorChoice::Never => anstream::ColorChoice::Never,
      });
      // the config file fills in what the command line leaves out
      match config::load(cli.config.as_deref()) {
          Ok(config) => config.apply(&mut cli.command),
          Err(e) => {
              report::error(e);
              return ExitCode::FAILURE;
          }
      }
      let result = if cli.pager {
          paged(&cli)
      } else {
          let mut out = BufWriter::new(io::stdout().lock());
          run(&cli, &mut out).and_then(|code| out.flush().map(|()| code))
      };
      match result {
          Ok(code) if code == ExitCode::SUCCESS && report::any_skipped() => ExitCode::from(SKIPPED),
          Ok(code) => code,
          // whatever reads the output stopped reading, as `head` does once it has its lines
          Err(e) if e.kind() == io::ErrorKind::BrokenPipe => ExitCode::SUCCESS,
          Err(e) => {
              report::error(e);
              ExitCode::FAILURE
          }
      }
  }

  /// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
  /// that isn't set, and waits for the pager to quit.
  fn paged(cli: &Cli) -> io::Result<ExitCode> {
      let pager = env::var("PAGER").unwrap_or_default();
      let mut words = pager.split_whitespace();
      let program = words.next().unwrap_or("less");
      let mut child = process::Command::new(program)
          .args(words)
          .stdin(Stdio::piped())
          .spawn()
          .map_err(|e| io::Error::new(e.kind(), format!("can't run the pager, {program}: {e}")))?;
      let mut out = BufWriter::new(child.stdin.take().expect("stdin is piped"));
      let written = run(cli, &mut out).and_then(|code| out.flush().map(|()| code));
      // closing the pipe ends the pager's input; the terminal is the pager's until it quits
      drop(out);
      child.wait()?;
      written
  }

  /// Runs the command, writes what it prints to `out`, and returns sweep's exit status.
  fn run(cli: &Cli, out: &mut impl Write) -> io::Result<ExitCode> {
      match &cli.command {
          Command::Find { filter, sort, json } => {
              let mut found = walk::find(filter, cli.zero_terminated)?;
              match sort {
                  Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                  Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                  Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
              }
              if *json {
                  print_json(&found, out)?;
                  return Ok(ExitCode::SUCCESS);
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
          Command::Stats {
              filter,
              output,
              json,
          } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              match output {
                  Some(path) if path != Path::new("-") => {
                      let file = File::create(path).map_err(|e| {
                          io::Error::new(e.kind(), format!("{}: {e}", path.display()))
                      })?;
                      let mut file = BufWriter::new(file);
                      stats::print(&found, *json, &mut file)?;
                      // a BufWriter's drop ignores an error writing out what's left; flush reports it
                      file.flush()?;
                  }
                  _ => stats::print(&found, *json, out)?,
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
              // from here on, Ctrl-C lets the file being cleaned finish, and stops the clean there
              interrupt::catch()?;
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
              if interrupt::requested() {
                  // the lines above are in out's buffer: they go first, then the message
                  out.flush()?;
                  let left = found.len() - count;
                  report::error(format!("interrupted, {} not cleaned", show::files(left)));
                  return Ok(ExitCode::from(INTERRUPTED));
              }
          }
          Command::Exec { filter, command } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              return exec(command, &found);
          }
          Command::Completions { shell } => {
              // generate panics when it can't write; writing to a Vec can't fail, and write_all
              // returns an error as every other write here does
              let mut script = Vec::new();
              clap_complete::generate(*shell, &mut Cli::command(), "sweep", &mut script);
              out.write_all(&script)?;
          }
          Command::Man { dir } => {
              fs::create_dir_all(dir)
                  .and_then(|()| clap_mangen::generate_to(Cli::command(), dir))
                  .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", dir.display())))?;
          }
      }
      Ok(ExitCode::SUCCESS)
  }

  /// Runs the command once, with the files' paths after its own arguments, and returns the exit status
  /// to end with, as `env` does: the command's own, or 128 and the signal's number when a signal ended
  /// it, or 127 when it can't be found, or 126 when it can't be run. With no files, it isn't run at
  /// all. While it runs, Ctrl-C is the command's to handle.
  fn exec(command: &[OsString], found: &[Found]) -> io::Result<ExitCode> {
      let (program, args) = command.split_first().expect("clap requires a command");
      if found.is_empty() {
          return Ok(ExitCode::SUCCESS);
      }
      // the terminal sends Ctrl-C to the command too: sweep waits to see what the command does
      interrupt::catch()?;
      let status = process::Command::new(program)
          .args(args)
          .args(found.iter().map(|f| &f.path))
          .status();
      let status = match status {
          Ok(status) => status,
          Err(e) => {
              report::error(format!("{}: {e}", program.display()));
              let code = if e.kind() == io::ErrorKind::NotFound {
                  127
              } else {
                  126
              };
              return Ok(ExitCode::from(code));
          }
      };
      if let Some(code) = status.code() {
          // the command has said what went wrong, if anything did; on Unix, a status is 0 to 255
          return Ok(ExitCode::from(code as u8));
      }
      // a signal ended the command, which had no chance to say so
      report::error(format!("{}: {status}", program.display()));
      let signal = status.signal().unwrap_or_default();
      Ok(ExitCode::from(128 + signal as u8))
  }

  /// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
  /// at a time.
  fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
      for f in found {
          serde_json::to_writer(&mut *out, &json::Entry::from(f))?;
          out.write_all(b"\n")?;
      }
      Ok(())
  }

  /// The trash directory when there's no `--trash-dir`: `trash` in sweep's data directory, which is
  /// `sweep` in `$XDG_DATA_HOME`, or in `~/.local/share` when that isn't set or isn't absolute.
  fn default_trash() -> PathBuf {
      config::dirs()
          .map(|dirs| dirs.data_dir().join("trash"))
          .unwrap_or_default()
  }
  RS
```

```task
id: config-color
title: Colour from the config file
goal: |
  `--color` has to be typed on every run. Let the config file set it once, in `~/lab/sweep`'s `src/cli.rs`, `src/config.rs` and `src/main.rs`:

  - `color = "auto"`, `"always"` or `"never"` in the config file does what `--color` with that value does, when the command line has no `--color`.
  - `--color` on the command line wins over the file. With neither, `sweep` uses `auto`, as it does now.
  - Any other value is an error that names the config file and the value, with exit status 1.
  - `sweep -h` still lists `--color <WHEN>`, with `[possible values: auto, always, never]`.

  `cargo test` still passes.
hints:
  - "With `default_value_t`, `cli.color` is `Auto` both when `--color auto` is typed and when there's no `--color` at all, so the file can't tell when to step in. An `Option` with no default is `None` only when the flag isn't there."
  - "clap's `ColorChoice` doesn't implement `Deserialize`. An enum of your own can derive both `ValueEnum` and `Deserialize`, with `#[serde(rename_all = \"lowercase\")]`, so the same three values work in both places, and serde rejects any other."
  - "`apply` takes the config by value, so take the colour out first. Setting the colour from `--color` before the file is read means a mistake in the file is reported as `--color` asks; set it again when the file has a colour and the command line doesn't."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 13
checks:
  - name: "The config file's `color` is used when there's no `--color`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/none
      for w in auto always never sometimes; do mkdir -p $C/$w/sweep; printf 'color = "%s"\n' $w > $C/$w/sweep/config.toml; done
      unset SWEEP_CONFIG NO_COLOR CLICOLOR_FORCE
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$(XDG_CONFIG_HOME=$C/always $b stats /var/tmp/sweep-nope 2>&1)"
      has "$(XDG_CONFIG_HOME=$C/never TERM=xterm-256color script -qc "$b stats /var/tmp/sweep-nope" /dev/null 2>&1)"
    expect: "colour\nplain"
    timeout: 180
  - name: "`--color` wins over the file"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/none
      for w in auto always never sometimes; do mkdir -p $C/$w/sweep; printf 'color = "%s"\n' $w > $C/$w/sweep/config.toml; done
      unset SWEEP_CONFIG NO_COLOR CLICOLOR_FORCE
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$(XDG_CONFIG_HOME=$C/always $b --color never stats /var/tmp/sweep-nope 2>&1)"
      has "$(XDG_CONFIG_HOME=$C/never $b stats --color always /var/tmp/sweep-nope 2>&1)"
    expect: "plain\ncolour"
    timeout: 180
  - name: "With neither, or with `auto` in the file, the terminal decides, as before"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/none
      for w in auto always never sometimes; do mkdir -p $C/$w/sweep; printf 'color = "%s"\n' $w > $C/$w/sweep/config.toml; done
      unset SWEEP_CONFIG NO_COLOR CLICOLOR_FORCE
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$(XDG_CONFIG_HOME=$C/none $b stats /var/tmp/sweep-nope 2>&1)"
      has "$(XDG_CONFIG_HOME=$C/none TERM=xterm-256color script -qc "$b stats /var/tmp/sweep-nope" /dev/null 2>&1)"
      has "$(XDG_CONFIG_HOME=$C/auto $b stats /var/tmp/sweep-nope 2>&1)"
      has "$(XDG_CONFIG_HOME=$C/auto TERM=xterm-256color script -qc "$b stats /var/tmp/sweep-nope" /dev/null 2>&1)"
    expect: "plain\ncolour\nplain\ncolour"
    timeout: 180
  - name: "Any other value is an error that names the file and the value"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      C=/var/tmp/sweep-cf; rm -rf $C; mkdir -p $C/none
      for w in auto always never sometimes; do mkdir -p $C/$w/sweep; printf 'color = "%s"\n' $w > $C/$w/sweep/config.toml; done
      unset SWEEP_CONFIG NO_COLOR CLICOLOR_FORCE
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      XDG_CONFIG_HOME=$C/sometimes $b stats $C/none > /dev/null 2> $C/err; st=$?
      case $(cat $C/err) in *"$C/sometimes/sweep/config.toml"*sometimes*) echo "names the file and the value, exit status $st" ;; *) echo "exit status $st, the error: $(cat $C/err)" ;; esac
    expect: "names the file and the value, exit status 1"
    timeout: 180
  - name: "`sweep -h` still lists `--color <WHEN>` and its values"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b -h | grep -o -E -e '--color <WHEN>|\[possible values: auto, always, never\]'
    expect: "--color <WHEN>\n[possible values: auto, always, never]"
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
  cat > src/cli.rs <<'RS'
  //! The command line: sweep's arguments, and how they're parsed.

  use std::ffi::OsString;
  use std::path::PathBuf;
  use std::time::Duration;

  use clap::error::ErrorKind;
  use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum, ValueHint};
  use serde::Deserialize;

  /// What `--help` says after the options: what sweep's exit status means.
  const EXIT_STATUS: &str = "\
  Exit status:
    0    sweep did everything it was asked to
    1    an error stopped sweep
    2    the command line was wrong
    3    sweep finished, but skipped files it couldn't read or clean
    130  Ctrl-C stopped sweep";

  /// Find the files that clutter a directory tree, and clean them up.
  #[derive(Debug, Parser)]
  #[command(version, about, after_help = EXIT_STATUS)]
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

      /// Send the output through a pager: $PAGER, or less when that isn't set
      #[arg(long, global = true)]
      pub pager: bool,

      /// When to colour sweep's messages; without it, the config file's color, or else auto
      #[arg(long, global = true, value_enum, value_name = "WHEN")]
      pub color: Option<Color>,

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

          /// Print each file as a line of JSON, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Count the files that match, and add up their sizes, by extension
      Stats {
          #[command(flatten)]
          filter: Filter,

          /// Write the counts to FILE instead of standard output; - is standard output
          #[arg(short, long, value_name = "FILE")]
          output: Option<PathBuf>,

          /// Print the counts as one JSON object, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Move the files that match to the trash
      Clean {
          #[command(flatten)]
          filter: Filter,

          /// Delete the files instead of moving them to the trash
          #[arg(long, requires = "yes")]
          delete: bool,

          /// Move the files to this directory instead of the trash; without it, SWEEP_TRASH_DIR or
          /// the config file's trash-dir does the same
          #[arg(long, value_name = "DIR", conflicts_with = "delete")]
          trash_dir: Option<PathBuf>,

          /// Don't ask before deleting: --delete needs it
          #[arg(short, long)]
          yes: bool,

          /// Say what would be cleaned, and clean nothing
          #[arg(short = 'n', long)]
          dry_run: bool,
      },
      /// Run a command on the files that match, with their paths after the command's own arguments
      Exec {
          #[command(flatten)]
          filter: Filter,

          /// The command to run, and its arguments, after --
          #[arg(last = true, required = true, value_name = "COMMAND")]
          command: Vec<OsString>,
      },
      /// Print a script that completes sweep's arguments in SHELL, for SHELL to load
      Completions {
          /// The shell to complete in
          shell: clap_complete::Shell,
      },
      /// Write sweep's man pages to DIR: sweep.1, and one for each command
      Man {
          /// The directory to write them to, like ~/.cargo/share/man/man1
          #[arg(value_name = "DIR", value_hint = ValueHint::DirPath)]
          dir: PathBuf,
      },
  }

  /// Which files match: the options `find`, `stats`, `clean` and `exec` share.
  #[derive(Debug, Args)]
  pub struct Filter {
      /// The directories to search
      #[arg(default_value = ".")]
      pub paths: Vec<PathBuf>,

      /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
      #[arg(long, value_name = "FILE", conflicts_with = "paths")]
      pub from: Option<PathBuf>,

      /// Only files that match one of the rules in FILE, a TOML file of named filters
      #[arg(long, value_name = "FILE")]
      pub rules: Option<PathBuf>,

      /// Only files that git ignores, asking git in each directory searched
      #[arg(long, conflicts_with = "from")]
      pub ignored: bool,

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

  /// When to colour sweep's messages: `--color WHEN` on the command line, and `color = "WHEN"` in the
  /// config file.
  #[derive(Clone, Copy, Debug, ValueEnum, Deserialize)]
  #[serde(rename_all = "lowercase")]
  pub enum Color {
      /// When standard error is a terminal that shows colour
      Auto,
      /// Always
      Always,
      /// Never
      Never,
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
  pub fn parse_size(s: &str) -> Result<u64, String> {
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
  pub fn parse_age(s: &str) -> Result<Duration, String> {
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
      /// Which files the command works on: `completions` and `man` work on none.
      fn filter(&self) -> Option<&Filter> {
          match self {
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Clean { filter, .. }
              | Command::Exec { filter, .. } => Some(filter),
              Command::Completions { .. } | Command::Man { .. } => None,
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
          if let Some(filter) = self.command.filter()
              && let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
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
  cat > src/config.rs <<'RS'
  //! The config file: settings for every run, in `config.toml` in sweep's config directory.

  use std::env;
  use std::fs;
  use std::io;
  use std::path::PathBuf;

  use directories::ProjectDirs;
  use serde::Deserialize;

  use crate::cli::{Color, Command};

  /// What the config file can set. A key it leaves out is sweep's default, and the command line wins
  /// over the file.
  #[derive(Debug, Default, Deserialize)]
  #[serde(default, rename_all = "kebab-case", deny_unknown_fields)]
  pub struct Config {
      /// Where `clean` moves files, when there's no `--trash-dir` and no `SWEEP_TRASH_DIR`; `~/` in
      /// front is the home directory
      trash_dir: Option<PathBuf>,
      /// Names to skip, as with `-x`, as well as the ones on the command line
      exclude: Vec<String>,
      /// When to colour sweep's messages, when there's no `--color`
      pub color: Option<Color>,
  }

  /// sweep's directories on this system: on Linux, `sweep` in the XDG base directories.
  pub fn dirs() -> Option<ProjectDirs> {
      ProjectDirs::from("", "", "sweep")
  }

  /// Reads the config file, `config.toml` in sweep's config directory. A file that isn't there is an
  /// empty config: sweep works without one.
  pub fn load() -> io::Result<Config> {
      let Some(dirs) = dirs() else {
          return Ok(Config::default());
      };
      let path = dirs.config_dir().join("config.toml");
      let text = match fs::read_to_string(&path) {
          Ok(text) => text,
          Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Config::default()),
          Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
      };
      toml::from_str(&text).map_err(|e| {
          // toml's message ends with a newline, after the line it points at
          let message = format!("{}: {}", path.display(), e.to_string().trim_end());
          io::Error::new(io::ErrorKind::InvalidData, message)
      })
  }

  impl Config {
      /// Adds the file's settings to the command's: its names to skip to the command line's, and a
      /// trash directory, when the command line has none, from `SWEEP_TRASH_DIR` or else the file.
      pub fn apply(self, command: &mut Command) {
          match command {
              Command::Clean {
                  filter, trash_dir, ..
              } => {
                  filter.exclude.extend(self.exclude);
                  if trash_dir.is_none() {
                      *trash_dir = env::var_os("SWEEP_TRASH_DIR")
                          .filter(|dir| !dir.is_empty())
                          .map(PathBuf::from)
                          .or(self.trash_dir.map(expand_home));
                  }
              }
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Exec { filter, .. } => filter.exclude.extend(self.exclude),
              Command::Completions { .. } | Command::Man { .. } => {}
          }
      }
  }

  /// A path from the file with `~` in front of it, which a shell would have expanded: `~/trash` is
  /// `trash` in the home directory.
  fn expand_home(path: PathBuf) -> PathBuf {
      match path.strip_prefix("~") {
          Ok(rest) => env::home_dir().unwrap_or_default().join(rest),
          Err(_) => path,
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn home_is_expanded() {
          let home = env::home_dir().unwrap();
          assert_eq!(expand_home("~/trash".into()), home.join("trash"));
          assert_eq!(
              expand_home("/var/trash".into()),
              PathBuf::from("/var/trash")
          );
          // only ~ itself is the home directory, as `~user` is someone else's
          assert_eq!(
              expand_home("~user/trash".into()),
              PathBuf::from("~user/trash")
          );
      }

      #[test]
      fn unknown_keys_are_errors() {
          let e = toml::from_str::<Config>("trash_dir = \"/var/trash\"").unwrap_err();
          assert!(e.to_string().contains("unknown field `trash_dir`"), "{e}");
      }
  }
  RS
  cat > src/main.rs <<'RS'
  //! sweep: finds the files that clutter a directory tree, and cleans them up.

  mod clean;
  mod cli;
  mod config;
  mod git;
  mod interrupt;
  mod json;
  mod report;
  mod rules;
  mod show;
  mod stats;
  mod walk;

  use std::cmp::Reverse;
  use std::env;
  use std::ffi::OsString;
  use std::fs::{self, File};
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::os::unix::process::ExitStatusExt;
  use std::path::{Path, PathBuf};
  use std::process::{self, ExitCode, Stdio};
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::{CommandFactory, Parser};

  use crate::cli::{Cli, Color, Command, Sort};
  use crate::walk::Found;

  /// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
  /// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
  const SKIPPED: u8 = 3;

  /// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
  /// reports for a program that SIGINT ended.
  const INTERRUPTED: u8 = 130;

  fn main() -> ExitCode {
      let mut cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      // --color, when it's there, decides how a mistake in the config file looks
      set_color(cli.color.unwrap_or(Color::Auto));
      // the config file fills in what the command line leaves out
      let config = match config::load() {
          Ok(config) => config,
          Err(e) => {
              report::error(e);
              return ExitCode::FAILURE;
          }
      };
      if cli.color.is_none()
          && let Some(color) = config.color
      {
          set_color(color);
      }
      config.apply(&mut cli.command);
      let result = if cli.pager {
          paged(&cli)
      } else {
          let mut out = BufWriter::new(io::stdout().lock());
          run(&cli, &mut out).and_then(|code| out.flush().map(|()| code))
      };
      match result {
          Ok(code) if code == ExitCode::SUCCESS && report::any_skipped() => ExitCode::from(SKIPPED),
          Ok(code) => code,
          // whatever reads the output stopped reading, as `head` does once it has its lines
          Err(e) if e.kind() == io::ErrorKind::BrokenPipe => ExitCode::SUCCESS,
          Err(e) => {
              report::error(e);
              ExitCode::FAILURE
          }
      }
  }

  /// Sets when sweep's messages are in colour: anstream's macros, which `report::error` uses, read a
  /// choice that the whole program shares.
  fn set_color(color: Color) {
      anstream::ColorChoice::write_global(match color {
          Color::Auto => anstream::ColorChoice::Auto,
          Color::Always => anstream::ColorChoice::Always,
          Color::Never => anstream::ColorChoice::Never,
      });
  }

  /// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
  /// that isn't set, and waits for the pager to quit.
  fn paged(cli: &Cli) -> io::Result<ExitCode> {
      let pager = env::var("PAGER").unwrap_or_default();
      let mut words = pager.split_whitespace();
      let program = words.next().unwrap_or("less");
      let mut child = process::Command::new(program)
          .args(words)
          .stdin(Stdio::piped())
          .spawn()
          .map_err(|e| io::Error::new(e.kind(), format!("can't run the pager, {program}: {e}")))?;
      let mut out = BufWriter::new(child.stdin.take().expect("stdin is piped"));
      let written = run(cli, &mut out).and_then(|code| out.flush().map(|()| code));
      // closing the pipe ends the pager's input; the terminal is the pager's until it quits
      drop(out);
      child.wait()?;
      written
  }

  /// Runs the command, writes what it prints to `out`, and returns sweep's exit status.
  fn run(cli: &Cli, out: &mut impl Write) -> io::Result<ExitCode> {
      match &cli.command {
          Command::Find { filter, sort, json } => {
              let mut found = walk::find(filter, cli.zero_terminated)?;
              match sort {
                  Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                  Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                  Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
              }
              if *json {
                  print_json(&found, out)?;
                  return Ok(ExitCode::SUCCESS);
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
          Command::Stats {
              filter,
              output,
              json,
          } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              match output {
                  Some(path) if path != Path::new("-") => {
                      let file = File::create(path).map_err(|e| {
                          io::Error::new(e.kind(), format!("{}: {e}", path.display()))
                      })?;
                      let mut file = BufWriter::new(file);
                      stats::print(&found, *json, &mut file)?;
                      // a BufWriter's drop ignores an error writing out what's left; flush reports it
                      file.flush()?;
                  }
                  _ => stats::print(&found, *json, out)?,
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
              // from here on, Ctrl-C lets the file being cleaned finish, and stops the clean there
              interrupt::catch()?;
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
              if interrupt::requested() {
                  // the lines above are in out's buffer: they go first, then the message
                  out.flush()?;
                  let left = found.len() - count;
                  report::error(format!("interrupted, {} not cleaned", show::files(left)));
                  return Ok(ExitCode::from(INTERRUPTED));
              }
          }
          Command::Exec { filter, command } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              return exec(command, &found);
          }
          Command::Completions { shell } => {
              // generate panics when it can't write; writing to a Vec can't fail, and write_all
              // returns an error as every other write here does
              let mut script = Vec::new();
              clap_complete::generate(*shell, &mut Cli::command(), "sweep", &mut script);
              out.write_all(&script)?;
          }
          Command::Man { dir } => {
              fs::create_dir_all(dir)
                  .and_then(|()| clap_mangen::generate_to(Cli::command(), dir))
                  .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", dir.display())))?;
          }
      }
      Ok(ExitCode::SUCCESS)
  }

  /// Runs the command once, with the files' paths after its own arguments, and returns the exit status
  /// to end with, as `env` does: the command's own, or 128 and the signal's number when a signal ended
  /// it, or 127 when it can't be found, or 126 when it can't be run. With no files, it isn't run at
  /// all. While it runs, Ctrl-C is the command's to handle.
  fn exec(command: &[OsString], found: &[Found]) -> io::Result<ExitCode> {
      let (program, args) = command.split_first().expect("clap requires a command");
      if found.is_empty() {
          return Ok(ExitCode::SUCCESS);
      }
      // the terminal sends Ctrl-C to the command too: sweep waits to see what the command does
      interrupt::catch()?;
      let status = process::Command::new(program)
          .args(args)
          .args(found.iter().map(|f| &f.path))
          .status();
      let status = match status {
          Ok(status) => status,
          Err(e) => {
              report::error(format!("{}: {e}", program.display()));
              let code = if e.kind() == io::ErrorKind::NotFound {
                  127
              } else {
                  126
              };
              return Ok(ExitCode::from(code));
          }
      };
      if let Some(code) = status.code() {
          // the command has said what went wrong, if anything did; on Unix, a status is 0 to 255
          return Ok(ExitCode::from(code as u8));
      }
      // a signal ended the command, which had no chance to say so
      report::error(format!("{}: {status}", program.display()));
      let signal = status.signal().unwrap_or_default();
      Ok(ExitCode::from(128 + signal as u8))
  }

  /// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
  /// at a time.
  fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
      for f in found {
          serde_json::to_writer(&mut *out, &json::Entry::from(f))?;
          out.write_all(b"\n")?;
      }
      Ok(())
  }

  /// The trash directory when there's no `--trash-dir`: `trash` in sweep's data directory, which is
  /// `sweep` in `$XDG_DATA_HOME`, or in `~/.local/share` when that isn't set or isn't absolute.
  fn default_trash() -> PathBuf {
      config::dirs()
          .map(|dirs| dirs.data_dir().join("trash"))
          .unwrap_or_default()
  }
  RS
```
