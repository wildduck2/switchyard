---
id: signals-exit-codes-and-output
title: "Signals, exit codes and output"
summary: "A command line program talks to two audiences at once: the person at the terminal, and the program or script that runs it. This lesson looks at the ways a Rust program can end and the exit status each one gives, gives `sweep` exit statuses that a script can act on and lists them in `--help`, makes Ctrl-C stop a clean between two files with a summary instead of in the middle of one, colours `sweep`'s messages only when they go to a terminal that shows colour, draws a progress bar for a long clean, and checks that the JSON on standard output stays clean for the programs that read it."
minutes: 60
objectives:
  - "Say how `return` from `main`, `process::exit`, a panic and a `Result` from `main` each end a program, and which of them run destructors"
  - "Choose exit statuses with `ExitCode`, keep each one's meaning stable, and document them in `--help`"
  - "Handle Ctrl-C with the `ctrlc` crate: set a flag, stop at a safe point, and exit with 130, and let a second Ctrl-C end the program at once"
  - "Tell a terminal from a pipe with `IsTerminal`, and colour messages with `anstream` and `anstyle` so that pipes, `NO_COLOR` and `CLICOLOR_FORCE` are respected"
  - "Draw a progress bar with `indicatif` that hides itself when standard error isn't a terminal, and print messages around it with `suspend`"
sources:
  - title: "Struct std::process::ExitCode"
    url: https://doc.rust-lang.org/std/process/struct.ExitCode.html
  - title: "Function std::process::exit"
    url: https://doc.rust-lang.org/std/process/fn.exit.html
  - title: "Trait std::process::Termination"
    url: https://doc.rust-lang.org/std/process/trait.Termination.html
  - title: "Trait std::io::IsTerminal"
    url: https://doc.rust-lang.org/std/io/trait.IsTerminal.html
  - title: "Crate ctrlc"
    url: https://docs.rs/ctrlc/latest/ctrlc/
  - title: "Crate anstream"
    url: https://docs.rs/anstream/latest/anstream/
  - title: "Struct anstyle::Style"
    url: https://docs.rs/anstyle/latest/anstyle/struct.Style.html
  - title: "Crate indicatif"
    url: https://docs.rs/indicatif/latest/indicatif/
  - title: "Bash Reference Manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
  - title: "Bash Reference Manual: Signals"
    url: https://www.gnu.org/software/bash/manual/html_node/Signals.html
resources:
  - title: "Command Line Applications in Rust: Signal handling"
    url: https://rust-cli.github.io/book/in-depth/signals.html
    kind: guide
    note: "The CLI book on signals: `ctrlc` with a flag, `signal-hook` for signals other than SIGINT, channels, and what to do about a second Ctrl-C."
  - title: "Command Line Applications in Rust: Exit codes"
    url: https://rust-cli.github.io/book/in-depth/exit-code.html
    kind: guide
    note: "The CLI book on exit codes, and the BSD codes from `sysexits.h`, which the `exitcode` crate has as constants."
  - title: "NO_COLOR"
    url: https://no-color.org/
    kind: reference
    note: "The convention `anstream` follows: a `NO_COLOR` that's set and not empty turns colour off, and a program's own options and configuration still win over it."
  - title: "Standard for ANSI Colors in Terminals"
    url: https://bixense.com/clicolors/
    kind: reference
    note: "`CLICOLOR` and `CLICOLOR_FORCE`, and the `--color=WHEN` option with `always`, `never` and `auto` that it suggests programs have."
---
## Two audiences

A command line program has two audiences. A person at a terminal reads its messages, and wants to know what's happening, in a form that's quick to read. A script or another program reads its output and its exit status, and wants text it can parse, and a number that means the same thing every time. This lesson is about both. It starts from `~/lab/sweep` as lesson 5 left it, with both practice tasks done: `sweep exec` runs a command on the files, and `--pager` sends the output through a pager. If you skipped them, their solutions are in lesson 5's practice tasks. In a new terminal, define the alias again, make lesson 2's mess again with its script, and go to `~/lab/sweep`, where this lesson's commands run:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ sh ~/lab/mess.sh
$ cd ~/lab/sweep
```

Every program ends with an exit status, a number that the program that started it reads. Your shell keeps the last one in `$?`. The Bash manual: "Exit statuses fall between 0 and 255, though, as explained below, the shell may use values above 125 specially." And: "For the shell’s purposes, a command which exits with a zero exit status has succeeded." Every other number is a failure, and a program chooses what each one means. Here's what `sweep` says now, in three runs:

```console runnable
$ sweep find ~/lab/mess > /dev/null; echo $?
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
0
$ sweep stats --output /nope/counts.txt ~/lab/mess; echo $?
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
sweep: /nope/counts.txt: No such file or directory (os error 2)
1
$ sweep find --sort big ~/lab/mess; echo $?
error: invalid value 'big' for '--sort <SORT>'
  [possible values: path, size, age]

For more information, try '--help'.
2
```

- `find` on the mess printed a message for the `locked` directory, which it can't read, and listed the rest of the files, into `/dev/null` here. The exit status is 0, the same as for a `find` that read everything. A script that saves the list has no way to tell that it's missing whatever is in `locked`.
- `stats --output` into a directory that doesn't exist printed the same message, then stopped with an error, and exit status 1, from the `process::exit(1)` in `main`.
- `big` isn't one of `--sort`'s values, so clap printed a usage error and exited with 2, as in lesson 1.

So 1 and 2 already mean something. 0 is the trouble: it says both that `sweep` did everything, and that it finished but skipped files.

## How a Rust program ends

A Rust program ends in one of four ways: `main` returns, something calls `process::exit`, a panic reaches the top of the main thread, or `main` returns an `Err`. `examples/exits.rs` ends whichever way its argument says. Before that, it writes a line into a `BufWriter`, which keeps it in its buffer until it's flushed, or dropped:

```console runnable
$ cat examples/exits.rs
//! Ends the way its argument says, with a line in a `BufWriter` that hasn't been written out yet.

use std::env;
use std::io::{self, BufWriter, Write};
use std::process::{self, ExitCode};

fn main() -> ExitCode {
    let how = env::args().nth(1).unwrap_or_default();
    let mut out = BufWriter::new(io::stdout());
    writeln!(out, "a line in the buffer").expect("the buffer has room");
    match how.as_str() {
        "return" => ExitCode::from(3),
        "exit" => process::exit(3),
        "exit-300" => process::exit(300),
        "panic" => panic!("something went wrong"),
        _ => ExitCode::SUCCESS,
    }
}
$ cargo run -q --example exits; echo $?
a line in the buffer
0
$ cargo run -q --example exits -- return; echo $?
a line in the buffer
3
$ cargo run -q --example exits -- exit; echo $?
3
$ cargo run -q --example exits -- exit-300; echo $?
44
$ cargo run -q --example exits -- panic; echo $?

thread 'main' (128777) panicked at examples/exits.rs:15:20:
something went wrong
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
a line in the buffer
101
$ cat examples/result.rs
//! `main` returns a `Result`, and the `?` returns the error from it.

use std::fs::File;
use std::io;

fn main() -> io::Result<()> {
    File::open("/nope/counts.txt")?;
    println!("opened it");
    Ok(())
}
$ cargo run -q --example result; echo $?
Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
1
```

- With no argument, `main` returns `ExitCode::SUCCESS`, and the exit status is 0. `main` can return an `ExitCode` because the type implements `Termination`, "A trait for implementing arbitrary return types in the main function." `()` implements it too, which is what a `main` with no return type returns, and it means success. The line came out: returning from `main` dropped `out`, and a `BufWriter`'s drop writes out what's in its buffer.
- `return` returns `ExitCode::from(3)`, and the status is 3. The line came out, as before.
- `exit` calls `process::exit(3)`. The status is 3, and the line is lost. The docs: "This function will never return and will immediately terminate the current process." And: "no destructors on the current stack or any other thread’s stack will be run". `out` was never dropped, so nothing wrote out its buffer. The docs suggest the alternative: "simply return a type implementing Termination (such as ExitCode or Result) from the main function and avoid this function altogether".
- `exit-300` calls `process::exit(300)`, which takes an `i32`, and the status is 44. On Linux, as the docs say: "On most Unix-like platforms, only the eight least-significant bits are considered." 300 is 256 + 44. `ExitCode::from` takes a `u8`, 0 to 255, so a number that doesn't fit is a compile error instead.
- `panic` panics. Rust's panic message goes to standard error: an empty line, then the thread's name and ID, and the file, line and column of the `panic!`, then the message, and a note about backtraces. The line from the buffer came out after it: a panic unwinds the stack, running destructors on the way, so `out` was dropped, and flushed. The status is 101. The CLI book: "Currently, Rust sets an exit code of 101 when the process panicked."

`examples/result.rs` is the fourth way: `main` returns an `io::Result<()>`, and the `?` returns the error from `File::open` out of `main`:

- `Result<T, E>` implements `Termination` when `E` implements `Debug`. `Ok` exits as `T` says, and `Err` writes `Error: ` and the error, with `{:?}`, to standard error, and exits with 1. `ExitCode::FAILURE`'s docs put it this way: "If you’re only returning this and SUCCESS from main, consider instead returning Err(_) and Ok(()) respectively, which will return the same codes (but will also eprintln! the error)."
- `{:?}` is written for programmers: it showed the `io::Error`'s fields, `Os { code: 2, kind: NotFound, … }`, and nothing about which file. That's fine for a quick tool. It's why `sweep`'s `main` writes its errors itself, with `{}`, after `sweep:`.

## Exit statuses for sweep

`sweep` has four outcomes worth telling apart: 0, it did everything it was asked; 1, an error stopped it; 2, the command line was wrong, which is clap's; and 3, new, it finished, but skipped files it couldn't read or clean. Any number from 3 to 125 would do for that, as long as it means the same thing in every version: a script that checks for 3 breaks when the number changes. The CLI book points to another convention: "The BSD ecosystem has collected a common definition for their exit codes", from BSD's `sysexits.h`, which the `exitcode` crate has as constants, like `USAGE`: "The command was used incorrectly, e.g., with the wrong number of arguments, a bad flag, a bad syntax in a parameter, etc." clap uses 2 for that, as most Unix tools do, and `sweep` keeps it.

To know at the end whether anything was skipped, every place that skips a file has to say so. `src/report.rs` is a module for messages: `skipped` writes one and remembers that a file was skipped, and `error` writes one. `walk.rs` and `clean.rs` call `skipped` where they called `eprintln!`, `main` returns an `ExitCode`, and `--help` lists the statuses:

```console runnable
$ cat src/report.rs
//! Messages for the person running sweep, on standard error.

use std::fmt::Display;
use std::sync::atomic::{AtomicBool, Ordering};

/// Whether sweep has skipped a file it couldn't read or clean.
static SKIPPED: AtomicBool = AtomicBool::new(false);

/// Reports a file that sweep couldn't read or clean, and remembers that it skipped one.
pub fn skipped(message: impl Display) {
    SKIPPED.store(true, Ordering::Relaxed);
    error(message);
}

/// Whether sweep has skipped any files so far.
pub fn any_skipped() -> bool {
    SKIPPED.load(Ordering::Relaxed)
}

/// Writes a message to standard error, after `sweep:`.
pub fn error(message: impl Display) {
    eprintln!("sweep: {message}");
}
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 23:58:47.409755006 +0000
+++ src/walk.rs	2026-10-15 23:58:47.434755006 +0000
@@ -11,8 +11,8 @@
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
-use crate::git;
 use crate::rules::Rules;
+use crate::{git, report};
 
 /// A file that matched, with what the filters found out about it.
 #[derive(Debug)]
@@ -62,7 +62,7 @@
             match entry.and_then(|e| filter.check(&e)) {
                 Ok(Some(f)) => found.push(f),
                 Ok(None) => {}
-                Err(e) => eprintln!("sweep: {e}"),
+                Err(e) => report::skipped(e),
             }
         }
     }
@@ -88,7 +88,7 @@
                 }
             }
             Ok(_) => {}
-            Err(e) => eprintln!("sweep: {}: {e}", path.display()),
+            Err(e) => report::skipped(format!("{}: {e}", path.display())),
         }
     }
     Ok(found)
$ diff -u /var/tmp/clean-before.rs src/clean.rs
--- /var/tmp/clean-before.rs	2026-10-15 23:58:47.437755006 +0000
+++ src/clean.rs	2026-10-15 23:58:47.445755006 +0000
@@ -4,6 +4,7 @@
 use std::io::{self, Write};
 use std::path::{Path, PathBuf};
 
+use crate::report;
 use crate::walk::Found;
 
 /// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` writes to
@@ -37,7 +38,7 @@
                 count += 1;
                 bytes += f.size;
             }
-            Err(e) => eprintln!("sweep: {}: {e}", f.path.display()),
+            Err(e) => report::skipped(format!("{}: {e}", f.path.display())),
         }
     }
     Ok((count, bytes))
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 23:58:47.447755006 +0000
+++ src/main.rs	2026-10-15 23:58:47.485755006 +0000
@@ -4,6 +4,7 @@
 mod cli;
 mod git;
 mod json;
+mod report;
 mod rules;
 mod show;
 mod stats;
@@ -16,7 +17,7 @@
 use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::path::{Path, PathBuf};
-use std::process::{self, Stdio};
+use std::process::{self, ExitCode, Stdio};
 use std::time::{SystemTime, UNIX_EPOCH};
 
 use clap::Parser;
@@ -24,28 +25,33 @@
 use crate::cli::{Cli, Command, Sort};
 use crate::walk::Found;
 
-fn main() {
+/// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
+/// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
+const SKIPPED: u8 = 3;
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
@@ -55,15 +61,15 @@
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
@@ -73,7 +79,8 @@
                 Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
             }
             if *json {
-                return print_json(&found, out);
+                print_json(&found, out)?;
+                return Ok(ExitCode::SUCCESS);
             }
             // with -z, each path is written as its bytes and ends with a NUL, for programs to read
             let end = if cli.zero_terminated { b'\0' } else { b'\n' };
@@ -150,7 +157,7 @@
             exec(command, &found)?;
         }
     }
-    Ok(())
+    Ok(ExitCode::SUCCESS)
 }
 
 /// Runs the command once, with the files' paths after its own arguments; with no files, it isn't
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 23:58:47.487755006 +0000
+++ src/cli.rs	2026-10-15 23:58:47.491755006 +0000
@@ -7,9 +7,17 @@
 use clap::error::ErrorKind;
 use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};
 
+/// What `--help` says after the options: what sweep's exit status means.
+const EXIT_STATUS: &str = "\
+Exit status:
+  0    sweep did everything it was asked to
+  1    an error stopped sweep
+  2    the command line was wrong
+  3    sweep finished, but skipped files it couldn't read or clean";
+
 /// Find the files that clutter a directory tree, and clean them up.
 #[derive(Debug, Parser)]
-#[command(version, about)]
+#[command(version, about, after_help = EXIT_STATUS)]
 pub struct Cli {
     /// Say more about what's happening; repeat for more
     #[arg(short, long, action = clap::ArgAction::Count, global = true)]
$ sweep find ~/lab/mess > /dev/null; echo $?
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
3
$ sweep find -x locked ~/lab/mess > /dev/null; echo $?
0
$ sweep stats --output /nope/counts.txt ~/lab/mess; echo $?
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
sweep: /nope/counts.txt: No such file or directory (os error 2)
1
$ sweep --help | tail -n 7
  -V, --version          Print version

Exit status:
  0    sweep did everything it was asked to
  1    an error stopped sweep
  2    the command line was wrong
  3    sweep finished, but skipped files it couldn't read or clean
```

- `SKIPPED` is a `static`: one value for the whole program, which any function can reach. A plain `static` can't be changed, and a `static mut` can only be changed in `unsafe` code, since two threads could change it at once. An `AtomicBool` can be changed through a shared reference, from any thread, safely, which is what atomics, from [[concurrency]], are for. `Ordering::Relaxed` is enough: the flag is all that's shared, and no other data has to be seen along with it.
- `skipped` and `error` take `impl Display`, so a caller passes an error, as `walk.rs` does with `e`, or a `String` from `format!`, when the path goes in front.
- rustfmt merged the two `use crate::` lines in `walk.rs` into `use crate::{git, report};`.
- `main` returns an `ExitCode`. `run` and `paged` return an `io::Result<ExitCode>`: the exit status when nothing went wrong, or the error. `and_then(|code| out.flush().map(|()| code))` flushes, and keeps the status. Each of `run`'s arms ends with `Ok(ExitCode::SUCCESS)` for now, and `--json`'s early `return` needs it too.
- In `main`, the first arm turns success into `SKIPPED` when `report::any_skipped()`. `ExitCode` has no way to read its number back, but: "This type does provide PartialEq for comparison". An error still prints and returns `ExitCode::FAILURE`, 1, now instead of calling `process::exit(1)`, so destructors run on the way out.
- `after_help` is text that `--help` writes after the options. The `\` at the end of the string's first line leaves that newline out of the string, so the text starts at `Exit status:`.

Now `find` on the mess exits with 3. With `-x locked`, which leaves the directory out, nothing is skipped, and it's 0. `stats` into `/nope` skipped `locked` too, but an error stopped it, and that's 1. The last lines of `--help` are the new list.

## Ctrl-C

A `clean` of the mess takes no time. To see what Ctrl-C does in the middle of one, `sweep` needs a lot of files. Save this script as `~/lab/huge.sh`, run it, check that `stats` counts 300000 empty files, and clean them into a trash directory of their own, `~/lab/huge-trash`. Press Ctrl-C a second or so after the clean starts:

```console runnable
$ cat ~/lab/huge.sh
# huge.sh: makes ~/lab/huge, 300 directories of 1000 empty .tmp files each, for a clean that takes
# a few seconds, and removes ~/lab/huge-trash, the trash the lesson cleans it into
rm -rf ~/lab/huge ~/lab/huge-trash
for d in $(seq 300); do
  mkdir -p ~/lab/huge/$d
  seq -f "$HOME/lab/huge/$d/%g.tmp" 1000 | xargs touch
done
$ sh ~/lab/huge.sh
$ sweep stats ~/lab/huge
tmp      300000      0
total    300000      0
$ sweep clean -e tmp --trash-dir ~/lab/huge-trash ~/lab/huge
^C
$ echo $?
130
$ ls ~/lab/huge-trash
1792108731
$ find ~/lab/huge-trash -type f | wc -l
26126
$ find ~/lab/huge -type f | wc -l
273874
```

- `seq -f "$HOME/lab/huge/$d/%g.tmp" 1000` writes 1000 paths, with each number in place of `%g`, and `xargs touch` makes the files, many to a `touch`.
- `^C` is the terminal, showing the key. The terminal turns Ctrl-C into the signal `SIGINT`, and, as the Bash manual puts it, "sends SIGINT to all processes in that process group": the programs running in the foreground.
- `sweep` had no handler for `SIGINT`, so the signal's default action ended it, on the spot. A shell reports a program that a signal ended as 128 plus the signal's number: "When a command terminates on a fatal signal whose number is N, Bash uses the value 128+N as the exit status." `SIGINT` is signal 2, so zsh's `$?` is 130 too.
- Moving a file is one `rename`, which the system does completely or not at all, so no file was lost or half moved: the two counts add up to 300000. Yours will differ: they depend on when you pressed the key. But `sweep` never wrote its summary. Without looking, you can't tell how many files moved, or where to. A program that writes two files that belong together, or a file and a record of it, could be stopped between the two.

## Catching Ctrl-C

The `ctrlc` crate runs a function of yours when Ctrl-C comes, instead of the default action: "Setting a handler will start a new dedicated signal handling thread where we execute the handler each time we receive a Ctrl+C signal." So the handler is ordinary Rust code, running on a thread of its own. The CLI book's advice on what it should do: "it’s a good idea to instead set a variable in the signal handler that you then check in various places in your program." `sweep` will set a flag, check it before each file it cleans, and stop there, with its summary. Add the crate, write `src/interrupt.rs`, and use it in `clean.rs` and `main.rs`:

```console runnable
$ cargo add ctrlc
    Updating crates.io index
      Adding ctrlc v3.5.2 to dependencies
             Features:
             - termination
    Updating crates.io index
     Locking 10 packages to highest Rust 1.99.0 compatible versions
      Adding bitflags v2.13.2
      Adding block2 v0.6.2
      Adding cfg-if v1.0.5
      Adding cfg_aliases v0.2.2
      Adding ctrlc v3.5.2
      Adding dispatch2 v0.3.1
      Adding libc v0.2.190
      Adding nix v0.31.3
      Adding objc2 v0.6.5
      Adding objc2-encode v4.1.0
$ cat src/interrupt.rs
//! Ctrl-C: the first asks sweep to stop when it next can, and a second stops it at once.

use std::io;
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};

/// Whether Ctrl-C has been pressed since `catch`.
static REQUESTED: AtomicBool = AtomicBool::new(false);

/// From now on, Ctrl-C asks sweep to stop instead of ending it; `requested` says whether it has.
pub fn catch() -> io::Result<()> {
    ctrlc::set_handler(|| {
        // swap returns what the flag was: true when this is the second Ctrl-C
        if REQUESTED.swap(true, Ordering::Relaxed) {
            process::exit(crate::INTERRUPTED.into());
        }
    })
    .map_err(io::Error::other)
}

/// Whether Ctrl-C has asked sweep to stop.
pub fn requested() -> bool {
    REQUESTED.load(Ordering::Relaxed)
}
$ diff -u /var/tmp/clean-before.rs src/clean.rs
--- /var/tmp/clean-before.rs	2026-10-15 23:58:52.911755009 +0000
+++ src/clean.rs	2026-10-15 23:58:52.943755009 +0000
@@ -4,8 +4,8 @@
 use std::io::{self, Write};
 use std::path::{Path, PathBuf};
 
-use crate::report;
 use crate::walk::Found;
+use crate::{interrupt, report};
 
 /// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` writes to
 /// `out` what it would do. Returns how many files it cleaned and their total size. A file it can't
@@ -18,6 +18,10 @@
 ) -> io::Result<(usize, u64)> {
     let (mut count, mut bytes) = (0, 0);
     for f in found {
+        // Ctrl-C stops the clean between two files, never in the middle of one
+        if interrupt::requested() {
+            break;
+        }
         let done = match trash {
             Some(run) => match destination(run, &f.path) {
                 Ok(to) if dry_run => {
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 23:58:52.945755009 +0000
+++ src/main.rs	2026-10-15 23:58:52.973755009 +0000
@@ -3,6 +3,7 @@
 mod clean;
 mod cli;
 mod git;
+mod interrupt;
 mod json;
 mod report;
 mod rules;
@@ -29,6 +30,10 @@
 /// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
 const SKIPPED: u8 = 3;
 
+/// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
+/// reports for a program that SIGINT ended.
+const INTERRUPTED: u8 = 130;
+
 fn main() -> ExitCode {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
     let result = if cli.pager {
@@ -139,6 +144,8 @@
                     .unwrap_or_default();
                 Some(dir.join(now.as_secs().to_string()))
             };
+            // from here on, Ctrl-C lets the file being cleaned finish, and stops the clean there
+            interrupt::catch()?;
             let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run, out)?;
             let done = match (*dry_run, &trash) {
                 (true, _) => "would clean",
@@ -151,6 +158,13 @@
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
$ sh ~/lab/huge.sh
$ cargo build -q
$ sweep clean -e tmp --trash-dir ~/lab/huge-trash ~/lab/huge
^Cmoved 27286 files, 0
to /home/learner/lab/huge-trash/1792108739
sweep: interrupted, 272714 files not cleaned
$ echo $?
130
$ find ~/lab/huge -type f | wc -l
272714
$ find ~/lab/huge-trash -type f | wc -l
27286
$ sweep clean -e tmp --trash-dir ~/lab/huge-trash ~/lab/huge; echo $?
moved 272714 files, 0
to /home/learner/lab/huge-trash/1792108739
0
```

- `cargo add ctrlc` added version 3.5.2, and 10 packages to `Cargo.lock`, which lists them for every platform: `nix` and `libc` make the system calls on Linux, and `objc2` and `dispatch2` are for macOS, which aren't built here. The feature `termination`, off, would run the handler for `SIGTERM` and `SIGHUP` too: "If this is enabled, the handler specified by set_handler() will be executed for SIGINT, SIGTERM and SIGHUP."
- `REQUESTED` is a flag like `SKIPPED`. `catch` gives `set_handler` a closure, which runs on `ctrlc`'s thread at each Ctrl-C. `swap(true, …)` sets the flag and returns what it was: `false` the first time.
- A second Ctrl-C finds the flag already set, and calls `process::exit` with 130 at once. The CLI book: "Most users will press Ctrl+C, and then give your program a few seconds to exit, or tell them what’s going on. If that doesn’t happen, they will press Ctrl+C again. The typical behavior is to have the application quit immediately." `crate::INTERRUPTED.into()` turns the `u8` into the `i32` that `exit` takes. Nothing is flushed then, which is what someone who pressed twice is asking for.
- `set_handler` returns a `ctrlc::Error` when it fails, and `map_err(io::Error::other)` wraps it in an `io::Error`, for `?` in `run`.
- `set_handler` "Should only be called once, typically at the start of your program." `sweep` calls it once, but not at the start: in the `Clean` arm, after the walk, before the first file moves. Until then, Ctrl-C ends `sweep` at once, as before, which is right when nothing has changed yet. With a handler from the start, Ctrl-C during a long `find` would set a flag that nothing checks, and seem to do nothing.
- In `clean.rs`, the loop checks the flag before each file, so a file is never left half done, and `break`s with the counts so far.
- In `main.rs`, after the summary, `requested()` says whether the clean was stopped. The summary is in `out`'s buffer, and the message goes to standard error, which isn't buffered, so `out.flush()` writes the summary first, to keep the two in order on the terminal. The message says how many files are left, `found.len() - count`, and the exit status is 130, the same number a shell shows when `SIGINT` ends a program, so a script sees 130 either way.

`huge.sh` makes the files again, and `cargo build` first means that the clean starts as soon as you press Enter. Press Ctrl-C once:

- `^C` and `moved …` share a line: the terminal showed `^C` without a newline, and the summary came next. Then the directory, and the message, and exit status 130. The two `find`s count what the summary said.
- Run again, the clean moved the rest. It started in the same second as the first, so its directory has the same name, made from the time.

One difference remains, for scripts. bash, running a script, gets the Ctrl-C too, waits for `sweep` to end, and then decides, as its manual says: "If the command does not terminate due to SIGINT, the program handled the SIGINT itself and did not treat it as a fatal signal." Before, `SIGINT` ended `sweep`, and bash stopped the script. Now `sweep` exits, with 130, and bash goes on to the script's next command, unless the script checks the status, as `set -e` or `sweep clean … || exit` does.

## Terminals and pipes

Who's reading also shows in where the output goes: a terminal, or a pipe or a file. `std::io::IsTerminal` asks, with `is_terminal`, which "Returns true if the descriptor/handle refers to a terminal/tty." `examples/tty.rs` asks about standard output and standard error.

To show here what a terminal gets, these commands run inside `script`. `script -qc COMMAND /dev/null` runs COMMAND with a terminal of its own, a pseudo-terminal, and copies whatever is written to that terminal to its standard output. `-q` leaves out its own lines at the start and end, and `/dev/null` is the file it would keep a copy in. `cat -v` shows the bytes that a terminal acts on as text: `^M` is a carriage return, `\r`, and `^[` is the escape character, ESC. `script` runs COMMAND with your shell, without your aliases, so the commands below run `cargo run` or `target/debug/sweep`. In your own terminal, `sweep` and `cargo run -q --example tty` do the same without `script`:

```console runnable
$ cat examples/tty.rs
//! Says whether standard output and standard error are terminals.

use std::io::{self, IsTerminal};

fn main() {
    println!(
        "stdout: {}, stderr: {}",
        io::stdout().is_terminal(),
        io::stderr().is_terminal()
    );
}
$ script -qc 'cargo run -q --example tty' /dev/null | cat -v
stdout: true, stderr: true^M
$ script -qc 'cargo run -q --example tty | cat' /dev/null | cat -v
stdout: false, stderr: true^M
$ script -qc 'cargo run -q --example tty 2> /dev/null' /dev/null | cat -v
stdout: true, stderr: false^M
```

- On its own, both are the terminal: `true, true`. The `^M` at the end is the terminal too: it turns each `\n` a program writes into `\r\n`, back to the start of the line, then down one.
- With `| cat`, standard output is a pipe, and standard error is still the terminal.
- With `2> /dev/null`, standard error is a file, `/dev/null`, and standard output is the terminal, so the line still reached it.

## Colour

Colour on a terminal is escape codes: bytes starting with ESC, which the terminal acts on instead of showing. In a file, or in another program's input, they're junk in the text. `anstyle` describes a style, and writes its codes. `anstream` has macros like `print!` that write through an `AutoStream`, which passes the codes on to a terminal that shows colour, and removes them otherwise. Its docs list what it does: "Stripping colors for non-terminals" and "Respecting env variables like NO_COLOR or CLICOLOR". clap uses both crates for its own colours. Add them, and make the `sweep:` in front of every message bold and red:

```console runnable
$ cargo add anstream anstyle
    Updating crates.io index
      Adding anstream v1.0.0 to dependencies
             Features:
             + auto
             + wincon
             - test
      Adding anstyle v1.0.14 to dependencies
             Features:
             + std
$ diff -u /var/tmp/report-before.rs src/report.rs
--- /var/tmp/report-before.rs	2026-10-15 23:59:03.557755014 +0000
+++ src/report.rs	2026-10-15 23:59:03.572755014 +0000
@@ -3,6 +3,11 @@
 use std::fmt::Display;
 use std::sync::atomic::{AtomicBool, Ordering};
 
+use anstyle::{AnsiColor, Style};
+
+/// How `sweep:` looks in front of a message: bold and red, like clap's `error:`.
+const PREFIX: Style = AnsiColor::Red.on_default().bold();
+
 /// Whether sweep has skipped a file it couldn't read or clean.
 static SKIPPED: AtomicBool = AtomicBool::new(false);
 
@@ -17,7 +22,8 @@
     SKIPPED.load(Ordering::Relaxed)
 }
 
-/// Writes a message to standard error, after `sweep:`.
+/// Writes a message to standard error, after `sweep:`, which is in colour when standard error is
+/// a terminal that shows colour.
 pub fn error(message: impl Display) {
-    eprintln!("sweep: {message}");
+    anstream::eprintln!("{PREFIX}sweep:{PREFIX:#} {message}");
 }
$ cargo build -q
$ script -qc 'target/debug/sweep find /nope' /dev/null | cat -v
^[[1m^[[31msweep:^[[0m IO error for operation on /nope: No such file or directory (os error 2)^M
$ target/debug/sweep find /nope 2>&1 | cat -v
sweep: IO error for operation on /nope: No such file or directory (os error 2)
$ NO_COLOR=1 script -qc 'target/debug/sweep find /nope' /dev/null | cat -v
sweep: IO error for operation on /nope: No such file or directory (os error 2)^M
$ TERM=dumb script -qc 'target/debug/sweep find /nope' /dev/null | cat -v
sweep: IO error for operation on /nope: No such file or directory (os error 2)^M
$ CLICOLOR_FORCE=1 target/debug/sweep find /nope 2>&1 | cat -v
^[[1m^[[31msweep:^[[0m IO error for operation on /nope: No such file or directory (os error 2)
$ script -qc 'target/debug/sweep find --sort big' /dev/null | cat -v
^[[1m^[[31merror:^[[0m invalid value '^[[33mbig^[[0m' for '^[[1m--sort <SORT>^[[0m'^M
  [possible values: ^[[32mpath^[[0m, ^[[32msize^[[0m, ^[[32mage^[[0m]^M
^M
For more information, try '^[[1m--help^[[0m'.^M
```

- `anstream`'s features `auto`, the choosing, and `wincon`, for old Windows consoles that don't understand the codes, are on by default.
- `PREFIX` is a `const`: `AnsiColor::Red.on_default()` is a `Style` with red text on the terminal's own background, and `.bold()` adds bold. Both are `const fn`s, so the style is made at compile time.
- `{PREFIX}` writes the style's codes, and `{PREFIX:#}` writes the codes that end it: "Using the alternate flag # will render the ANSI reset code, if needed." `#` is `std::fmt`'s alternate flag, as in `{:#?}`.
- `anstream::eprintln!` is `eprintln!`, through an `AutoStream`.

Each run gives `find` a path that doesn't exist, for a message:

- On a terminal: `^[[1m`, bold, and `^[[31m`, red, then `sweep:`, then `^[[0m`, back to normal, then the message. Your own terminal shows `sweep:` in bold red.
- Into a pipe, with `2>&1` so the message goes into it: the same message, with no codes.
- `NO_COLOR=1`, on a terminal: no codes. The convention: a program "should check for a NO_COLOR environment variable that, when present and not an empty string (regardless of its value), prevents the addition of ANSI color." Someone who never wants colour sets it once, in their shell's startup file.
- `TERM=dumb`, on a terminal: no codes. `TERM` names the kind of terminal, and `dumb` is one that understands no escape codes at all. The runner's terminal sets `TERM=xterm-256color`.
- `CLICOLOR_FORCE=1`, into a pipe: colour. The standard that `CLICOLOR_FORCE` comes from says that when it's set, and `NO_COLOR` isn't: "ANSI colors should be enabled no matter what". That's for a pipe into a program that shows colour, like `less -R`.
- clap's usage error, on a terminal: `error:` in bold red, the bad value in yellow, the possible values in green, `--help` in bold. `sweep`'s messages now look like clap's, and follow the same rules.

## A progress bar

The clean of `~/lab/huge` takes a few seconds, and says nothing until it's done. `indicatif` draws progress bars: "Progress bars are manually advanced and by default draw to stderr." Add it, and give `clean` a bar:

```console runnable
$ cargo add indicatif
    Updating crates.io index
      Adding indicatif v0.18.6 to dependencies
             Features:
             + unicode-width
             + wasmbind
             - futures
             - improved_unicode
             - in_memory
             - rayon
             - tokio
             - unicode-segmentation
             - vt100
    Updating crates.io index
     Locking 20 packages to highest Rust 1.99.0 compatible versions
      Adding bumpalo v3.20.3
      Adding console v0.16.6
      Adding encode_unicode v1.0.0
      Adding futures-core v0.3.34
      Adding futures-task v0.3.34
      Adding futures-util v0.3.34
      Adding indicatif v0.18.6
      Adding js-sys v0.3.106
      Adding once_cell v1.21.4
      Adding pin-project-lite v0.2.17
      Adding portable-atomic v1.15.0
      Adding rustversion v1.0.23
      Adding slab v0.4.12
      Adding unicode-width v0.2.2
      Adding unit-prefix v0.5.2
      Adding wasm-bindgen v0.2.129
      Adding wasm-bindgen-macro v0.2.129
      Adding wasm-bindgen-macro-support v0.2.129
      Adding wasm-bindgen-shared v0.2.129
      Adding web-time v1.1.0
$ diff -u /var/tmp/clean-before.rs src/clean.rs
--- /var/tmp/clean-before.rs	2026-10-15 23:59:05.535188000 +0000
+++ src/clean.rs	2026-10-15 23:59:05.554188000 +0000
@@ -4,6 +4,8 @@
 use std::io::{self, Write};
 use std::path::{Path, PathBuf};
 
+use indicatif::{ProgressBar, ProgressStyle};
+
 use crate::walk::Found;
 use crate::{interrupt, report};
 
@@ -17,6 +19,16 @@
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
         // Ctrl-C stops the clean between two files, never in the middle of one
         if interrupt::requested() {
@@ -42,9 +54,12 @@
                 count += 1;
                 bytes += f.size;
             }
-            Err(e) => report::skipped(format!("{}: {e}", f.path.display())),
+            // the message goes where the bar is, and the bar is drawn again below it
+            Err(e) => bar.suspend(|| report::skipped(format!("{}: {e}", f.path.display()))),
         }
+        bar.inc(1);
     }
+    bar.finish_and_clear();
     Ok((count, bytes))
 }
 
$ sh ~/lab/huge.sh
$ cargo build -q
$ script -qc 'target/debug/sweep clean -e tmp --trash-dir ~/lab/huge-trash ~/lab/huge' /dev/null > ~/lab/clean.out
$ tr -s '\r' '\n' < ~/lab/clean.out | cat -v | head -n 3
[>---------------------------------------] 1/300000 files                       
^[[2K[>---------------------------------------] 2/300000 files                       
^[[2K[>---------------------------------------] 3/300000 files                       
$ tr -s '\r' '\n' < ~/lab/clean.out | cat -v | tail -n 4
^[[2K[#######################################>] 293449/300000 files                  
^[[2K[#######################################>] 297856/300000 files                  
^[[2Kmoved 300000 files, 0
to /home/learner/lab/huge-trash/1792108751
$ tr -s '\r' '\n' < ~/lab/clean.out | grep -c files
89
$ sh ~/lab/huge.sh
$ sweep clean -e tmp --trash-dir ~/lab/huge-trash ~/lab/huge 2>&1 | cat -v
moved 300000 files, 0
to /home/learner/lab/huge-trash/1792108758
$ sh ~/lab/mess.sh
$ script -qc 'target/debug/sweep clean -e log -x locked --trash-dir / ~/lab/mess; echo $?' /dev/null | tr -s '\r' '\n' | cat -v
^[[1m^[[31msweep:^[[0m /home/learner/lab/mess/logs/run.log: Permission denied (os error 13)
[----------------------------------------] 0/3 files                            
^[[2K[#############>--------------------------] 1/3 files                            
^[[2K^[[1m^[[31msweep:^[[0m /home/learner/lab/mess/logs/test.log: Permission denied (os error 13)
[#############>--------------------------] 1/3 files                            
^[[2K[##########################>-------------] 2/3 files                            
^[[2K^[[1m^[[31msweep:^[[0m /home/learner/lab/mess/logs/build.log: Permission denied (os error 13)
[##########################>-------------] 2/3 files                            
^[[2K[########################################] 3/3 files                            
^[[2Kmoved 0 files, 0
3
```

- `indicatif` brought 20 packages, among them `console`, which it uses to draw on the terminal, and some for WebAssembly, which aren't built here.
- A dry run writes a line for each file to standard output, which would land in the middle of the bar, so it gets `ProgressBar::hidden()`, a bar that never draws: "This progress bar still responds to API changes but it does not have a length or render in any way."
- `ProgressBar::new` takes the length, the number of files. `ProgressStyle::with_template` takes a template: `{bar:40}` is the bar, 40 columns wide, and `{pos}` and `{len}` are how many files are done, and out of how many. The template is parsed when the program runs, so `with_template` returns a `Result`. This one is fixed text, where a mistake is a bug, and `expect` says so. `progress_chars("#>-")`: "Sets the progress characters (filled, current, to do)".
- `bar.inc(1)` moves the bar on after each file, cleaned or skipped, and `finish_and_clear()`, after the loop, "Finishes the progress bar and completely clears it", so the summary goes where the bar was.
- A file that can't be cleaned is reported inside `bar.suspend`, which will "Hide the progress bar temporarily, execute f, then redraw the progress bar".

To see the bar's bytes, the clean runs inside `script`, with what reached the terminal saved in `~/lab/clean.out`. A bar is drawn again and again on the same line: `\r` goes back to the start of the line, and each frame is written over the last. `tr -s '\r' '\n'` turns each `\r` into a newline, so each frame is a line of its own:

- The first frames are `1/300000`, `2/300000` and `3/300000`. Each is followed by spaces up to the terminal's width, 80 columns under `script`. Each frame after the first starts with `^[[2K`, which clears the whole line.
- The last frames jump: `293449`, then `297856`. Most positions never get a frame. The bar draws at most 20 times a second: `ProgressDrawTarget::stderr`, the default, will "Draw to a buffered stderr terminal at a max of 20 times a second." 89 frames is about four and a half seconds. Then `finish_and_clear` cleared the line, and the summary was written there.
- Through a pipe, there's no bar at all, only the summary: "if a non terminal is detected the progress bar will be completely hidden." The draw target's docs add: "Progress bars will also be hidden if TERM is unset/dumb." A log of a clean doesn't fill up with frames.

The last command makes every file fail: `--trash-dir /` is a directory where you can't create anything, so each move fails, and `-x locked` leaves out the directory that the walk can't read, so the three messages all come from `clean`:

- The first message comes before any bar: "a progress bar only starts drawing when set_message, inc, set_position or tick are called." The first file failed before the first `inc`, and `suspend` drew the bar afterwards, at `0/3`.
- Each later message: `^[[2K` clears the bar's line, the message is written there, and the bar is drawn again on the next line.
- The summary says nothing moved, so there's no `to` line, and the exit status is 3: all three files were skipped.

## Output for programs

None of this reaches a program that reads `sweep`'s output. The JSON Lines from lesson 4 go to standard output, the messages to standard error, and the exit status says how it went:

```console runnable
$ sweep find --json -e log ~/lab/mess > ~/lab/found.json; echo $?
sweep: IO error for operation on /home/learner/lab/mess/locked: Permission denied (os error 13)
3
$ jq -c . ~/lab/found.json
{"path":{"text":"/home/learner/lab/mess/logs/build.log"},"size":1048576,"age":864000,"mode":"644"}
{"path":{"text":"/home/learner/lab/mess/logs/run.log"},"size":3145728,"age":0,"mode":"644"}
{"path":{"text":"/home/learner/lab/mess/logs/test.log"},"size":2097152,"age":10800,"mode":"644"}
```

- The message reached the terminal, in colour in yours, and `found.json` holds the three JSON lines and nothing else, which `jq -c .` reads back and writes one compact object to a line. No escape codes, no bar: those only go to a terminal.
- Exit status 3 tells whatever reads `found.json` that the list may be missing files, those under `locked`, without it having to parse messages written for people.

The CLI book puts the split this way: "stdout is for the program’s actual output while stderr allows errors and other messages to be kept separate from stdout."

## Checking the code

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

clippy and rustfmt have nothing to say, and the three tests still pass. `sweep`'s exit status now tells a script whether it did everything, Ctrl-C stops a clean between two files with a summary, and its messages and progress bar are for people at a terminal, and stay out of everything else.

## Check yourself

```quiz
id: exit-loses-buffer
question: "`examples/exits.rs` wrote a line into a `BufWriter`. With `return`, the line came out; with `exit`, which also gave status 3, it didn't. Why?"
options:
  - text: "`process::exit` ends the process at once, without running destructors, so the `BufWriter` was never dropped and never wrote out its buffer"
    correct: true
  - text: "`process::exit` closes standard output before the program ends"
    why: "It doesn't touch standard output. The line was still in the `BufWriter`'s buffer, in the program's memory, when the process ended."
  - text: "Status 3 tells the shell to throw away the program's output"
    why: "The exit status says nothing about output: `return` gave 3 too, and its line came out."
explain: "Returning from `main` drops its locals, and a panic unwinds and drops them too. `exit` does neither, which is why the docs suggest returning an `ExitCode` from `main` instead."
```

```quiz
id: exit-300
question: "`process::exit(300)` gave exit status 44. Why can't `ExitCode` make the same mistake?"
options:
  - text: "`ExitCode::from` takes a `u8`, so a status over 255 doesn't compile, while `exit` takes an `i32`, and Linux keeps only its lowest 8 bits"
    correct: true
  - text: "`ExitCode` checks the number at run time, and panics when it's over 255"
    why: "There's nothing to check: a `u8` can't hold 300, so the mistake never gets past the compiler."
  - text: "`ExitCode` sends the full `i32` to the system, which keeps it"
    why: "Any exit status on Linux is 8 bits, however it's set. `ExitCode` only lets you choose from those."
explain: "300 is 256 + 44, and only 44 reached the shell. A status that a script checks has to be a number that survives the trip."
```

```quiz
id: result-from-main
question: "`examples/result.rs` returned the error from `File::open` out of `main`. What did it print, and why doesn't `sweep` end that way?"
options:
  - text: "`Error: ` and the error written with `{:?}`, showing its fields and not the path, with status 1; `sweep` writes its errors itself, with `{}` and the path"
    correct: true
  - text: "Nothing, with status 1: returning an `Err` from `main` is silent"
    why: "`Result`'s `Termination` writes the error to standard error before exiting with 1."
  - text: "A panic message, with status 101"
    why: "Returning an `Err` isn't a panic: nothing unwinds, and the status is 1."
explain: "`Result<T, E>` implements `Termination` when `E` implements `Debug`, so the message is the `Debug` form, written for programmers."
```

```quiz
id: skipped-status
question: "`sweep find --json -e log ~/lab/mess > ~/lab/found.json` exited with 3. What does a script that reads `found.json` learn from that?"
options:
  - text: "That `sweep` finished, but skipped files it couldn't read, so the list may be missing some"
    correct: true
  - text: "That an error stopped `sweep`, and `found.json` is incomplete JSON"
    why: "That's 1. With 3, `sweep` wrote every file it found, each as a whole JSON line."
  - text: "That `sweep` found three files"
    why: "The exit status isn't a count. It was 3 because of the `locked` directory, whatever the number of files."
explain: "Before this lesson, the same run exited with 0, and the only sign of the missing files was a message meant for a person."
```

```quiz
id: handler-after-walk
question: "`interrupt::catch()` installs the Ctrl-C handler in the `Clean` arm, after the walk, not at the start of `main`. What would installing it at the start of `main` break?"
options:
  - text: "Ctrl-C during a long `find` or `stats` would only set a flag that nothing checks, so `sweep` would keep going as if the key did nothing"
    correct: true
  - text: "Nothing: the handler only runs once a file is being cleaned"
    why: "The handler runs at every Ctrl-C after it's installed, whatever `sweep` is doing. Only the `clean` loop checks the flag."
  - text: "`ctrlc` would refuse to install it before the walk"
    why: "`set_handler` can be called at any point, once. Its docs even suggest the start of the program."
explain: "Before anything changes, the default action, which ends `sweep` at once, is the right answer to Ctrl-C. The handler is only needed where stopping in the middle would leave a mess."
```

```quiz
id: second-ctrl-c
question: "After the first Ctrl-C, the clean stops before the next file. What does a second Ctrl-C, before it has stopped, do, and why?"
options:
  - text: "Ends `sweep` at once with status 130: `swap` returns `true` because the flag is already set, and the handler calls `process::exit`"
    correct: true
  - text: "Nothing: the flag is already set, so setting it again changes nothing"
    why: "The handler doesn't only set the flag: `swap` returns its old value, and `true` sends it to `process::exit`."
  - text: "Restarts the clean from the first file"
    why: "Nothing in `sweep` starts a clean again. The second press is for when the first seems to do nothing."
explain: "A person who presses Ctrl-C twice wants the program to stop now, even at the cost of a summary that's never written."
```

```quiz
id: colour-detection
question: "`sweep:` came out in colour under `script`, but plain with `2>&1 | cat -v`, with the same code. What made the difference?"
options:
  - text: "`anstream`'s `AutoStream` checks whether standard error is a terminal that shows colour, and strips the codes when it isn't"
    correct: true
  - text: "`cat -v` removed the escape codes"
    why: "`cat -v` shows escape codes as text, `^[` and the rest, as it did under `script`. Here there were none to show."
  - text: "The shell removes colour from anything sent through a pipe"
    why: "The shell passes the bytes on as they are: `CLICOLOR_FORCE=1` put the codes through the same pipe."
explain: "`NO_COLOR` and `TERM=dumb` turn colour off on a terminal too, and `CLICOLOR_FORCE` turns it on where it would be off."
```

```quiz
id: bar-frames
question: "The clean of 300000 files drew only 89 frames of its bar. Why?"
options:
  - text: "`indicatif` draws to standard error at most 20 times a second, whatever the number of `inc` calls"
    correct: true
  - text: "Each frame shows a block of about 3400 files, set by the template"
    why: "The template says how a frame looks, not how often one is drawn. The jumps between frames are just how many files were cleaned in a twentieth of a second."
  - text: "`script` dropped the frames that came too fast"
    why: "`script` copies everything it gets. `indicatif` never drew the others."
explain: "Drawing a frame for every file would write millions of bytes to the terminal for a bar nobody could read that fast."
```

```quiz
id: bar-piped
question: "With its standard error piped into `cat -v`, the clean of `~/lab/huge` showed no bar at all, only the summary. Where did the bar go?"
options:
  - text: "Nowhere: `indicatif` saw that standard error isn't a terminal, and didn't draw it"
    correct: true
  - text: "It went to standard output, with the summary"
    why: "The bar draws to standard error, or not at all. Only the summary went to standard output."
  - text: "`finish_and_clear` erased it from the pipe at the end"
    why: "Nothing can erase bytes already written to a pipe. They were never written."
explain: "So a log of a clean, or a script reading it, gets the summary and the messages, without hundreds of frames and escape codes."
```

## Practice

```task
id: exec-status
title: Exit as the command did
goal: |
  `sweep exec` exits with 1 whenever the command fails, so a script can't tell `grep`'s 1, no match, from its 2, an error, and a message repeats what the command has already said. Make `exec` exit as the command did, as `env`, `timeout` and `nice` do, in `~/lab/sweep`'s `src/main.rs`:

  - When the command exits, `sweep`'s exit status is the command's, whatever it is, and `sweep` adds no message.
  - When a signal ends the command, `sweep` says so, with the program's name and the status as `ExitStatus` writes it, like `sweep: sh: signal: 15 (SIGTERM)`, and exits with 128 plus the signal's number, as a shell would: 143 for `SIGTERM`.
  - When the command can't be run, the message names the program, and the exit status is 127 when there's no such program, and 126 for any other reason, like a file that isn't executable.
  - With no files, the command isn't run, and the exit status is 0, as now. When `sweep` skipped files and the command succeeded, the exit status is 3, as for the other subcommands.
  - Ctrl-C reaches the command as well as `sweep`: `sweep` waits for the command to finish, and exits as it did. A command that catches Ctrl-C and finishes its work leaves `sweep` with exit status 0.

  `cargo test` still passes.
hints:
  - "`exec` can return `io::Result<ExitCode>`, and the `Exec` arm in `run` returns what it returns. `main` already turns a successful exit status into 3 when files were skipped, and leaves any other status as it is."
  - "`ExitStatus::code()` is `Some` when the command exited, and `None` when a signal ended it, on Unix. `ExitCode::from` takes a `u8`, and a status on Unix is 0 to 255. With `std::os::unix::process::ExitStatusExt` imported, `signal()` gives the signal's number."
  - "`status()`'s error has a kind: `io::ErrorKind::NotFound` when there's no such program. Calling `interrupt::catch()` before the command starts means Ctrl-C only sets a flag in `sweep`, while the command gets the same signal and decides what to do with it."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 11
checks:
  - name: "The command's exit status is `sweep`'s, with no message from `sweep`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/sub/b.log; truncate -s 5 $F/c.txt
      for n in 0 1 7 255; do
        $b exec -e log $F -- sh -c "exit $n" sh 2> /var/tmp/sweep-s-err; st=$?
        echo "exit $n: status $st, $(wc -c < /var/tmp/sweep-s-err) bytes of errors"
      done
    expect: "exit 0: status 0, 0 bytes of errors\nexit 1: status 1, 0 bytes of errors\nexit 7: status 7, 0 bytes of errors\nexit 255: status 255, 0 bytes of errors"
    timeout: 180
  - name: "A command that a signal ends is an error that says so, and 128 plus the signal's number"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/sub/b.log; truncate -s 5 $F/c.txt
      err=$($b exec -e log $F -- sh -c 'kill -TERM $$' sh 2>&1 > /dev/null); st=$?
      case $err in *SIGTERM*) echo "says SIGTERM, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
      err=$($b exec -e log $F -- sh -c 'kill -KILL $$' sh 2>&1 > /dev/null); st=$?
      case $err in *SIGKILL*) echo "says SIGKILL, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "says SIGTERM, exit status 143\nsays SIGKILL, exit status 137"
    timeout: 180
  - name: "A command that can't be run is named, with 127 when it doesn't exist and 126 when it can't be run"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/sub/b.log; truncate -s 5 $F/c.txt
      printf '#!/bin/sh\necho hi\n' > $F/notexec.sh
      err=$($b exec -e log $F -- no-such-program 2>&1 > /dev/null); st=$?
      case $err in *no-such-program*) echo "names no-such-program, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
      err=$($b exec -e log $F -- $F/notexec.sh 2>&1 > /dev/null); st=$?
      case $err in *notexec.sh*) echo "names notexec.sh, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names no-such-program, exit status 127\nnames notexec.sh, exit status 126"
    timeout: 180
  - name: "With no files, the command isn't run, and the status is 0"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/sub/b.log; truncate -s 5 $F/c.txt
      rm -f /var/tmp/sweep-s-ran
      $b exec -e zzz $F -- sh -c 'touch /var/tmp/sweep-s-ran; exit 9' sh 2>&1; echo "exit status: $?"
      if [ -e /var/tmp/sweep-s-ran ]; then echo "the command ran"; else echo "the command didn't run"; fi
    expect: "exit status: 0\nthe command didn't run"
    timeout: 180
  - name: "With skipped files, a command that succeeds leaves 3, and one that fails leaves its own status"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      K=/var/tmp/sweep-sk; [ -d $K/locked ] && chmod 755 $K/locked; rm -rf $K; mkdir -p $K/locked
      truncate -s 1 $K/a.log $K/locked/b.log; chmod 000 $K/locked
      $b exec -e log $K -- true 2> /dev/null; echo "true: exit status $?"
      $b exec -e log $K -- sh -c 'exit 5' sh 2> /dev/null; echo "exit 5: exit status $?"
      chmod 755 $K/locked
    expect: "true: exit status 3\nexit 5: exit status 5"
    timeout: 180
  - name: "Ctrl-C reaches the command, and `sweep` waits for it and exits as it did"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/sub/b.log; truncate -s 5 $F/c.txt
      # intr CMD...: runs CMD in a process group of its own, and after 2 seconds sends SIGINT once to
      # the whole group, as Ctrl-C does; exits as CMD did, 128 + N for signal N
      intr() { python3 -c 'import os, signal, subprocess, sys, time
      p = subprocess.Popen(sys.argv[1:], start_new_session=True)
      time.sleep(2)
      os.killpg(p.pid, signal.SIGINT)
      r = p.wait()
      sys.exit(128 - r if r < 0 else r)' "$@"; }
      intr $b exec -e log $F -- sh -c 'trap "echo caught" INT; sleep 6; echo done' sh 2>&1; echo "exit status: $?"
      err=$(intr $b exec -e log $F -- sh -c 'sleep 6' sh 2>&1); st=$?
      case $err in *SIGINT*) echo "says SIGINT, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "caught\ndone\nexit status: 0\nsays SIGINT, exit status 130"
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
  use std::fs::File;
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::os::unix::process::ExitStatusExt;
  use std::path::{Path, PathBuf};
  use std::process::{self, ExitCode, Stdio};
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::Parser;

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

  /// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
  /// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
  const SKIPPED: u8 = 3;

  /// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
  /// reports for a program that SIGINT ended.
  const INTERRUPTED: u8 = 130;

  fn main() -> ExitCode {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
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

  /// The trash directory when there's no `--trash-dir`: `sweep/trash` in `$XDG_DATA_HOME`, or in
  /// `~/.local/share` when that isn't set, or isn't an absolute path.
  fn default_trash() -> PathBuf {
      let data = env::var_os("XDG_DATA_HOME")
          .map(PathBuf::from)
          .filter(|dir| dir.is_absolute())
          .unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".local/share"));
      data.join("sweep/trash")
  }
  RS
```

```task
id: color
title: A --color flag
goal: |
  `sweep`'s messages are in colour when standard error is a terminal, and plain otherwise, unless `NO_COLOR` or `CLICOLOR_FORCE` say different. `ls`, `grep` and `git` have a flag for when you want something else, like colour through `less -R`. Give `sweep` one, in `~/lab/sweep`'s `src/cli.rs` and `src/main.rs`:

  - `--color WHEN`, before or after the subcommand, with WHEN one of `auto`, `always` and `never`.
  - `always` puts `sweep`'s messages in colour, whatever standard error is, and whatever `NO_COLOR` says. `never` writes them plain, whatever `CLICOLOR_FORCE` says.
  - `auto`, the default, is what `sweep` does now.
  - `sweep -h` lists it as `--color <WHEN>`, with `[default: auto]` and `[possible values: auto, always, never]`. Any other WHEN is a usage error, with exit status 2.

  `cargo test` still passes.
hints:
  - "clap has a `ColorChoice` with these three values, and it implements `ValueEnum`, so a field of that type takes them, as `--sort` takes `Sort`'s. `global = true` makes the flag work after the subcommand, and `default_value_t` gives the default and shows it in the help."
  - "`anstream`'s macros, which `report::error` uses, read a choice that the whole program shares: `anstream::ColorChoice::write_global` sets it. `auto` there is what you have now: it checks the terminal, `NO_COLOR` and `CLICOLOR_FORCE`."
  - "clap's `ColorChoice` and anstream's are different types with the same three variants, so a `match` turns one into the other. Set it in `main`, right after the command line is parsed, before anything is written."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 11
checks:
  - name: "`--color always` colours the messages, even through a pipe and with `NO_COLOR`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$($b --color always stats /var/tmp/sweep-nope 2>&1)"
      has "$(NO_COLOR=1 $b stats --color always /var/tmp/sweep-nope 2>&1)"
    expect: "colour\ncolour"
    timeout: 180
  - name: "`--color never` writes them plain, even on a terminal and with `CLICOLOR_FORCE`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$(TERM=xterm-256color script -qc "$b --color never stats /var/tmp/sweep-nope" /dev/null 2>&1)"
      has "$(CLICOLOR_FORCE=1 $b stats --color never /var/tmp/sweep-nope 2>&1)"
    expect: "plain\nplain"
    timeout: 180
  - name: "Without `--color`, or with `auto`, the terminal and the environment decide, as before"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      esc=$(printf '\033'); has() { case $1 in *"$esc"*) echo "colour" ;; *) echo "plain" ;; esac; }
      has "$($b stats /var/tmp/sweep-nope 2>&1)"
      has "$(TERM=xterm-256color script -qc "$b stats /var/tmp/sweep-nope" /dev/null 2>&1)"
      has "$(TERM=xterm-256color script -qc "$b --color auto stats /var/tmp/sweep-nope" /dev/null 2>&1)"
      has "$(NO_COLOR=1 TERM=xterm-256color script -qc "$b stats /var/tmp/sweep-nope" /dev/null 2>&1)"
      has "$(CLICOLOR_FORCE=1 $b --color auto stats /var/tmp/sweep-nope 2>&1)"
    expect: "plain\ncolour\ncolour\nplain\ncolour"
    timeout: 180
  - name: "`sweep -h` lists `--color <WHEN>`, with its default and its values"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b -h | grep -o -E -e '--color <WHEN>|\[default: auto\]|\[possible values: auto, always, never\]'
    expect: "--color <WHEN>\n[default: auto]\n[possible values: auto, always, never]"
    timeout: 180
  - name: "Any other WHEN is a usage error"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b --color sometimes stats /var/tmp/sweep-nope > /dev/null 2>&1; echo "exit status: $?"
    expect: "exit status: 2"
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
  use clap::{Args, ColorChoice, CommandFactory, Parser, Subcommand, ValueEnum};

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
      /// Run a command on the files that match, with their paths after the command's own arguments
      Exec {
          #[command(flatten)]
          filter: Filter,

          /// The command to run, and its arguments, after --
          #[arg(last = true, required = true, value_name = "COMMAND")]
          command: Vec<OsString>,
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
      /// Which files the command works on: every command has a filter.
      fn filter(&self) -> &Filter {
          match self {
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Clean { filter, .. }
              | Command::Exec { filter, .. } => filter,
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
  use std::fs::File;
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::path::{Path, PathBuf};
  use std::process::{self, ExitCode, Stdio};
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::Parser;

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

  /// The exit status when sweep finished, but skipped files it couldn't read or clean. An error that
  /// stops sweep is `ExitCode::FAILURE`, 1, and clap exits with 2 when the command line is wrong.
  const SKIPPED: u8 = 3;

  /// The exit status when Ctrl-C stopped sweep: 128 and SIGINT's number, 2, which is what a shell
  /// reports for a program that SIGINT ended.
  const INTERRUPTED: u8 = 130;

  fn main() -> ExitCode {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      // --color is clap's ColorChoice; anstream's macros read a global ColorChoice of anstream's own
      anstream::ColorChoice::write_global(match cli.color {
          clap::ColorChoice::Auto => anstream::ColorChoice::Auto,
          clap::ColorChoice::Always => anstream::ColorChoice::Always,
          clap::ColorChoice::Never => anstream::ColorChoice::Never,
      });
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
              exec(command, &found)?;
          }
      }
      Ok(ExitCode::SUCCESS)
  }

  /// Runs the command once, with the files' paths after its own arguments; with no files, it isn't
  /// run at all.
  fn exec(command: &[OsString], found: &[Found]) -> io::Result<()> {
      let (program, args) = command.split_first().expect("clap requires a command");
      if found.is_empty() {
          return Ok(());
      }
      let status = process::Command::new(program)
          .args(args)
          .args(found.iter().map(|f| &f.path))
          .status()
          .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", program.display())))?;
      if status.success() {
          Ok(())
      } else {
          Err(io::Error::other(format!("{}: {status}", program.display())))
      }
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

  /// The trash directory when there's no `--trash-dir`: `sweep/trash` in `$XDG_DATA_HOME`, or in
  /// `~/.local/share` when that isn't set, or isn't an absolute path.
  fn default_trash() -> PathBuf {
      let data = env::var_os("XDG_DATA_HOME")
          .map(PathBuf::from)
          .filter(|dir| dir.is_absolute())
          .unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".local/share"));
      data.join("sweep/trash")
  }
  RS
```
