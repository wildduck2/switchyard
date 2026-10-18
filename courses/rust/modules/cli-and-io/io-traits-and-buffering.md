---
id: io-traits-and-buffering
title: "I/O traits and buffering"
summary: "`println!` makes a system call for every line, and panics when the program reading its output goes away. This lesson counts the calls `read` and `write` make, gives `sweep` a `BufWriter` over a locked standard output that every subcommand writes through, and handles the errors writing can return: a closed pipe ends the program quietly, and a full disk is an error and exit status 1, once the buffer is flushed by hand. Then `sweep` writes paths as their bytes, ended by NULs with `-z`, for `xargs -0`, and reads lists of paths with `--from`, through `BufRead`, from a file or standard input, first as lines of text and then as bytes."
minutes: 50
objectives:
  - "Say what `Read::read` returns, and why a read can return fewer bytes than the buffer holds before the end"
  - "Count the `write` calls a program makes, and cut them down with a `BufWriter`"
  - "Write through a `&mut impl Write`, so a function can print to standard output, a file or a test's buffer"
  - "Handle a broken pipe and a full disk without panicking, and flush a `BufWriter` before it's dropped"
  - "Write paths as raw bytes ended by NULs, for programs that read them"
  - "Read lines and bytes through `BufRead`, from a file or standard input, behind a `Box<dyn BufRead>`"
sources:
  - title: "std::io"
    url: https://doc.rust-lang.org/std/io/index.html
  - title: "std::io::Read"
    url: https://doc.rust-lang.org/std/io/trait.Read.html
  - title: "std::io::Write"
    url: https://doc.rust-lang.org/std/io/trait.Write.html
  - title: "std::io::BufRead"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
  - title: "std::io::BufWriter"
    url: https://doc.rust-lang.org/std/io/struct.BufWriter.html
  - title: "std::io::Stdout"
    url: https://doc.rust-lang.org/std/io/struct.Stdout.html
resources:
  - title: "pipe(7)"
    url: https://man7.org/linux/man-pages/man7/pipe.7.html
    kind: reference
    note: "How a pipe works on Linux: its capacity, 65536 bytes by default, what a write does when the reader has gone, `SIGPIPE` and `EPIPE`, and which writes are atomic."
  - title: "Command Line Applications in Rust: Output"
    url: https://rust-cli.github.io/book/tutorial/output.html
    kind: guide
    note: "The CLI book's chapter on printing: `println!` and `eprintln!`, why printing is slow, and a `BufWriter` over a locked standard output."
---
## Output that breaks

Lesson 2 left `sweep` walking a tree and printing what it found with `println!`. This lesson is about that printing, and about reading: what a `read` or a `write` call does, why a buffer makes fewer of them, and what a program has to do when one fails. It starts from `~/lab/sweep` as lesson 2 left it, with both practice tasks done: `--exclude` skips names, and `stats` counts files by extension. If you skipped them, their solutions are in lesson 2's practice tasks. In a new terminal, define the alias again, make lesson 2's mess again with its script, and go to `~/lab/sweep`, where this lesson's commands run:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ sh ~/lab/mess.sh
$ cd ~/lab/sweep
```

`~/lab/mess` is small. A directory with 20000 empty files makes output that's long enough to show what buffering does. `seq -w 1 20000` prints the numbers from 1 to 20000, padded with zeros to the same width, and `xargs touch` creates a file for each, passing as many names to each `touch` as fit on a command line:

```console runnable
$ mkdir ~/lab/big && cd ~/lab/big && seq -w 1 20000 | xargs touch && ls | head -n 3
00001
00002
00003
$ sweep find ~/lab/big | wc -l
20000
```

`sweep` finds all 20000, one line each. The `cd ~/lab/big` in that command moved your shell, so go back with `cd ~/lab/sweep` before the next one.

## What a read returns

Everything `std::io` reads goes through the `Read` trait, whose one required method is `read`: it takes a buffer, a `&mut [u8]`, puts bytes in it, and returns how many it put there, as an `io::Result<usize>`. Its docs say what that number means: "It is not an error if the returned value n is smaller than the buffer size, even when the reader is not at the end of the stream yet." The end of the stream is a read that returns 0. This example, `examples/reads.rs`, reads standard input to its end with a 1 MiB buffer, and counts the calls. Write it, then run it on a 3 MiB log, first with the file as its standard input, then through a pipe:

```console runnable
$ cat examples/reads.rs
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
$ cargo run -q --example reads < ~/lab/mess/logs/run.log
4 reads, the largest 1048576 bytes, 3145728 bytes in all
$ cat ~/lab/mess/logs/run.log | cargo run -q --example reads
49 reads, the largest 65536 bytes, 3145728 bytes in all
```

- `vec![0; 1 << 20]` is a `Vec<u8>` of 1048576 zeros, and `&mut buf` passes it as a `&mut [u8]` of that length.
- `io::stdin()` is a handle to standard input, and `lock()` locks it once for the whole loop, instead of once for each call. The lock, a `StdinLock`, implements `Read`, so `read` works on it.
- `?` returns an error from `main`, which is an `io::Result<()>`. A `read` that returned `Ok(0)` was the end, and the loop stops.

`< ~/lab/mess/logs/run.log` makes the file standard input itself. Reading from a file fills the buffer, so the 3 MiB took three reads of 1048576 bytes, and the fourth returned 0. `cat … |` puts a pipe in between, and a pipe holds 65536 bytes on Linux: each read returned what was in it, 64 KiB at most, however big the buffer. That's 48 reads with data and a 49th that returned 0, for the same 3145728 bytes. How much a read returns depends on what's at the other end, so code that needs a certain number of bytes can't call `read` once and assume it got them. `read_exact` loops until the buffer is full, `read_to_end` until the end, and `BufRead`, later in this lesson, until the end of a line.

## Counting writes

Writing goes through the `Write` trait, whose required methods are `write`, which writes some of a buffer and returns how many bytes it wrote, and `flush`. Each `write` on a file or a pipe is a system call, a request to the kernel, and a system call costs far more than copying a few bytes in memory. Linux counts a process's `write` calls in `/proc/self/io`, as `syscw`. This example, `examples/lines.rs`, writes N lines, with `println!` or, given `buffered`, through a `BufWriter`, then prints that count on standard error, which isn't redirected:

```console runnable
$ cat examples/lines.rs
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
$ cargo build -q --example lines
$ target/debug/examples/lines 1000 > /dev/null
1000 lines, 1000 calls to write
$ target/debug/examples/lines 1000 | tail -n 1
1000 lines, 1000 calls to write
line 1000
$ target/debug/examples/lines 1000 > ~/lab/lines.txt
1000 lines, 1000 calls to write
$ target/debug/examples/lines 1000 buffered > /dev/null
1000 lines, 2 calls to write
$ cargo run -q --example lines -- 1000 buffered > /dev/null
1000 lines, 5 calls to write
```

The example is built first and run directly, not through `cargo run`, and the last command shows why.

- 1000 lines with `println!` took 1000 calls to `write`: one for each line. Standard output in Rust is a `LineWriter`, which keeps what's written in a buffer and writes it out at each newline. The docs of `Stdout` describe the terminal: "By default, the handle is line-buffered when connected to a terminal, meaning it flushes automatically when a newline (\n) is encountered." Here it was connected to `/dev/null`, a pipe and a file, and it was line-buffered all the same: 1000 lines, 1000 calls each time.
- `writeln!(out, …)` writes a line to any `Write`, as `println!` does to standard output. Through a `BufWriter` the same 1000 lines took 2 calls. A `BufWriter` keeps 8 KiB by default, and the lines are 8893 bytes: one `write` when the buffer was full, and one for the rest at `flush`. The `BufWriter` docs: "A BufWriter<W> keeps an in-memory buffer of data and writes it to an underlying writer in large, infrequent batches."
- `BufWriter::new(io::stdout().lock())` wraps the locked standard output. `println!` locks standard output for each line, and holding the lock also makes the loop's lines one block that another thread's output can't land in the middle of.
- Through `cargo run`, the count is 5: 2, and 3 more. On Linux `cargo run` replaces its own process with the program, so the process that counts is the one cargo started in, and the writes cargo made before it are in the count. When cargo has to build the example first, that's over two thousand more.

For 1000 lines the difference is small. A program that prints a million lines of that length makes a million system calls with `println!`, and about a thousand through a `BufWriter`. That's why `sweep`'s output will go through a `BufWriter`. The next sections show that `println!` has a bigger problem than speed.

Both halves in one picture: how much a read returns, and how many writes the same thousand lines cost.

```diagram buffer-and-syscalls
The same bytes, and the system calls they take: the other end decides on the way in, the buffer decides on the way out.
```

## A pipe that closes

`head -n 1` prints the first line it reads, then exits, without reading the rest. What happens to `sweep`, which is still printing 19999 more lines? The braces group `sweep` and an `echo`, which prints `sweep`'s exit status on standard error, so `head` doesn't swallow it. Then `/dev/full`, a device that refuses every write as a full disk would:

```console runnable
$ { sweep find ~/lab/big; echo "exit status: $?" >&2; } | head -n 1
/home/learner/lab/big/00001

thread 'main' (44531) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/io/stdio.rs:1168:9:
failed printing to stdout: Broken pipe (os error 32)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
$ sweep find -x locked ~/lab/mess > /dev/full; echo "exit status: $?"

thread 'main' (44537) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/io/stdio.rs:1168:9:
failed printing to stdout: No space left on device (os error 28)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

- When the reading end of a pipe is closed, a `write` to it fails. By default the kernel kills the writer with the signal `SIGPIPE`, which is how `cat` or `ls` stop quietly in a pipeline. A Rust program ignores `SIGPIPE`, which the standard library sets up before `main` runs, so instead the `write` returns the error `EPIPE`, number 32, `Broken pipe`, of the kind `io::ErrorKind::BrokenPipe`.
- `println!` has nowhere to return an error to, so it panics: failed printing to stdout, with the system's error. A panic in the main thread ends the program with exit status 101, and a message, with the thread's name and number, the place in the standard library that panicked, and a note about backtraces: noise, for someone who only wanted the first line. A program in a pipeline with `head` gets this every time its output is longer than what `head` reads.
- `/dev/full` fails every write with `ENOSPC`, number 28, `No space left on device`, as a full disk does. `sweep` panicked the same way, with exit status 101. Here, a panic is better than nothing: it said the output was lost. But a program that can't write its output should report it as an error, with a message for people and exit status 1, as it does any other.

Both need `sweep` to write with something that returns an error, and to handle the error in one place: `main`.

## Writing through a Write

`sweep` gets a `BufWriter` over the locked standard output, made in `main`, and everything it prints goes to it. `run` takes it as `out: &mut impl Write`: any type that implements `Write`, passed as a mutable reference. In the program it's the `BufWriter`. In a test it could be a `Vec<u8>`, which implements `Write` by appending, so the test can check what was written. `clean` printed its dry run lines itself, so it takes `out` too:

```console runnable
$ diff -u /var/tmp/clean-before.rs src/clean.rs
--- /var/tmp/clean-before.rs	2026-10-15 22:41:48.952250007 +0000
+++ src/clean.rs	2026-10-15 22:41:48.957250007 +0000
@@ -1,28 +1,33 @@
 //! Cleaning up: moving files to the trash, or deleting them.
 
 use std::fs;
-use std::io;
+use std::io::{self, Write};
 use std::path::{Path, PathBuf};
 
 use crate::walk::Found;
 
-/// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` says what it
-/// would do. Returns how many files it cleaned and their total size. A file it can't clean is
-/// reported on standard error, and it goes on.
-pub fn clean(found: &[Found], trash: Option<&Path>, dry_run: bool) -> (usize, u64) {
+/// Moves the files under `trash`, or deletes them when it's `None`, or with `dry_run` writes to
+/// `out` what it would do. Returns how many files it cleaned and their total size. A file it can't
+/// clean is reported on standard error, and it goes on; an error writing to `out` stops it.
+pub fn clean(
+    found: &[Found],
+    trash: Option<&Path>,
+    dry_run: bool,
+    out: &mut impl Write,
+) -> io::Result<(usize, u64)> {
     let (mut count, mut bytes) = (0, 0);
     for f in found {
         let done = match trash {
-            Some(run) => destination(run, &f.path).and_then(|to| {
-                if dry_run {
-                    println!("would move {} to {}", f.path.display(), to.display());
+            Some(run) => match destination(run, &f.path) {
+                Ok(to) if dry_run => {
+                    writeln!(out, "would move {} to {}", f.path.display(), to.display())?;
                     Ok(())
-                } else {
-                    move_file(&f.path, &to)
                 }
-            }),
+                Ok(to) => move_file(&f.path, &to),
+                Err(e) => Err(e),
+            },
             None if dry_run => {
-                println!("would delete {}", f.path.display());
+                writeln!(out, "would delete {}", f.path.display())?;
                 Ok(())
             }
             None => fs::remove_file(&f.path),
@@ -35,7 +40,7 @@
             Err(e) => eprintln!("sweep: {}: {e}", f.path.display()),
         }
     }
-    (count, bytes)
+    Ok((count, bytes))
 }
 
 /// Where a file goes in the trash: under `run`, at the whole of its absolute path, so it's clear
$ cat src/main.rs
//! sweep: finds the files that clutter a directory tree, and cleans them up.

mod clean;
mod cli;
mod show;
mod stats;
mod walk;

use std::cmp::Reverse;
use std::env;
use std::io::{self, BufWriter, Write};
use std::path::PathBuf;
use std::process;
use std::time::{SystemTime, UNIX_EPOCH};

use clap::Parser;

use crate::cli::{Cli, Command, Sort};

fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    let mut out = BufWriter::new(io::stdout().lock());
    match run(&cli, &mut out) {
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
            let mut found = walk::find(filter);
            match sort {
                Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
            }
            for f in &found {
                if cli.verbose > 0 {
                    writeln!(
                        out,
                        "{:03o} {:>5} {:>4} {}",
                        f.mode & 0o777,
                        show::size(f.size),
                        show::age(f.age),
                        f.path.display()
                    )?;
                } else {
                    writeln!(out, "{}", f.path.display())?;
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
$ { sweep find ~/lab/big; echo "exit status: $?" >&2; } | head -n 1
/home/learner/lab/big/00001
exit status: 0
$ sweep find -x locked ~/lab/mess > /dev/full; echo "exit status: $?"
exit status: 0
```

`clean.rs` first:

- `clean` takes `out: &mut impl Write`, and writes its `would move …` and `would delete …` lines to it with `writeln!(out, …)?`. `writeln!` returns an `io::Result<()>`, and `?` returns an error from `clean`, which now returns an `io::Result<(usize, u64)>`.
- With a trash, the old code was `destination(run, &f.path).and_then(|to| { … })`, with the dry run inside the closure. A `?` in a closure returns from the closure, not from `clean`: a failed write would have become that file's error, printed, and the loop would have gone on. So it's a `match` now. `Ok(to) if dry_run` writes the line, and its `?` returns from `clean`. `Ok(to)` moves the file, and `Err(e)` passes on the error from `destination`, as `and_then` did.
- The `match` on what happened to each file is unchanged: an error moving or deleting a file is printed on standard error, and the loop goes on. Only an error writing the output stops `clean`. A file that can't be moved is one file. Output that can't be written is the whole of what `sweep` was asked for.

Then `main.rs`, in full:

- `BufWriter::new(io::stdout().lock())` is made in `main`, and `run(&cli, &mut out)` gets a mutable reference to it.
- `run` is what `main` was: the `match` on the subcommand. `println!` is `writeln!(out, …)?` everywhere, and `run` returns an `io::Result<()>`, so every write can fail and return its error. `walk::find` and `stats::print` are unchanged for now.
- `main` matches on what `run` returned. A guard, `if e.kind() == io::ErrorKind::BrokenPipe`, picks out a broken pipe, and the arm does nothing: whatever reads the output stopped reading, so there's nothing left to do and nobody to tell, and `main` returns and the program exits with status 0. That's what `head`'s other upstream programs do.
- Any other error is printed on standard error after `sweep:`, and `process::exit(1)` ends the program with status 1.

The `head` pipeline now prints one line and status 0, with no panic. The write that failed was the `BufWriter`'s, when its 8 KiB were full, and the error came back through `writeln!`, `?` and `run` to `main`.

And `/dev/full` printed nothing at all: no error, exit status 0, and the output lost. The `find` printed less than 8 KiB, so it all fit in the buffer, and no `write` happened while `run` ran. The buffer is written when the `BufWriter` is dropped, at the end of `main`, and a drop can't return an error. The docs: "It is critical to call flush before BufWriter<W> is dropped. Though dropping will attempt to flush the contents of the buffer, any errors that happen in the process of dropping will be ignored." The output was lost silently, which is worse than the panic.

## Flushing by hand

`flush` writes what's in the buffer and returns the error if the write fails. `main` flushes after `run`, and handles an error from either in the same `match`:

```rust
    match run(&cli, &mut out).and_then(|()| out.flush()) {
```

`and_then` calls the closure only if `run` returned `Ok`, and its result is the closure's, `flush`'s `io::Result<()>`. An error from `run` passes through without a flush.

```console runnable
$ sweep find -x locked ~/lab/mess > /dev/full; echo "exit status: $?"
sweep: No space left on device (os error 28)
exit status: 1
$ { sweep find ~/lab/big; echo "exit status: $?" >&2; } | head -n 1
/home/learner/lab/big/00001
exit status: 0
$ sweep clean -n -e log ~/lab/mess 2> /dev/null | tail -n 1
would clean 3 files, 6.0M
```

- `/dev/full` is an error now, from `flush`, and exit status 1. The message has no path: a write error is about the output, and `sweep` doesn't know what the output is. It's whatever the shell connected to standard output.
- The `head` pipeline is unchanged: 20000 lines don't fit in 8 KiB, so the broken pipe came from a `write` during `run`, before the flush.
- `clean -n`'s lines go through the same `BufWriter`, and `tail -n 1` shows its last one, the summary.

A `BufWriter` changes when output appears. With a terminal on standard output, `sweep` prints nothing until 8 KiB are ready or it ends. For a tool that prints its results at the end, that's fine. A program that prints progress as it goes calls `flush` after each step, or writes those lines without a buffer.

## Paths for programs

A list of paths is often input to another program, like `xargs`, which reads names from standard input and passes them to a command as arguments:

```console runnable
$ sweep find -e txt ~/lab/mess 2> /dev/null | xargs ls -l
ls: cannot access '/home/learner/lab/mess/notes/caf'$'\357\277\275''.txt': No such file or directory
-rw-r--r-- 1 learner learner 9 Oct 15 22:41 /home/learner/lab/mess/notes/todo.txt
```

`todo.txt` worked, and `caf�.txt` didn't. `sweep` printed the path with `display()`, which replaced the byte 0xE9 with the three bytes of U+FFFD, and `ls` was asked about a name with those three bytes: `$'\357\277\275'` is how `ls` writes them. There's no such file. Names with other characters break too: `xargs` splits what it reads at spaces and newlines, and treats quotes and backslashes specially, and a name can contain any byte but `/` and zero.

Programs that pass paths to each other use the byte that can't be in a path, zero, NUL, to end each one: `find -print0`, `xargs -0`, `sort -z` and others. `sweep` gets a global `-z`/`--zero-terminated` that does the same, and writes the path's own bytes:

```console runnable
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 22:41:49.714250008 +0000
+++ src/cli.rs	2026-10-15 22:41:49.718250008 +0000
@@ -18,6 +18,10 @@
     #[arg(short, long, global = true, conflicts_with = "verbose")]
     pub quiet: bool,
 
+    /// End each path with a NUL byte instead of a newline, in what sweep prints and reads
+    #[arg(short = 'z', long, global = true)]
+    pub zero_terminated: bool,
+
     #[command(subcommand)]
     pub command: Command,
 }
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 22:41:49.714250008 +0000
+++ src/main.rs	2026-10-15 22:41:49.728250008 +0000
@@ -9,6 +9,7 @@
 use std::cmp::Reverse;
 use std::env;
 use std::io::{self, BufWriter, Write};
+use std::os::unix::ffi::OsStrExt;
 use std::path::PathBuf;
 use std::process;
 use std::time::{SystemTime, UNIX_EPOCH};
@@ -41,19 +42,24 @@
                 Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                 Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
             }
+            // with -z, each path is written as its bytes and ends with a NUL, for programs to read
+            let end = if cli.zero_terminated { b'\0' } else { b'\n' };
             for f in &found {
                 if cli.verbose > 0 {
-                    writeln!(
+                    write!(
                         out,
-                        "{:03o} {:>5} {:>4} {}",
+                        "{:03o} {:>5} {:>4} ",
                         f.mode & 0o777,
                         show::size(f.size),
-                        show::age(f.age),
-                        f.path.display()
+                        show::age(f.age)
                     )?;
+                }
+                if cli.zero_terminated {
+                    out.write_all(f.path.as_os_str().as_bytes())?;
                 } else {
-                    writeln!(out, "{}", f.path.display())?;
+                    write!(out, "{}", f.path.display())?;
                 }
+                out.write_all(&[end])?;
             }
         }
         Command::Stats { filter } => stats::print(&walk::find(filter)),
$ sweep find -z -e txt ~/lab/mess 2> /dev/null | od -c
0000000   /   h   o   m   e   /   l   e   a   r   n   e   r   /   l   a
0000020   b   /   m   e   s   s   /   n   o   t   e   s   /   c   a   f
0000040 351   .   t   x   t  \0   /   h   o   m   e   /   l   e   a   r
0000060   n   e   r   /   l   a   b   /   m   e   s   s   /   n   o   t
0000100   e   s   /   t   o   d   o   .   t   x   t  \0
0000114
$ sweep find -z -e txt ~/lab/mess 2> /dev/null | xargs -0 ls -l
-rw-r--r-- 1 learner learner 5 Oct 15 22:41 /home/learner/lab/mess/notes/caf�.txt
-rw-r--r-- 1 learner learner 9 Oct 15 22:41 /home/learner/lab/mess/notes/todo.txt
$ sweep find -v -e log ~/lab/mess 2> /dev/null
644  1.0M  10d /home/learner/lab/mess/logs/build.log
644  3.0M   4s /home/learner/lab/mess/logs/run.log
644  2.0M   3h /home/learner/lab/mess/logs/test.log
```

- `cli.rs` gets the flag, `global = true` like `-v`, so it can go before or after the subcommand. `short = 'z'` because the default short name, from `zero_terminated`, would be `-z` anyway, but writing it says so.
- `as_bytes()` comes from `OsStrExt`, the Unix trait lesson 2 used for `from_bytes`: an `OsStr` is bytes on Unix, and this gives them as a `&[u8]`. `f.path.as_os_str().as_bytes()` is the path, byte for byte, and `write_all` writes all of a `&[u8]`, calling `write` until it's done.
- `end` is the byte each path ends with, `b'\0'` or `b'\n'`, and `out.write_all(&[end])` writes it. `b'\0'` is a byte literal, a `u8`.
- With `-v`, the permission bits, size and age are written first with `write!`, which is `writeln!` without the newline, then the path and its end, as without `-v`.

`od -c` shows the bytes: the byte `351` in octal, 0xE9, is in the name as it is on disk, and each path ends with `\0`. `xargs -0` splits at the NULs, and `ls` found both files. The terminal shows `caf�.txt` because it got a byte that isn't UTF-8, as it did when `find` listed the mess in lesson 2. Without `-z`, output is as it was.

## Reading lists of paths

The other direction: `sweep find --from FILE` reads the paths to check from a file, one per line, instead of walking a tree, and `--from -` reads them from standard input, so `sweep` can filter what another program found. Reading lines is what the `BufRead` trait is for. It's implemented by readers with a buffer, `BufReader` around any `Read`, and the locked standard input, and its docs say why: "reading line-by-line is inefficient without using a buffer". Reading a line means reading until a newline, and without a buffer that's a `read` call for each byte, or reading too much and losing what came after the line.

```console runnable
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 22:41:50.068250008 +0000
+++ src/cli.rs	2026-10-15 22:41:50.073250008 +0000
@@ -72,6 +72,10 @@
     #[arg(default_value = ".")]
     pub paths: Vec<PathBuf>,
 
+    /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
+    #[arg(long, value_name = "FILE", conflicts_with = "paths")]
+    pub from: Option<PathBuf>,
+
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
     pub extensions: Vec<String>,
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 22:41:50.069250008 +0000
+++ src/walk.rs	2026-10-15 22:41:50.159250008 +0000
@@ -1,9 +1,10 @@
 //! Walking the directory trees, and picking out the files that match a filter.
 
 use std::ffi::OsStr;
-use std::fs::Metadata;
+use std::fs::{self, File, Metadata};
+use std::io::{self, BufRead, BufReader};
 use std::os::unix::fs::PermissionsExt;
-use std::path::PathBuf;
+use std::path::{Path, PathBuf};
 use std::time::Duration;
 
 use walkdir::{DirEntry, WalkDir};
@@ -21,9 +22,17 @@
     pub mode: u32,
 }
 
-/// Walks each of the filter's paths, and returns the files that match. An entry it can't read is
-/// reported on standard error, and the walk goes on.
-pub fn find(filter: &Filter) -> Vec<Found> {
+/// Finds the files that match: the ones `--from` lists, or the ones under the filter's paths. A
+/// path it can't read is reported on standard error, and it goes on.
+pub fn find(filter: &Filter) -> io::Result<Vec<Found>> {
+    match &filter.from {
+        Some(list) => listed(filter, list),
+        None => Ok(walk(filter)),
+    }
+}
+
+/// Walks each of the filter's paths, and returns the files that match.
+fn walk(filter: &Filter) -> Vec<Found> {
     let mut found = Vec::new();
     for root in &filter.paths {
         let mut walk = WalkDir::new(root);
@@ -41,6 +50,42 @@
     found
 }
 
+/// Checks the paths a list names, one per line, and returns the files that match. The walk's own
+/// filters, `--hidden`, `--exclude` and `--max-depth`, don't apply: there's no walk.
+fn listed(filter: &Filter, list: &Path) -> io::Result<Vec<Found>> {
+    let mut found = Vec::new();
+    for line in open(list)?.lines() {
+        let line = line?;
+        if line.is_empty() {
+            continue;
+        }
+        let path = PathBuf::from(line);
+        match fs::symlink_metadata(&path) {
+            Ok(meta) if meta.is_file() => {
+                let f = Found::new(path, &meta);
+                if filter.matches(&f) {
+                    found.push(f);
+                }
+            }
+            Ok(_) => {}
+            Err(e) => eprintln!("sweep: {}: {e}", path.display()),
+        }
+    }
+    Ok(found)
+}
+
+/// Opens a file to read, with a buffer, or standard input for `-`.
+fn open(path: &Path) -> io::Result<Box<dyn BufRead>> {
+    if path == Path::new("-") {
+        return Ok(Box::new(io::stdin().lock()));
+    }
+    match File::open(path) {
+        Ok(file) => Ok(Box::new(BufReader::new(file))),
+        // an io::Error doesn't say which file it's about, so the message has to
+        Err(e) => Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
+    }
+}
+
 impl Filter {
     /// Whether the walk looks at an entry, and goes into it if it's a directory: the paths it was
     /// given, and below them, the entries that aren't hidden, or all of them with `--hidden`, and
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 22:41:50.069250008 +0000
+++ src/main.rs	2026-10-15 22:41:50.161250008 +0000
@@ -36,7 +36,7 @@
 fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
     match &cli.command {
         Command::Find { filter, sort } => {
-            let mut found = walk::find(filter);
+            let mut found = walk::find(filter)?;
             match sort {
                 Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                 Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
@@ -62,7 +62,7 @@
                 out.write_all(&[end])?;
             }
         }
-        Command::Stats { filter } => stats::print(&walk::find(filter)),
+        Command::Stats { filter } => stats::print(&walk::find(filter)?),
         Command::Clean {
             filter,
             delete,
@@ -70,7 +70,7 @@
             dry_run,
             ..
         } => {
-            let found = walk::find(filter);
+            let found = walk::find(filter)?;
             let trash = if *delete {
                 None
             } else {
$ find ~/lab/mess -name '*.log' 2> /dev/null | sweep find --from - -v
644  1.0M  10d /home/learner/lab/mess/logs/build.log
644  3.0M   5s /home/learner/lab/mess/logs/run.log
644  2.0M   3h /home/learner/lab/mess/logs/test.log
$ printf '%s\n' logs/run.log notes logs/none.log > ~/lab/list.txt && cd ~/lab/mess && sweep find --from ~/lab/list.txt
sweep: logs/none.log: No such file or directory (os error 2)
logs/run.log
$ sweep find --from ~/lab/nolist.txt; echo "exit status: $?"
sweep: /home/learner/lab/nolist.txt: No such file or directory (os error 2)
exit status: 1
$ sweep find --from - ~/lab/mess < /dev/null
error: the argument '--from <FILE>' cannot be used with '[PATHS]...'

Usage: sweep find --from <FILE> [PATHS]...

For more information, try '--help'.
```

`cli.rs` gets `--from`, in `Filter`, so `find`, `stats` and `clean` all have it. `conflicts_with = "paths"` refuses `--from` with paths: either the list or the walk. The paths have a default, `.`, and a default doesn't count as given, so `--from` alone isn't a conflict.

`walk.rs`:

- `find` returns an `io::Result<Vec<Found>>` now, because reading the list can fail. It calls `listed` for `--from`, and `walk`, which is the old `find`, otherwise. `walk`'s errors are still printed, one per entry, and it can't fail as a whole.
- `open` returns a `Box<dyn BufRead>`: a reader, on the heap, whose type is only known at run time. For `-` it's `io::stdin().lock()`, a `StdinLock`, and otherwise a `BufReader<File>`. The two are different types, and a function returns one type, so it boxes them behind the trait, as [[trait-objects-and-advanced-traits]] did. `Box<dyn BufRead>` implements `BufRead` itself, so the caller doesn't know which it got.
- `File::open`'s error doesn't name the file, so `open` makes a new `io::Error` with the same kind and a message that does: `io::Error::new(kind, message)`.
- `lines()` is `BufRead`'s iterator over the lines, without their newlines: "The iterator returned from this function will yield instances of io::Result<String>." A line that can't be read is an error, and `line?` returns it from `listed`, which stops the command.
- An empty line is skipped. For each other line, `fs::symlink_metadata` reads the path's metadata without following a symbolic link, like the walk. A regular file that passes the filters is found. Anything else, a directory or a link, is skipped, and a path that can't be read is printed on standard error, and the loop goes on, as in the walk.

`main.rs` adds `?` to each `walk::find`: an error reading the list goes back to `main`, which prints it and exits with status 1.

The commands:

- `find … -name '*.log'` lists the logs, and `sweep find --from - -v` reads them from the pipe and shows each one's details.
- `list.txt` has relative paths, so they're relative to the directory `sweep` runs in, `~/lab/mess`. `notes` is a directory, so it's skipped. `logs/none.log` doesn't exist: an error, printed first because it was printed while the list was read, and the rest goes on. `sweep` printed the path as it was in the list.
- A list that doesn't exist is an error that names it, and exit status 1.
- `--from` with a path is clap's error, before anything runs.

## A line that isn't text

Paths aren't always UTF-8, and `lines()` makes `String`s:

```console runnable
$ find ~/lab/mess/notes -name 'caf*' | sweep find --from -; echo "exit status: $?"
sweep: stream did not contain valid UTF-8
exit status: 1
```

`find` printed the path with the byte 0xE9, `lines()` couldn't make a `String` of it, and the whole command failed: stream did not contain valid UTF-8, with no path and no line number, and exit status 1. `read_line`, which `lines()` uses, "will also return an error if the read bytes are not valid UTF-8". One odd name in a list of thousands stops everything, which is the wrong failure for a tool whose job is files with odd names.

`split(b'\n')` is the same iterator over bytes: "The iterator returned from this function will return instances of io::Result<Vec<u8>>. Each vector returned will not have the delimiter byte at the end." The `Vec<u8>` becomes a path with `OsString::from_vec`, from `OsStringExt`, the Unix trait for an `OsString` made of bytes:

```console runnable
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 22:41:50.579250008 +0000
+++ src/walk.rs	2026-10-15 22:41:50.593250008 +0000
@@ -1,8 +1,9 @@
 //! Walking the directory trees, and picking out the files that match a filter.
 
-use std::ffi::OsStr;
+use std::ffi::{OsStr, OsString};
 use std::fs::{self, File, Metadata};
 use std::io::{self, BufRead, BufReader};
+use std::os::unix::ffi::OsStringExt;
 use std::os::unix::fs::PermissionsExt;
 use std::path::{Path, PathBuf};
 use std::time::Duration;
@@ -54,12 +55,12 @@
 /// filters, `--hidden`, `--exclude` and `--max-depth`, don't apply: there's no walk.
 fn listed(filter: &Filter, list: &Path) -> io::Result<Vec<Found>> {
     let mut found = Vec::new();
-    for line in open(list)?.lines() {
+    for line in open(list)?.split(b'\n') {
         let line = line?;
         if line.is_empty() {
             continue;
         }
-        let path = PathBuf::from(line);
+        let path = PathBuf::from(OsString::from_vec(line));
         match fs::symlink_metadata(&path) {
             Ok(meta) if meta.is_file() => {
                 let f = Found::new(path, &meta);
$ find ~/lab/mess/notes -name 'caf*' | sweep find --from - -z | od -c
0000000   /   h   o   m   e   /   l   e   a   r   n   e   r   /   l   a
0000020   b   /   m   e   s   s   /   n   o   t   e   s   /   c   a   f
0000040 351   .   t   x   t  \0
0000046
$ find ~/lab/mess/notes -type f | sweep find --from -
/home/learner/lab/mess/notes/.todo.txt.swp
/home/learner/lab/mess/notes/caf�.txt
/home/learner/lab/mess/notes/todo.txt
/home/learner/lab/mess/notes/todo.txt~
```

- `split(b'\n')` replaces `lines()`. Nothing is checked or converted, so any bytes are a path. `line.is_empty()` works on a `Vec<u8>` as it did on a `String`.
- `OsString::from_vec(line)` takes the `Vec<u8>` without copying it, and `PathBuf::from` takes the `OsString` the same way.
- `split` doesn't remove a carriage return, which `lines()` did. On Linux a path can end with one, so it's kept.

The `caf` file goes through now, and with `-z`, `od -c` shows the byte `351` came out as it went in. The last command lists `notes` with `find -type f`: the hidden `.todo.txt.swp` is found, though `sweep` skips hidden files. `--hidden`, `--exclude` and `--max-depth` are rules for the walk, and with `--from` there's no walk. The other filters still apply.

Last, clippy, rustfmt and the tests:

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

| | Reads | Writes |
|---|---|---|
| Trait | `Read`: `read`, `read_exact`, `read_to_end` | `Write`: `write`, `write_all`, `flush` |
| With a buffer | `BufReader`, and `BufRead`: `lines`, `split`, `read_line` | `BufWriter`, `LineWriter` |
| Standard stream | `io::stdin().lock()`, a `Read` and a `BufRead` | `io::stdout().lock()`, a `Write` with a line buffer |
| Ends | a read that returns 0 | `flush`, then the drop |

The practice tasks finish what `-z` and the `Write` parameter started. `-z`'s help says it applies to what `sweep` reads, and `--from` still splits at newlines. And `stats` still prints with `println!`, so `sweep stats` can panic in a pipeline; it gets a `Write` parameter and an `--output` file.
## Check yourself

```quiz
id: short-read
question: "`reads` used a 1 MiB buffer, and through a pipe each `read` returned 65536 bytes at most. What does that mean for code that needs exactly 4096 bytes from a reader?"
options:
  - text: "One `read` may return fewer, even before the end, so it has to loop, or call `read_exact`, which loops until the buffer is full"
    correct: true
  - text: "Nothing: 4096 is below 65536, so one `read` always returns all of them"
    why: "A read returns what's there when it's called. If the writer at the other end has only written 100 bytes so far, a read returns those 100."
  - text: "A `read` that returns fewer bytes than the buffer holds means the end of the stream"
    why: "The end is a read that returns 0. A short read is normal, and the docs say so: it isn't an error, even before the end."
explain: "How much a read returns depends on the other end: a file filled the whole megabyte, and a pipe gave what it held. `read_exact`, `read_to_end` and `BufRead`'s methods loop over `read` for you."
```

```quiz
id: line-buffered-anywhere
question: "With `println!`, 1000 lines took 1000 calls to `write` into `/dev/null`, a pipe and a file. Through a `BufWriter`, they took 2. Why?"
options:
  - text: "Standard output is line-buffered whatever it's connected to, so each newline is a `write`; a `BufWriter` collects 8 KiB before it writes"
    correct: true
  - text: "`println!` only makes a `write` for each line when standard output is a terminal"
    why: "That's what the docs describe, and none of the three was a terminal. The counts were 1000 for each."
  - text: "A `BufWriter` compresses the output"
    why: "It writes the same bytes, 8893 of them. It just writes them in two pieces, one when the buffer was full and one at `flush`."
explain: "Each `write` is a system call. A buffer turns many small writes into a few large ones, which is what `sweep`'s `BufWriter` over the locked standard output does."
```

```quiz
id: broken-pipe-panic
question: "Before this lesson, `sweep find ~/lab/big | head -n 1` printed a panic message and exited with status 101. What was the panic about?"
options:
  - text: "`head` exited after one line, so `println!`'s next `write` failed with `EPIPE`, and `println!` panics when a write fails"
    correct: true
  - text: "The kernel killed `sweep` with `SIGPIPE`"
    why: "That's what happens to `cat` or `ls`. A Rust program ignores `SIGPIPE`, so the `write` returns the error instead, and the panic came from `println!`."
  - text: "20000 lines are too many for a pipe"
    why: "A pipe takes any amount, 64 KiB at a time, as long as something reads it. The trouble is that `head` stopped reading."
explain: "`main` now treats `io::ErrorKind::BrokenPipe` as the end of the job: whatever reads the output doesn't want more, so `sweep` exits quietly with status 0."
```

```quiz
id: flush-before-drop
question: "Without the explicit `flush`, `sweep find -x locked ~/lab/mess > /dev/full` printed nothing and exited with status 0. Why?"
options:
  - text: "The output fit in the `BufWriter`'s buffer, so the only `write` happened when it was dropped, and a drop ignores errors"
    correct: true
  - text: "`/dev/full` accepts writes that are smaller than 8 KiB"
    why: "It refuses every write. With the `flush`, the same command reported No space left on device and exited with status 1."
  - text: "`process::exit` skipped the drop, so nothing was written"
    why: "`run` returned `Ok`, so `main` didn't call `process::exit`. `main` returned, and the `BufWriter` was dropped, which wrote and lost the error."
explain: "A drop can't return an error, so `BufWriter`'s drop ignores it. Calling `flush` writes the buffer while there's still someone to return the error to."
```

```quiz
id: closure-question-mark
question: "`clean`'s dry run used to print inside `destination(…).and_then(|to| { … })`. Why did writing with `?` turn it into a `match`?"
options:
  - text: "A `?` inside a closure returns from the closure, so a failed write would have become that file's error, printed, and the loop would have gone on"
    correct: true
  - text: "`writeln!` can't be called inside a closure"
    why: "It can, and its `?` works there too. It just returns from the closure, whose result is the file's result."
  - text: "`and_then` can't return an `io::Result`"
    why: "It does: it returned the `io::Result<()>` of moving the file. The problem is which function the error goes back to."
explain: "In a `match`, the `?` is in `clean` itself, so an error writing the output leaves `clean` and goes back to `main`, while an error moving one file is still printed and skipped."
```

```quiz
id: why-nul
question: "Why does `sweep find -z` end each path with a NUL byte, rather than a newline?"
options:
  - text: "A path can contain any byte except NUL, newlines included, so a NUL is the one separator that can't be part of a path"
    correct: true
  - text: "`xargs` can't read newlines"
    why: "It splits at newlines and spaces by default. That's the trouble: a name with a space or a newline is split too."
  - text: "A NUL makes the path valid UTF-8"
    why: "The path's own bytes are written as they are, 0xE9 included. The NUL only marks where each one ends."
explain: "With `-z`, `sweep` also writes the path's bytes with `as_bytes()`, not `display()`, so a name that isn't UTF-8 reaches `xargs -0` and `ls` intact."
```

```quiz
id: box-dyn-bufread
question: "Why does `open` return a `Box<dyn BufRead>`?"
options:
  - text: "It returns a `StdinLock` for `-` and a `BufReader<File>` otherwise, two types, and a function returns one type, so both are boxed behind the trait"
    correct: true
  - text: "`BufRead` can't be returned any other way"
    why: "A function can return `impl BufRead` when it always returns the same type. Here it returns one of two."
  - text: "So the reader can be read from two threads"
    why: "A `Box<dyn BufRead>` isn't `Send` at all. The box is about the type being chosen at run time."
explain: "`Box<dyn BufRead>` implements `BufRead`, so `listed` calls `split` on it without knowing which reader it got. The cost is a call through the vtable, which is nothing next to the system calls."
```

```quiz
id: lines-utf8
question: "`find ~/lab/mess/notes -name 'caf*' | sweep find --from -` failed with stream did not contain valid UTF-8. What did `split(b'\\n')` change?"
options:
  - text: "`lines()` makes a `String` of each line and fails on bytes that aren't UTF-8; `split` gives each line as a `Vec<u8>`, which `OsString::from_vec` turns into a path as it is"
    correct: true
  - text: "`split` replaces the bytes that aren't UTF-8 with U+FFFD"
    why: "Then the path would name a file that doesn't exist, as `display()`'s output did with `xargs`. `split` changes nothing: `od -c` showed the byte `351` came out as it went in."
  - text: "`split` reads the whole input at once"
    why: "It reads through the same buffer as `lines()`, one line at a time. Only what each line becomes differs."
explain: "A path on Linux is bytes, so a list of paths is bytes too. Reading it as text made one odd name stop the whole command."
```
## Practice

```task
id: zero-from
title: NUL-separated lists
goal: |
  `-z`'s help says the NUL bytes are for what `sweep` prints and for what it reads, and so far it's only what it prints: `--from` splits its list at newlines whatever `-z` says. Make `--from` read NUL-separated paths with `-z`, in `~/lab/sweep`'s `src/walk.rs` and `src/main.rs`:

  - `find ~/lab/mess -type f -print0 | sweep find -z --from -` finds every file `find` listed, including one whose name has a newline in it, and one whose name isn't UTF-8.
  - The other filters still apply: `-z --from - -e log` finds only the logs.
  - It's the same for `stats` and `clean`: `sweep stats -z --from -` counts NUL-separated paths.
  - Without `-z`, `--from` reads one path per line, as it does now.

  `cargo test` still passes.
hints:
  - "`split` takes the byte to split at, so `listed` can take that byte as a parameter: `b'\\0'` or `b'\\n'`. Each piece comes without the byte at its end, as with the newlines."
  - "`-z` is parsed into `cli.zero_terminated`, which `main` can see and `walk` can't, since `Filter` doesn't have it. `walk::find` can take it as a second parameter, and each of its three callers in `run` passes it."
  - "A path with a newline in it can't be typed into a list of lines, which is the point. `printf 'two\\nlines'` makes such a name, and `find -print0` lists it in one piece."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 5
checks:
  - name: "`-z --from -` reads NUL-separated paths, newlines and odd bytes included"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-z; rm -rf $F; mkdir -p $F
      truncate -s 20 "$F/$(printf 'two\nlines.log')"; truncate -s 30 "$F/$(printf 'caf\351.log')"
      truncate -s 10 $F/plain.log; truncate -s 5 $F/notes.txt
      find $F -type f -print0 | $b find -z --from - 2> /dev/null | LC_ALL=C tr '\0\n\351' '|%E'; echo
    expect: "/var/tmp/sweep-z/cafE.log|/var/tmp/sweep-z/notes.txt|/var/tmp/sweep-z/plain.log|/var/tmp/sweep-z/two%lines.log|"
    timeout: 180
  - name: "The filters apply to a NUL-separated list"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-z; rm -rf $F; mkdir -p $F
      truncate -s 20 "$F/$(printf 'two\nlines.log')"; truncate -s 30 "$F/$(printf 'caf\351.log')"
      truncate -s 10 $F/plain.log; truncate -s 5 $F/notes.txt
      find $F -type f -print0 | $b find -z --from - -e log 2> /dev/null | LC_ALL=C tr '\0\n\351' '|%E'; echo
    expect: "/var/tmp/sweep-z/cafE.log|/var/tmp/sweep-z/plain.log|/var/tmp/sweep-z/two%lines.log|"
    timeout: 180
  - name: "`stats` reads a NUL-separated list with `-z`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-z; rm -rf $F; mkdir -p $F
      truncate -s 20 "$F/$(printf 'two\nlines.log')"; truncate -s 30 "$F/$(printf 'caf\351.log')"
      truncate -s 10 $F/plain.log; truncate -s 5 $F/notes.txt
      find $F -type f -print0 | $b stats -z --from - 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "log 3 60\ntxt 1 5\ntotal 4 65"
    timeout: 180
  - name: "`clean` reads a NUL-separated list with `-z`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-z; rm -rf $F; mkdir -p $F
      truncate -s 20 "$F/$(printf 'two\nlines.log')"; truncate -s 30 "$F/$(printf 'caf\351.log')"
      truncate -s 10 $F/plain.log; truncate -s 5 $F/notes.txt
      find $F -type f -print0 | $b clean -n --delete --yes -z --from - -e txt 2> /dev/null
    expect: "would delete /var/tmp/sweep-z/notes.txt\nwould clean 1 file, 5"
    timeout: 180
  - name: "Without `-z`, `--from` still reads lines"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-z; rm -rf $F; mkdir -p $F
      truncate -s 20 "$F/$(printf 'two\nlines.log')"; truncate -s 30 "$F/$(printf 'caf\351.log')"
      truncate -s 10 $F/plain.log; truncate -s 5 $F/notes.txt
      printf '%s\n' $F/plain.log $F/notes.txt | $b find --from - 2> /dev/null
    expect: "/var/tmp/sweep-z/notes.txt\n/var/tmp/sweep-z/plain.log"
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
          Command::Stats { filter } => stats::print(&walk::find(filter, cli.zero_terminated)?),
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
```

```task
id: stats-output
title: Counts to a file
goal: |
  `stats` still prints with `println!`, so `sweep stats` in a pipeline with `head` panics, and so does `sweep stats > /dev/full`. Make it write through a `Write`, as the rest of `sweep` does, and give it an option to write to a file, in `~/lab/sweep`'s `src/stats.rs`, `src/cli.rs` and `src/main.rs`:

  - `stats::print` takes `out: &mut impl Write` after `found`, writes its lines to it, and returns an `io::Result<()>`. Without the new option, `stats` writes to `run`'s `out`, so a closed pipe ends it quietly with status 0, and `> /dev/full` is an error and status 1.
  - `sweep stats -o FILE`, or `--output FILE`, writes the counts to FILE, created or replaced, and nothing to standard output. `-o -` is standard output, as without `-o`.
  - A FILE that can't be created is an error whose message names it, and exit status 1.
  - The file is written through a `BufWriter`, and an error writing it, like a full disk, is an error and exit status 1, not lost.

  `cargo test` still passes.
hints:
  - "`stats` is a struct variant, `Stats { filter, output }`, with `output: Option<PathBuf>` and `#[arg(short, long, value_name = \"FILE\")]`. `Command::filter` matches `Command::Stats { filter }`, which has to become `Command::Stats { filter, .. }` once there's a second field."
  - "`File::create` makes or empties a file, and its error doesn't name it. `open` in `walk.rs` shows how to make an `io::Error` that does, with `map_err`."
  - "Dropping a `BufWriter` writes what's left in it and ignores the error. `/dev/full` takes no bytes at all, so `sweep stats -o /dev/full` tells you whether yours flushes by hand."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 5
checks:
  - name: "`-o FILE` writes the counts to FILE, and nothing to standard output"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      rm -f /var/tmp/sweep-stats.txt
      $b stats -o /var/tmp/sweep-stats.txt $F > /var/tmp/sweep-stdout.txt 2> /dev/null
      echo "standard output: $(wc -c < /var/tmp/sweep-stdout.txt) bytes"
      LC_ALL=C awk '{$1 = $1; print}' /var/tmp/sweep-stats.txt
    expect: "standard output: 0 bytes\n- 1 10\nlog 3 4.0K\nmd 1 7\ntmp 1 300\nzip 1 5\ntotal 7 4.3K"
    timeout: 180
  - name: "`--output -` is standard output, and the filters still apply"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats --output - -e log $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
      $b stats -e zzz $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "log 3 4.0K\ntotal 3 4.0K\ntotal 0 0"
    timeout: 180
  - name: "A file that can't be created is an error that names it, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      err=$($b stats -o /var/tmp/no-such-dir/stats.txt $F 2>&1 > /dev/null); st=$?
      case $err in *no-such-dir/stats.txt*) echo "names the file, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names the file, exit status 1"
    timeout: 180
  - name: "An error writing the file isn't lost"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats -o /dev/full $F 2> /var/tmp/sweep-err.txt; st=$?
      echo "exit status: $st, errors: $(grep -c 'No space left' /var/tmp/sweep-err.txt)"
    expect: "exit status: 1, errors: 1"
    timeout: 180
  - name: "`stats > /dev/full` is an error, not a panic"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats $F > /dev/full 2> /var/tmp/sweep-err.txt; st=$?
      echo "exit status: $st, errors: $(grep -c 'No space left' /var/tmp/sweep-err.txt), panics: $(grep -c panicked /var/tmp/sweep-err.txt)"
    expect: "exit status: 1, errors: 1, panics: 0"
    timeout: 180
  - name: "`stats | head -n 1` ends quietly"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-many; rm -rf $G; mkdir -p $G; (cd $G && seq -w 1 5000 | sed 's/^/f.e/' | xargs touch)
      { $b stats $G 2> /var/tmp/sweep-err.txt; echo "exit status: $?" > /var/tmp/sweep-st.txt; } | head -n 1 > /dev/null
      echo "$(cat /var/tmp/sweep-st.txt), panics: $(grep -c panicked /var/tmp/sweep-err.txt)"
    expect: "exit status: 0, panics: 0"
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
```
