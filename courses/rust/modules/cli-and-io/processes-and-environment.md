---
id: processes-and-environment
title: "Processes and environment"
summary: "Every program starts with what its parent gives it: arguments, standard streams, a working directory and environment variables, and it can start programs of its own. This lesson reads environment variables with `var` and `var_os`, makes `sweep`'s trash follow `XDG_DATA_HOME`, runs programs with `Command` and reads how each one ended, collects a program's output, and gives `sweep` an `--ignored` that asks `git check-ignore` about every file through two pipes: first in a way that hangs once there are enough files, then with a thread that writes while the main thread reads."
minutes: 55
objectives:
  - "Read environment variables with `env::var` and `env::var_os`, and say what each returns for a variable that isn't set, or isn't Unicode"
  - "Run a program with `Command`, its arguments passed as they are with no shell, and choose between `status`, `output` and `spawn`"
  - "Read an `ExitStatus`: an exit code, or the signal that ended the program, and tell a program that failed from one that couldn't run"
  - "Set a child's environment and working directory with `env`, `env_clear` and `current_dir`"
  - "Write to a child's standard input while reading its output, and explain why writing everything first can deadlock"
sources:
  - title: "Module std::process"
    url: https://doc.rust-lang.org/std/process/index.html
  - title: "Struct std::process::Command"
    url: https://doc.rust-lang.org/std/process/struct.Command.html
  - title: "Struct std::process::Child"
    url: https://doc.rust-lang.org/std/process/struct.Child.html
  - title: "Struct std::process::ExitStatus"
    url: https://doc.rust-lang.org/std/process/struct.ExitStatus.html
  - title: "Struct std::process::Stdio"
    url: https://doc.rust-lang.org/std/process/struct.Stdio.html
  - title: "Module std::env"
    url: https://doc.rust-lang.org/std/env/index.html
  - title: "Function std::env::var"
    url: https://doc.rust-lang.org/std/env/fn.var.html
resources:
  - title: "git-check-ignore"
    url: https://git-scm.com/docs/git-check-ignore
    kind: reference
    note: "The command `--ignored` runs: what it prints, `--stdin` and `-z`, its exit statuses, and `--verbose`, which also says which pattern in which file matched."
  - title: "XDG Base Directory Specification"
    url: https://specifications.freedesktop.org/basedir-spec/latest/
    kind: reference
    note: "Where programs keep their data, configuration and cache on Linux: `XDG_DATA_HOME` and its default, `~/.local/share`, and the rule that a relative path in these variables is ignored."
---
## Programs that run programs

So far `sweep` has worked on files. This lesson is about processes: what a program gets from the one that started it, and how it starts others. It starts from `~/lab/sweep` as lesson 4 left it, with both practice tasks done: `stats` takes `--json`, and rules take numbers. If you skipped them, their solutions are in lesson 4's practice tasks. In a new terminal, define the alias again, make lesson 2's mess again with its script, and go to `~/lab/sweep`, where this lesson's commands run:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ sh ~/lab/mess.sh
$ cd ~/lab/sweep
```

When a program starts, its parent has already chosen four things for it: its arguments, which lesson 1 parsed with clap; its standard input, output and error, which lesson 3 wrote to; its working directory, where relative paths start; and its environment, a list of `NAME=value` strings. `std::env` reads the ones the running program has: "This module contains functions to inspect various aspects such as environment variables, process arguments, the current directory, and various other important directories." `std::process` is the other half: "This module is mostly concerned with spawning and interacting with child processes, but it also provides abort and exit for terminating the current process." A child gets the same four things from the program that runs it: by default, copies of that program's own, and `Command` can change each one.

## Reading the environment

`examples/env.rs` reads three variables two ways each, then runs a program with an environment of its own. `HOME` is set in every login, `SWEEP_NOPE` is set nowhere, and the command line sets `NAME`, for that one command, to bytes that aren't UTF-8:

```console runnable
$ cat examples/env.rs
//! Reads three environment variables, each with `var` and with `var_os`, then runs `env`, which
//! prints its environment, with an environment of its own.

use std::env;
use std::process::Command;

fn main() {
    for name in ["HOME", "SWEEP_NOPE", "NAME"] {
        println!("var({name}) = {:?}", env::var(name));
        println!("var_os({name}) = {:?}", env::var_os(name));
    }
    let out = Command::new("env")
        .env_clear()
        .env("GREETING", "hello")
        .output()
        .expect("env runs");
    print!("env printed: {}", String::from_utf8_lossy(&out.stdout));
}
$ NAME=$(printf 'caf\351') cargo run -q --example env
var(HOME) = Ok("/home/learner")
var_os(HOME) = Some("/home/learner")
var(SWEEP_NOPE) = Err(NotPresent)
var_os(SWEEP_NOPE) = None
var(NAME) = Err(NotUnicode("caf\xE9"))
var_os(NAME) = Some("caf\xE9")
env printed: GREETING=hello
```

- `env::var(name)` returns a `Result<String, VarError>`. `HOME` is set, and its value is UTF-8, so it's `Ok`, with the value as a `String`.
- `env::var_os(name)` returns an `Option<OsString>`: the value as the bytes it is, like a path in lesson 2, or `None`. `{:?}` writes an `OsString` in quotes, like a string.
- `SWEEP_NOPE` isn't set: `var` gives `Err(NotPresent)`, and `var_os` gives `None`.
- `$(printf 'caf\351')` is four bytes, `c`, `a`, `f` and `0xE9`, which is é in Latin-1 and isn't UTF-8: the same bytes as lesson 2's `café.txt`. `NAME=…` written before a command sets the variable in that command's environment only. `cargo` got it, and passed it on to the example it ran.
- `var` can't return those bytes as a `String`, so it's `Err(NotUnicode(…))`, and the error holds the value, an `OsString`, whose `{:?}` writes the byte that isn't UTF-8 as `\xE9`. The docs: "Returns VarError::NotUnicode if the variable’s value is not valid Unicode. If this is not desired, consider using var_os." `var_os` gave it back as it is.

So `var` is for a value that's text to read, a number or a name, where a value that isn't Unicode is an error, or a reason to use a default. `var_os` is for a value that's passed on as it is, like a path.

The last line is the child. `Command::new("env")` makes a command for the program `env`, which prints its environment. `.env_clear()` takes away everything the child would have inherited, `.env("GREETING", "hello")` adds one variable, and `.output()` runs it and collects what it printed, which `print!` writes after `env printed: `. The child saw that one variable, out of the dozens the example has. By default it would have seen them all: "Child processes will inherit environment variables from their parent process by default. Environment variables explicitly set using Command::env take precedence over inherited variables."

`env_clear` also took `PATH`, the list of directories that a program's name is looked up in, and `env` was found anyway. `Command` looks a name up in the child's `PATH`, and when the child has none: "If env_clear or env_remove removes PATH without a replacement, execvp falls back to an OS-defined default (typically /bin:/usr/bin), not the parent’s PATH." `env` is `/usr/bin/env`, in that default.

`Command::env` changes the child's environment, and leaves the program's own alone. Changing the program's own, with `env::set_var`, is marked ⚠ in the module's list of functions: in the 2024 edition it's `unsafe`, because on most Unix systems, another thread reading the environment at the same moment is undefined behavior. A program gives its children values through `Command::env`, not by changing its own environment first.

## Where the trash goes

`sweep clean` moves files to `~/.local/share/sweep/trash`, which `default_trash` in `main.rs` builds from the home directory. That's the default of a convention most Linux programs follow, the XDG Base Directory Specification: a program's data goes in the directory that `XDG_DATA_HOME` names, and when it isn't set, in `~/.local/share`. Someone who keeps their data elsewhere sets the variable once, and every program that follows the convention puts its data there. The specification also says that every path in these variables must be absolute, and that a relative one is invalid, and ignored. Make `default_trash` follow it:

```console runnable
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 23:27:32.577641014 +0000
+++ src/main.rs	2026-10-15 23:27:32.584641014 +0000
@@ -133,9 +133,12 @@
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
$ sweep clean -n -e log -x locked ~/lab/mess | head -n 1
would move /home/learner/lab/mess/logs/run.log to /home/learner/.local/share/sweep/trash/1792106852/home/learner/lab/mess/logs/run.log
$ XDG_DATA_HOME=/var/tmp/data sweep clean -n -e log -x locked ~/lab/mess | head -n 1
would move /home/learner/lab/mess/logs/run.log to /var/tmp/data/sweep/trash/1792106852/home/learner/lab/mess/logs/run.log
$ XDG_DATA_HOME=data sweep clean -n -e log -x locked ~/lab/mess | head -n 1
would move /home/learner/lab/mess/logs/run.log to /home/learner/.local/share/sweep/trash/1792106852/home/learner/lab/mess/logs/run.log
```

- `env::var_os("XDG_DATA_HOME")` reads the variable as an `OsString`, since it's a path, and `.map(PathBuf::from)` makes it a `PathBuf`, still in an `Option`.
- `.filter(|dir| dir.is_absolute())` turns `Some` into `None` when the path doesn't start at `/`. That covers an empty value too: an empty path isn't absolute, and the specification treats an empty variable like one that isn't set.
- `.unwrap_or_else(…)` makes the default, when there's no usable value: `env::home_dir()`, which "Returns the path of the current user’s home directory if known", joined with `.local/share`. On Unix, that's `$HOME`, or, when `HOME` isn't set, the home directory in the user database. `unwrap_or_default()` makes it an empty path when neither is known, as before. `sweep/trash` goes on the end either way.
- `-n` only says what `clean` would do, and its first line says where to. Without the variable, the trash is in `~/.local/share`, as before. With `XDG_DATA_HOME=/var/tmp/data`, it's under `/var/tmp/data`. With `XDG_DATA_HOME=data`, a relative path, the variable is ignored, and the trash is back in `~/.local/share`. The number in each path is the time of the run, in seconds since 1970, which gives each clean a directory of its own.

## Running a program

`Command` builds a command: a program, its arguments, and what to change about what it inherits. Then one of three methods runs it. `status` waits for the program to end, and returns how it ended. `output` waits too, and also collects what the program printed. `spawn` starts it and returns at once, with a handle to the running program. `examples/run.rs` runs whatever program its arguments name, with `status`, and prints what it got back:

```console runnable
$ cat examples/run.rs
//! Runs a program with its arguments, and says how it ended.

use std::env;
use std::os::unix::process::ExitStatusExt;
use std::process::{self, Command};

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let Some((program, rest)) = args.split_first() else {
        eprintln!("usage: run PROGRAM [ARG]...");
        process::exit(2);
    };
    match Command::new(program).args(rest).status() {
        Ok(status) => println!(
            "run: {status}; success: {}, code: {:?}, signal: {:?}",
            status.success(),
            status.code(),
            status.signal()
        ),
        Err(e) => println!("run: can't run {program}: {e}; kind: {:?}", e.kind()),
    }
}
$ cargo run -q --example run -- ls -d /tmp ~/lab/nothing
ls: cannot access '/home/learner/lab/nothing': No such file or directory
/tmp
run: exit status: 2; success: false, code: Some(2), signal: None
$ cargo run -q --example run -- sh -c 'kill -TERM $$'
run: signal: 15 (SIGTERM); success: false, code: None, signal: Some(15)
$ cargo run -q --example run -- no-such-program
run: can't run no-such-program: No such file or directory (os error 2); kind: NotFound
$ cargo run -q --example run -- ~/lab/mess/notes/todo.txt
run: can't run /home/learner/lab/mess/notes/todo.txt: Permission denied (os error 13); kind: PermissionDenied
$ cargo run -q --example run -- echo 'one argument; no shell' '$HOME' '*'
one argument; no shell $HOME *
run: exit status: 0; success: true, code: Some(0), signal: None
```

- `args.split_first()` splits the arguments into the first, the program, and a slice of the rest, or gives `None` when there are none, which `let … else` turns into a usage message and exit status 2.
- `Command::new(program)` takes the program's name or path: "If program is not an absolute path, the PATH environment variable will be searched in an OS-defined way." `.args(rest)` adds the arguments, and `.status()` runs it: "Executes a command as a child process, waiting for it to finish and collecting its status." Its streams are the example's own: "By default, stdin, stdout and stderr are inherited from the parent." So the child writes straight to the terminal, and the example prints its line after the child has ended.
- `Ok(status)` holds an `ExitStatus`, and `{status}` writes how the program ended. `success()` is `true` for exit status 0 and nothing else. `code()` is the exit status, when there is one. `signal()` is the signal that ended the program, if one did. It comes from `ExitStatusExt`, the trait imported from `std::os::unix::process`, since only Unix has signals, as lesson 2's `OsStrExt` is Unix only.
- `Err(e)` means the program never ran, and there's no status at all: `e` says why, and `e.kind()` is its `io::ErrorKind`.

Each run ends a different way:

- `ls -d /tmp ~/lab/nothing` printed an error for the path that doesn't exist, then `/tmp`, both straight to the terminal, and exited with status 2: `ls` uses 1 for minor problems, and 2 when it can't reach a path it was given. `code()` is `Some(2)`, and `signal()` is `None`.
- `sh -c 'kill -TERM $$'` runs a shell that sends `SIGTERM`, signal 15, to itself: `$$` is the shell's own process ID, and the single quotes kept your shell from expanding it first. A process killed by a signal never exits with a status, so `code()` is `None`, and `signal()` is `Some(15)`. The docs: "On Unix, this will return None if the process was terminated by a signal." And: "Signal termination is not considered a success, and success is defined as a zero exit status." Code that calls `code().unwrap()` panics here. Check `success()`, and when it's `false`, say which code or signal it was, as `ExitStatus`'s `Display` does.
- `no-such-program` isn't in any directory in `PATH`, so `status` returned `Err`, of kind `NotFound`. A shell prints `command not found` and sets `$?` to 127, a status it makes up, since nothing ran that could exit with one. Rust returns the error instead, and the program decides what to say.
- `~/lab/mess/notes/todo.txt` is a file, but not an executable one. Its name has a `/` in it, so there's no search: the system tried to run that file, and refused, with kind `PermissionDenied`.
- `echo 'one argument; no shell' '$HOME' '*'` shows what `Command` doesn't do. Your shell read the line, removed the quotes, and gave the example three arguments, which it passed to `echo` as they were: `;` didn't end a command, `$HOME` wasn't replaced, and `*` wasn't a list of files. The docs: "Note that the arguments are not passed through a shell, but given literally to the program. This means that shell syntax like quotes, escaped characters, word splitting, glob patterns, variable substitution, etc. have no effect." And: "On Unix systems arguments are passed to a new process as an array of strings". An argument can hold any byte, spaces included, and nothing needs quoting or escaping. A file name can't turn into a command, either, which is why a program builds a `Command` with `args` rather than one string for `sh -c`.

## Collecting output

`output` runs a program as `status` does, but gives it pipes for its output instead of the terminal: "Executes the command as a child process, waiting for it to finish and collecting all of its output." `examples/output.rs` runs `git status --short` in a directory, with `current_dir`, and prints the three parts of what `output` returns:

```console runnable
$ cat examples/output.rs
//! Runs `git status --short` in a directory, collecting what it prints, and shows the three parts
//! of the result.

use std::env;
use std::process::Command;

fn main() {
    let dir = env::args().nth(1).unwrap_or_else(|| ".".to_string());
    let out = Command::new("git")
        .args(["status", "--short"])
        .current_dir(&dir)
        .output()
        .expect("git runs");
    println!("status: {}", out.status);
    println!("stdout: {:?}", String::from_utf8_lossy(&out.stdout));
    println!("stderr: {:?}", String::from_utf8_lossy(&out.stderr));
}
$ cargo run -q --example output
status: exit status: 0
stdout: "?? .gitignore\n?? Cargo.lock\n?? Cargo.toml\n?? examples/\n?? rules.toml\n?? src/\n"
stderr: ""
$ cargo run -q --example output -- /var/tmp
status: exit status: 128
stdout: ""
stderr: "fatal: not a git repository (or any of the parent directories): .git\n"
```

- `.args(["status", "--short"])` takes any iterator of arguments, here an array. `.current_dir(&dir)` sets the child's working directory, `.` unless the example is given one, and leaves the example's own alone.
- `output()` returns an `io::Result<Output>`, which is `Err` only when `git` couldn't run at all, and `expect` turns that into a panic. `Output` has three fields: `status`, an `ExitStatus`, and `stdout` and `stderr`, each a `Vec<u8>`, since a program can write any bytes. `String::from_utf8_lossy` turns them into text to print, and `{:?}` shows the `\n`s.
- On the streams, the docs say: "By default, stdout and stderr are captured (and used to provide the resulting output). Stdin is not inherited from the parent and any attempt by the child process to read from the stdin stream will result in the stream immediately closing." Nothing reached the terminal except what the example printed.
- In `~/lab/sweep`, `git` exited with 0, and listed every file as `??`, untracked: `cargo new` made the directory a git repository, and nothing has been committed. `target/` isn't listed, because `cargo new` also wrote a `.gitignore` with `/target` in it.
- In `/var/tmp`, which isn't in a repository, `git` exited with 128, its status for a fatal error, printed nothing to `stdout`, and wrote its message to `stderr`. That's still `Ok`: `git` ran, and failed. A program that runs another checks both, the `Result` for whether it ran, and the status for whether it worked.

## Asking git what it ignores

A project's `.gitignore` already lists what its owner considers clutter: build output, logs, editor backups. `sweep find --ignored` will keep only the files that git ignores. git's rules for that are long: a `.gitignore` in any directory, `!` to un-ignore a path, patterns for directories only, a global file of patterns, and more. Rather than write them all again, `sweep` will ask git, with `git check-ignore`. First, make `~/lab/mess` a repository with a `.gitignore`, and ask git about four paths:

```console runnable
$ git -C ~/lab/mess init -q && printf '%s\n' 'target/' '*.log' '*~' > ~/lab/mess/.gitignore && cat ~/lab/mess/.gitignore
target/
*.log
*~
$ git -C ~/lab/mess check-ignore logs/build.log notes/todo.txt~ notes/todo.txt app/target/debug/app; echo "exit status: $?"
logs/build.log
notes/todo.txt~
app/target/debug/app
exit status: 0
```

- `git -C DIR` runs git as if it had been started in `DIR`, so your shell stays where it is. `init -q` makes the repository without printing anything.
- The `.gitignore` has three patterns. `target/` is any directory named `target`, and everything in it. `*.log` is any file whose name ends in `.log`, in any directory. `*~` is any file whose name ends in `~`, the backup copy that some editors leave.
- `check-ignore` printed the three paths, of the four it got, that git ignores, and left out `notes/todo.txt`. `app/target/debug/app` is ignored because a directory it's in is. The exit status is 0 when at least one path is ignored, 1 when none is, and 128 for a fatal error, like being run outside a repository.

For programs, `check-ignore` has two options. `--stdin` reads the paths from standard input, one per line, instead of from its arguments, so there's no limit on how many. `-z` ends each path with a NUL byte, both in what it reads and in what it prints, so a path can hold any byte, as with `sweep -z` in lesson 3. git answers with each path written the way it was given, so `sweep` will send paths relative to the directory git runs in, and join each answer back onto that directory. Two more things to know: a file that git already tracks isn't reported, even when a pattern matches it, and an absolute path outside the repository is a fatal error.

## --ignored, a first version

`src/git.rs` runs `git check-ignore --stdin -z` once in each directory that `sweep` searches, writes it the paths of the files found under that directory, and reads its answers. `cli.rs` gets the flag, `walk.rs` uses it once the files are found, and `main.rs` gets the module:

```console runnable
$ cat src/git.rs
//! Asking git which files it ignores, with `git check-ignore`.

use std::collections::HashSet;
use std::ffi::OsStr;
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::walk::Found;

/// The paths of the files that git ignores, of those found under the directories in `roots`. git
/// is asked once in each directory, about the files under it.
pub fn ignored(roots: &[PathBuf], found: &[Found]) -> io::Result<HashSet<PathBuf>> {
    let mut ignored = HashSet::new();
    for root in roots {
        // git takes paths relative to the directory it runs in, and answers with them as given
        let paths: Vec<&Path> = found
            .iter()
            .filter_map(|f| f.path.strip_prefix(root).ok())
            .collect();
        if paths.is_empty() {
            continue;
        }
        for path in check_ignore(root, &paths)? {
            ignored.insert(root.join(path));
        }
    }
    Ok(ignored)
}

/// Runs `git check-ignore` in `dir`, writes it the paths, and returns the ones it says are ignored.
fn check_ignore(dir: &Path, paths: &[&Path]) -> io::Result<Vec<PathBuf>> {
    let mut child = Command::new("git")
        .args(["check-ignore", "--stdin", "-z"])
        .current_dir(dir)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| io::Error::new(e.kind(), format!("can't run git: {e}")))?;
    let mut stdin = child.stdin.take().expect("stdin is piped");
    for path in paths {
        stdin.write_all(path.as_os_str().as_bytes())?;
        stdin.write_all(b"\0")?;
    }
    // dropping stdin closes the pipe, and git sees the end of the list
    drop(stdin);
    let output = child.wait_with_output()?;
    match output.status.code() {
        // 0: some of the paths are ignored; 1: none of them are
        Some(0 | 1) => {}
        _ => {
            let message = String::from_utf8_lossy(&output.stderr);
            return Err(io::Error::other(format!(
                "{}: git check-ignore failed, {}: {}",
                dir.display(),
                output.status,
                message.trim_end()
            )));
        }
    }
    Ok(output
        .stdout
        .split(|&b| b == b'\0')
        .filter(|path| !path.is_empty())
        .map(|path| PathBuf::from(OsStr::from_bytes(path)))
        .collect())
}
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 23:27:33.296680000 +0000
+++ src/cli.rs	2026-10-15 23:27:33.307680000 +0000
@@ -92,6 +92,10 @@
     #[arg(long, value_name = "FILE")]
     pub rules: Option<PathBuf>,
 
+    /// Only files that git ignores, asking git in each directory searched
+    #[arg(long, conflicts_with = "from")]
+    pub ignored: bool,
+
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
     pub extensions: Vec<String>,
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 23:27:33.297680000 +0000
+++ src/walk.rs	2026-10-15 23:27:33.317680000 +0000
@@ -11,6 +11,7 @@
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
+use crate::git;
 use crate::rules::Rules;
 
 /// A file that matched, with what the filters found out about it.
@@ -36,6 +37,10 @@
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
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 23:27:33.297680000 +0000
+++ src/main.rs	2026-10-15 23:27:33.322680000 +0000
@@ -2,6 +2,7 @@
 
 mod clean;
 mod cli;
+mod git;
 mod json;
 mod rules;
 mod show;
$ sweep find --ignored -x locked ~/lab/mess
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/app/target/debug/deps/app-3f2a.d
/home/learner/lab/mess/logs/build.log
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
/home/learner/lab/mess/notes/todo.txt~
$ sweep stats --ignored -x locked ~/lab/mess
-            1   6.0M
d            1   300K
log          3   6.0M
txt~         1      9
total        6    12M
```

`ignored` works one directory at a time:

- For each of the directories in `roots`, the paths `sweep` was given, it takes the files found under it, with that directory taken off the front by `strip_prefix`: `/home/learner/lab/mess/logs/build.log` becomes `logs/build.log`. `filter_map` with `.ok()` skips a file that isn't under this directory, since it was found under another.
- With no files there's nothing to ask. Otherwise `check_ignore` asks git, in that directory, and each answer goes back onto the directory with `root.join(path)`, into a `HashSet`. `walk::find` then checks every file against the set, with `contains`.

`check_ignore` runs git with `spawn`, since it has to write to git while git runs:

- `Stdio::piped()` for each of the three streams makes a pipe, and gives the parent the other end. After `spawn`, `child.stdin` is an `Option<ChildStdin>`, which implements `Write`, and `child.stdout` and `child.stderr` are an `Option<ChildStdout>` and an `Option<ChildStderr>`, which implement `Read`. `spawn` returns as soon as git has started, with a `Child`.
- `spawn` fails when git can't be started. `map_err` keeps the error's kind, and adds what `sweep` was trying to do.
- `child.stdin.take()` moves the `ChildStdin` out of the `Option`, leaving `None`. Each path goes in as its bytes, from `OsStrExt`'s `as_bytes`, then a NUL.
- `drop(stdin)` closes the pipe. git reads until its input ends, so without it, git would wait for more paths, and `sweep` would wait for git, for ever.
- `wait_with_output` takes the `Child`, and: "Simultaneously waits for the child to exit and collect all remaining output on the stdout/stderr handles, returning an Output instance."
- `Some(0 | 1)` matches exit status 0 or 1, which are both answers. Anything else, a fatal error, or `None` when a signal ended git, becomes an error with git's message: `stderr`, without its last newline.
- `stdout` is the answers, each ending with a NUL. `split` on the NUL byte gives each answer, and an empty piece after the last NUL, which `filter` drops. `OsStr::from_bytes` makes each one a path, whatever bytes it holds.

In `cli.rs`, `--ignored` conflicts with `--from`: a list of paths has no directory to run git in. In `walk.rs`, `find` collects the files as before, and with `--ignored`, `retain` keeps the ones in the set, before the rules are checked.

`find --ignored` printed the six files that the `.gitignore` matches: the build output under `app/target`, the three logs, and the backup. `-x locked` skips the directory that can't be read, as in lesson 2. `stats` counts the same six by extension: `-` is the binary `app`, which has no extension, and `d` is `app-3f2a.d`.

## A deadlock

The mess has six of these files. A real build directory has thousands. This makes `~/lab/repo`, a repository with 30000 empty files that its `.gitignore` matches, runs `find --ignored` on it, with `timeout 10` to stop it after ten seconds, and asks `ps` what it's doing:

```console runnable
$ (mkdir ~/lab/repo && cd ~/lab/repo && git init -q && printf 'build-output-*\n' > .gitignore && seq -w 1 30000 | sed 's/^/build-output-/' | xargs touch && ls | wc -l)
30000
$ { timeout 10 target/debug/sweep find --ignored ~/lab/repo; echo "exit status: $?" >&2; } | wc -l
exit status: 124
0
$ (timeout 10 target/debug/sweep find --ignored ~/lab/repo > /dev/null & sleep 3; ps -o pid,stat,wchan:14,args -C sweep,git; wait)
    PID STAT WCHAN          COMMAND
  86451 S    pipe_write     target/debug/sweep find --ignored /home/learner/lab/repo
  86452 S    pipe_write     git check-ignore --stdin -z
```

- The parentheses run the commands in a subshell, so its `cd` doesn't move your shell. `seq -w 1 30000` counts with every number the same width, `00001` to `30000`, `sed` puts `build-output-` in front, and `xargs touch` makes the files, many to a `touch`.
- The next two commands run `target/debug/sweep`, the binary that the last `sweep` command built, since `timeout` runs a program, and can't run a shell alias.
- `sweep` printed nothing, and `timeout` killed it after ten seconds: 124 is the exit status `timeout` gives when it had to. `wc -l` counted 0 lines. The `echo` writes to standard error, with `>&2`, so that its line skips the pipe into `wc`.
- The third command runs it again in the background, with `&`, and after three seconds `ps` shows the two processes, chosen by name with `-C`, in the columns that `-o` lists. `STAT` is `S`, asleep, waiting for something. `WCHAN` is the kernel function each one is waiting in, `pipe_write` for both: each is stuck writing to a pipe that's full.

Here's what happened. git writes each answer as soon as it has read the path, and nothing reads the answers: `sweep` reads git's output only in `wait_with_output`, after it has written every path. A pipe holds 64 KiB on Linux. Each answer here is 19 bytes, `build-output-00001` and a NUL, so after about 3400 answers, git's output pipe is full, and git waits for someone to read it. While it waits, it doesn't read its input, so that pipe fills too, and `sweep` waits for git to read it. Neither ever will. With the mess, six short answers fit in the pipe, and nothing waited. The `Stdio` docs warn about exactly this: "Writing more than a pipe buffer’s worth of input to stdin without also reading stdout and stderr at the same time may cause a deadlock. This is an issue when running any program that doesn’t guarantee that it reads its entire stdin before writing more than a pipe buffer’s worth of output."

## Writing while reading

The fix is to do both at once: one thread writes the paths, while the other reads the answers. The `std::process` docs show the same pattern, with a comment that says: "Writing from another thread ensures that stdout is being read". Change `check_ignore`:

```console runnable
$ diff -u /var/tmp/git-before.rs src/git.rs
--- /var/tmp/git-before.rs	2026-10-15 23:27:54.057680009 +0000
+++ src/git.rs	2026-10-15 23:27:54.108680009 +0000
@@ -2,10 +2,11 @@
 
 use std::collections::HashSet;
 use std::ffi::OsStr;
-use std::io::{self, Write};
+use std::io::{self, BufWriter, Write};
 use std::os::unix::ffi::OsStrExt;
 use std::path::{Path, PathBuf};
 use std::process::{Command, Stdio};
+use std::thread;
 
 use crate::walk::Found;
 
@@ -39,14 +40,23 @@
         .stderr(Stdio::piped())
         .spawn()
         .map_err(|e| io::Error::new(e.kind(), format!("can't run git: {e}")))?;
-    let mut stdin = child.stdin.take().expect("stdin is piped");
-    for path in paths {
-        stdin.write_all(path.as_os_str().as_bytes())?;
-        stdin.write_all(b"\0")?;
-    }
-    // dropping stdin closes the pipe, and git sees the end of the list
-    drop(stdin);
-    let output = child.wait_with_output()?;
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
     match output.status.code() {
         // 0: some of the paths are ignored; 1: none of them are
         Some(0 | 1) => {}
@@ -60,6 +70,9 @@
             )));
         }
     }
+    // checked after git's status: when git stops early, writing to it fails with a broken pipe,
+    // and git's own message says why it stopped
+    written?;
     Ok(output
         .stdout
         .split(|&b| b == b'\0')
$ sweep find --ignored -x locked ~/lab/mess
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/app/target/debug/deps/app-3f2a.d
/home/learner/lab/mess/logs/build.log
/home/learner/lab/mess/logs/run.log
/home/learner/lab/mess/logs/test.log
/home/learner/lab/mess/notes/todo.txt~
$ { timeout 10 target/debug/sweep find --ignored ~/lab/repo; echo "exit status: $?" >&2; } | wc -l
exit status: 0
30000
$ mkdir ~/lab/plain && touch ~/lab/plain/a.log && sweep find --ignored ~/lab/plain; echo "exit status: $?"
sweep: /home/learner/lab/plain: git check-ignore failed, exit status: 128: fatal: not a git repository (or any of the parent directories): .git
exit status: 1
$ sweep find --ignored --from - < /dev/null
error: the argument '--ignored' cannot be used with '--from <FILE>'

Usage: sweep find --ignored [PATHS]...

For more information, try '--help'.
$ env PATH=/nowhere target/debug/sweep find --ignored -x locked ~/lab/mess; echo "exit status: $?"
sweep: can't run git: No such file or directory (os error 2)
exit status: 1
```

- `thread::scope`, from [[concurrency]], runs a closure that can spawn threads, and doesn't return until every one of them has ended. That's what lets the thread borrow `paths`, a slice that the caller owns: a thread from `thread::spawn` could outlive it, and the compiler wouldn't allow the borrow.
- The writer is a `move` closure, so `stdin` moves into the thread, and is dropped when the closure returns, which closes the pipe, as the `drop` did. Its result is an `io::Result<()>`, which `join` hands back.
- `stdin` is now a `BufWriter` around the `ChildStdin`. Each path was two `write` calls, two system calls, 60000 for 30000 paths. The buffer makes it one for every 8 KiB, as in lesson 3. The last `flush` writes out what's left, and reports an error, which a `BufWriter`'s drop wouldn't.
- Meanwhile, the main thread calls `wait_with_output`, which reads git's `stdout` and `stderr` until git closes them, then waits for git to exit. Because something is always reading, git never waits to write an answer, so it keeps reading paths, and the writer finishes.
- `writer.join()` waits for the writer to end, and returns `Err` if it panicked, which `expect` turns into a panic here, or else the thread's `io::Result`. The closure returns both results, and `output?` stops on an error reading git's output.
- `written?` comes after the status check, on purpose. When git fails early, as it does outside a repository, it exits without reading its input, and the writer's next `write` fails with a broken pipe. Checked first, that `BrokenPipe` would reach `main`, which ends quietly with status 0 on a broken pipe, since it means the reader stopped reading: the not-a-repository error would vanish. Checked second, git's status and message come first.

Now all 30000 files come out, well inside the ten seconds, and the exit status is 0. The mess gives the same six files as before. `~/lab/plain` isn't in a repository, so git's fatal error is `sweep`'s, with the directory and git's message, and exit status 1. `--from` with `--ignored` is a usage error. Last, `env PATH=/nowhere` runs `sweep` with a `PATH` that has no programs in it, so it can't find git, and `spawn` fails with the `NotFound` error that `map_err` named. That one runs the binary too, since the alias runs `cargo`, which isn't in `/nowhere` either.

## Checking the code

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

clippy and rustfmt have nothing to say, and the three tests still pass. `sweep` now finds its trash through the environment, and asks git about its files through two pipes, written and read at the same time.

## Check yourself

```quiz
id: var-not-unicode
question: "`NAME` held the bytes `caf` and `0xE9`. `env::var(\"NAME\")` returned `Err(NotUnicode(…))`. What did `env::var_os(\"NAME\")` return, and why?"
options:
  - text: "`Some` with the four bytes as an `OsString`: `var_os` never needs the value to be UTF-8"
    correct: true
  - text: "`None`, since the value isn't valid"
    why: "`None` means the variable isn't set. `NAME` was set; only `var`, which returns a `String`, couldn't hold its value."
  - text: "`Some` with `café`, the byte decoded as Latin-1"
    why: "Nothing is decoded: the `OsString` holds `0xE9` as it is, which its `{:?}` writes as `\\xE9`."
explain: "`var` is for text you'll read, where a value that isn't Unicode is an error. `var_os` is for values passed on as they are, like the `XDG_DATA_HOME` path `default_trash` reads."
```

```quiz
id: xdg-relative
question: "With `XDG_DATA_HOME=data`, where did `sweep clean -n` say it would move the files, and why?"
options:
  - text: "To `~/.local/share/sweep/trash/…`: a relative path isn't absolute, so `filter` dropped it and the default was used"
    correct: true
  - text: "To `data/sweep/trash/…`, relative to the directory `sweep` ran in"
    why: "That's what joining the value without the `filter` would do: a trash that moves whenever you run `sweep` from somewhere else."
  - text: "Nowhere: `sweep` stops with an error about the variable"
    why: "The specification says to ignore a relative path, not to fail, and `default_trash` has no error to return."
explain: "An empty value is dropped the same way, since an empty path isn't absolute either."
```

```quiz
id: signal-code
question: "`sh -c 'kill -TERM $$'` ended with `signal: 15 (SIGTERM)`. What did `status.code()` return?"
options:
  - text: "`None`: a process killed by a signal never exited, so it has no exit status"
    correct: true
  - text: "`Some(15)`, the signal's number"
    why: "The signal's number comes from `signal()`, in `ExitStatusExt`. `code()` is only for a process that exited."
  - text: "`Some(143)`, as a shell's `$?` would show it"
    why: "143 is 128 plus 15, a number a shell makes up for `$?`. `ExitStatus` keeps the two cases apart."
explain: "`success()` is `false` for it, so checking `success()` is right either way, while `code().unwrap()` would panic."
```

```quiz
id: not-found
question: "`run no-such-program` printed `can't run no-such-program: No such file or directory (os error 2); kind: NotFound`. What did `status()` return?"
options:
  - text: "`Err`: the program never ran, so there's no `ExitStatus` at all"
    correct: true
  - text: "`Ok` with exit status 127"
    why: "127 is what a shell sets `$?` to when it can't find a command. `Command` returns an `io::Error` instead."
  - text: "`Ok` with exit status 2, like `ls` with a missing path"
    why: "`ls` ran, and exited with 2. Here nothing ran that could exit."
explain: "A program that runs another has three cases: it couldn't run (`Err`), it ran and exited with a code, or a signal ended it."
```

```quiz
id: no-shell
question: "`run` with `echo 'one argument; no shell' '$HOME' '*'` printed `one argument; no shell $HOME *`. Why weren't the last two replaced by a path and a list of files?"
options:
  - text: "`Command` passes each argument to the program as it is, with no shell in between to expand anything"
    correct: true
  - text: "`echo` turns off expansion for its arguments"
    why: "`echo` never expands anything: a shell does, before `echo` runs. With no shell, nothing did."
  - text: "`args` escapes `$` and `*` before passing them on"
    why: "There's nothing to escape them for. On Unix, arguments go to the new program as an array of strings."
explain: "Your shell did remove the single quotes, when it read the command line. After that, the three arguments went through `run` to `echo` unchanged."
```

```quiz
id: output-streams
question: "`cargo run -q --example output -- /var/tmp` ran `git status --short` with `output()`. git's fatal message didn't appear on the terminal by itself. Where did it go?"
options:
  - text: "Into `Output`'s `stderr`: `output` captures both `stdout` and `stderr`, and the example printed it"
    correct: true
  - text: "Nowhere: `output` throws `stderr` away"
    why: "It keeps it, in its own field, as bytes. The example printed it with `{:?}`, after `stderr: `."
  - text: "To the terminal, since `stderr` is always inherited"
    why: "That's `status` and `spawn`. With `output`, both output streams are piped by default."
explain: "And `output` returned `Ok`: git ran, and exited with 128. The status says whether it worked."
```

```quiz
id: deadlock
question: "The first `--ignored` worked on the mess, and hung on 30000 files with both processes in `pipe_write`. What was each one waiting for?"
options:
  - text: "git waited for someone to read its answers, and `sweep`, which wasn't reading yet, waited for git to read more paths"
    correct: true
  - text: "git was still reading the `.gitignore` for each file"
    why: "git was writing, as `pipe_write` says, not reading files. It had answered a pipe's worth of paths."
  - text: "`sweep` was waiting for git to exit, and git for its input to end"
    why: "That's the hang without `drop(stdin)`. Here `sweep` never got that far: it was still writing paths."
explain: "Six short answers fit in the 64 KiB pipe, so the mess never filled it. 30000 answers of 19 bytes did."
```

```quiz
id: written-after-status
question: "In the threaded `check_ignore`, why is `written?` checked after git's status, not before?"
options:
  - text: "When git fails early, the writer gets a broken pipe, which `main` ends quietly with status 0; git's status and message have to come first"
    correct: true
  - text: "`written` isn't ready until the status has been read"
    why: "Both are ready when the scope ends: `join` has already returned the writer's result."
  - text: "It's just a matter of style"
    why: "In `~/lab/plain`, not a repository, the order decides between git's fatal error with exit status 1 and nothing at all with status 0."
explain: "`main` treats `BrokenPipe` as the reader of `sweep`'s output going away, as `head` does. Here the pipe that broke was the one into git."
```

## Practice

```task
id: exec
title: Run a command on the files
goal: |
  Running a command on the files `sweep` finds takes two programs now: `sweep find -z`, and `xargs -0` to run the command. Give `sweep` a subcommand that runs it itself, `exec`, in `~/lab/sweep`'s `src/cli.rs` and `src/main.rs`:

  - `sweep exec [FILTERS] [PATHS] -- COMMAND [ARG]...` takes the same filters and paths as `find`, and runs COMMAND once, with its ARGs, then the path of every file that matches: `sweep exec -e log ~/lab/mess -- ls -l` runs `ls -l` with the paths of the logs. The command is required, and comes after `--`.
  - The command uses `sweep`'s standard input, output and error, and gets each path byte for byte, whatever bytes it holds.
  - With no files, the command isn't run, and the exit status is 0.
  - When the command fails, `sweep` prints an error with the program's name and how it ended, as `ExitStatus` writes it, like `sweep: sh: exit status: 3`, and exits with 1. A signal counts as failing.
  - When the command can't be run, the error names the program, and the exit status is 1.

  `cargo test` still passes.
hints:
  - "A field with `#[arg(last = true, required = true)]` takes the values after `--`, and a `Vec<OsString>` keeps them as the bytes they are. `Command::filter` in `cli.rs` has to list the new variant too, or its `match` won't compile."
  - "`main.rs` imports `cli::Command`, so the process one is `process::Command` there. `.args` takes any iterator of things that are `AsRef<OsStr>`, and `&PathBuf` is one: `found.iter().map(|f| &f.path)`."
  - "`status()` returns `Err` when the program can't be run, and `Ok` with its `ExitStatus` when it ran. `OsStr`'s `display()` writes the program's name in a message, and `{status}` writes how it ended."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 9
checks:
  - name: "`exec` runs the command once, with every path after its arguments"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      $b exec -e log $F -- sh -c 'echo "$# files"; printf "%s\n" "$@" | sort' sh 2>&1
    expect: "3 files\n/var/tmp/sweep-e/a.log\n/var/tmp/sweep-e/b.log\n/var/tmp/sweep-e/sub/c.log"
    timeout: 180
  - name: "The command's own arguments come before the paths"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      $b exec -e txt $F -- echo first second 2>&1
    expect: "first second /var/tmp/sweep-e/d.txt"
    timeout: 180
  - name: "A command that fails, or that a signal ends, is an error that says how, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      err=$($b exec -e log $F -- sh -c 'exit 3' sh 2>&1 > /dev/null); st=$?
      case $err in *"exit status: 3"*) echo "says exit status 3, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
      err=$($b exec -e log $F -- sh -c 'kill -TERM $$' sh 2>&1 > /dev/null); st=$?
      case $err in *SIGTERM*) echo "says SIGTERM, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "says exit status 3, exit status 1\nsays SIGTERM, exit status 1"
    timeout: 180
  - name: "A command that can't be run is an error that names it, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      err=$($b exec -e log $F -- no-such-command 2>&1 > /dev/null); st=$?
      case $err in *no-such-command*) echo "names no-such-command, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names no-such-command, exit status 1"
    timeout: 180
  - name: "With no files, the command isn't run"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      rm -f /var/tmp/sweep-e-ran
      $b exec -e zzz $F -- sh -c 'touch /var/tmp/sweep-e-ran' sh 2>&1; echo "exit status: $?"
      if [ -e /var/tmp/sweep-e-ran ]; then echo "the command ran"; else echo "the command didn't run"; fi
    expect: "exit status: 0\nthe command didn't run"
    timeout: 180
  - name: "A path that isn't UTF-8 reaches the command as it is"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      U=/var/tmp/sweep-u; rm -rf $U; mkdir -p $U; truncate -s 7 "$U/caf$(printf '\351').log"
      $b exec $U -- stat -c %s 2>&1
    expect: "7"
    timeout: 180
  - name: "Without a command, it's a usage error"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-e; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      $b exec -e log $F > /dev/null 2>&1; echo "exit status: $?"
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
  mod json;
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
  use std::process;
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::Parser;

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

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
          Command::Find { filter, sort, json } => {
              let mut found = walk::find(filter, cli.zero_terminated)?;
              match sort {
                  Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                  Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                  Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
              }
              if *json {
                  return print_json(&found, out);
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
          Command::Exec { filter, command } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              exec(command, &found)?;
          }
      }
      Ok(())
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

```task
id: pager
title: Output through a pager
goal: |
  `git log` shows its output a screen at a time, in `less`, when there's more than a screen of it. Give `sweep` a global flag that does the same, `--pager`, in `~/lab/sweep`'s `src/cli.rs` and `src/main.rs`:

  - With `--pager`, before or after the subcommand, everything `sweep` writes to standard output goes to the standard input of a pager instead: the program `PAGER` names, split at its spaces, so `PAGER='less -R'` runs `less` with `-R`.
  - When `PAGER` isn't set, or is empty, the pager is `less`.
  - `sweep` waits for the pager to quit before it exits, so the shell's prompt doesn't come back while the pager is still showing the output.
  - A pager that quits before reading everything, like `head -n 1`, ends `sweep` quietly, with exit status 0, as a closed pipe already does.
  - A pager that can't be run is an error that names it, and exit status 1.
  - Without `--pager`, the output is as it is now, whatever `PAGER` says.

  `cargo test` still passes.
hints:
  - "`#[arg(long, global = true)]` on `Cli`, as `-z` has, makes the flag work before or after the subcommand. `env::var(\"PAGER\")` with `unwrap_or_default()` gives an empty string when it isn't set, and `split_whitespace` gives the program, or nothing, and then its arguments."
  - "`run` writes to any `impl Write`. With `stdin(Stdio::piped())`, `spawn` gives the pager's standard input as `child.stdin`, a `ChildStdin`, and a `BufWriter` around it is a writer for `run`. `main.rs` imports `cli::Command`, so the process one is `process::Command` there."
  - "The pager reads until its input ends, so the writer has to be dropped, which closes the pipe, before `child.wait()`. Keep `run`'s result until after the wait, and return it: a broken pipe is still `BrokenPipe` when it reaches `main`."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 9
checks:
  - name: "`--pager` sends the output through `$PAGER`, split at its spaces"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-p; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      PAGER='sed s/^/paged:/' $b --pager find -e log $F 2>&1
      PAGER='sed s/^/paged:/' $b stats --pager -e log $F 2>&1 | LC_ALL=C awk '{$1 = $1; print}'
    expect: "paged:/var/tmp/sweep-p/a.log\npaged:/var/tmp/sweep-p/b.log\npaged:/var/tmp/sweep-p/sub/c.log\npaged:log 3 3.0K\npaged:total 3 3.0K"
    timeout: 180
  - name: "Without `--pager`, `PAGER` is ignored"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-p; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      PAGER='sed s/^/paged:/' $b find -e log $F 2>&1
    expect: "/var/tmp/sweep-p/a.log\n/var/tmp/sweep-p/b.log\n/var/tmp/sweep-p/sub/c.log"
    timeout: 180
  - name: "With `PAGER` unset or empty, the pager is `less`"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-p; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      P=/var/tmp/sweep-pg; rm -rf $P; mkdir -p $P/bin
      printf '#!/bin/sh\nsed "s/^/less: /"\n' > $P/bin/less; chmod +x $P/bin/less
      env -u PAGER PATH=$P/bin:$PATH $b --pager find -e txt $F 2>&1
      PAGER= PATH=$P/bin:$PATH $b --pager find -e txt $F 2>&1
    expect: "less: /var/tmp/sweep-p/d.txt\nless: /var/tmp/sweep-p/d.txt"
    timeout: 180
  - name: "`sweep` waits for the pager to quit"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-p; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      P=/var/tmp/sweep-pg; rm -rf $P; mkdir -p $P
      printf '#!/bin/sh\ncat > /dev/null\nsleep 1\ntouch /var/tmp/sweep-pg/done\n' > $P/slow; chmod +x $P/slow
      PAGER=$P/slow timeout 20 $b --pager find -e log $F > /dev/null 2>&1; st=$?
      if [ -e $P/done ]; then echo "the pager had quit, exit status $st"; else echo "the pager was still running, exit status $st"; fi
    expect: "the pager had quit, exit status 0"
    timeout: 180
  - name: "A pager that quits early ends `sweep` quietly, with status 0"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-pbig; rm -rf $G; mkdir -p $G; (cd $G && seq -w 1 5000 | sed 's/^/file-/' | xargs touch)
      PAGER='head -n 1' timeout 20 $b --pager find $G 2> /var/tmp/sweep-pg-err; echo "exit status: $?, $(wc -c < /var/tmp/sweep-pg-err) bytes of errors"
    expect: "/var/tmp/sweep-pbig/file-0001\nexit status: 0, 0 bytes of errors"
    timeout: 180
  - name: "A pager that can't be run is an error that names it, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-p; rm -rf $F; mkdir -p $F/sub
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 3 $F/sub/c.log; truncate -s 5 $F/d.txt
      err=$(PAGER=no-such-pager $b --pager find -e log $F 2>&1 > /dev/null); st=$?
      case $err in *no-such-pager*) echo "names no-such-pager, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names no-such-pager, exit status 1"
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

      /// Send the output through a pager: $PAGER, or less when that isn't set
      #[arg(long, global = true)]
      pub pager: bool,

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
  mod git;
  mod json;
  mod rules;
  mod show;
  mod stats;
  mod walk;

  use std::cmp::Reverse;
  use std::env;
  use std::fs::File;
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::path::{Path, PathBuf};
  use std::process::{self, Stdio};
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::Parser;

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

  fn main() {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      let result = if cli.pager {
          paged(&cli)
      } else {
          let mut out = BufWriter::new(io::stdout().lock());
          run(&cli, &mut out).and_then(|()| out.flush())
      };
      match result {
          Ok(()) => {}
          // whatever reads the output stopped reading, as `head` does once it has its lines
          Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
          Err(e) => {
              eprintln!("sweep: {e}");
              process::exit(1);
          }
      }
  }

  /// Runs the command with its output going to a pager, `$PAGER` split at its spaces, or `less` when
  /// that isn't set, and waits for the pager to quit.
  fn paged(cli: &Cli) -> io::Result<()> {
      let pager = env::var("PAGER").unwrap_or_default();
      let mut words = pager.split_whitespace();
      let program = words.next().unwrap_or("less");
      let mut child = process::Command::new(program)
          .args(words)
          .stdin(Stdio::piped())
          .spawn()
          .map_err(|e| io::Error::new(e.kind(), format!("can't run the pager, {program}: {e}")))?;
      let mut out = BufWriter::new(child.stdin.take().expect("stdin is piped"));
      let written = run(cli, &mut out).and_then(|()| out.flush());
      // closing the pipe ends the pager's input; the terminal is the pager's until it quits
      drop(out);
      child.wait()?;
      written
  }

  /// Runs the command, and writes what it prints to `out`.
  fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
      match &cli.command {
          Command::Find { filter, sort, json } => {
              let mut found = walk::find(filter, cli.zero_terminated)?;
              match sort {
                  Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                  Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                  Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
              }
              if *json {
                  return print_json(&found, out);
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
