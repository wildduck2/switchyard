---
id: testing-programs
title: "Testing programs"
summary: "Unit tests call functions. A program also reads its arguments, its environment and its files, prints, and exits with a status, and an integration test can run it to check all that: Cargo builds the binary and gives the test its path in `CARGO_BIN_EXE_<name>`. This lesson tests a small `todo` program. A first test passes, leaves `todo.txt` in the package, and fails the next time; with a temporary directory from tempfile, each test gets a folder of its own, deleted when it ends. It moves a `TempDir` too early, lets an environment variable from the shell reach the program, and removes it. Then it writes the same tests with assert_cmd and predicates, and reads a failure that shows the command, its status and its output."
minutes: 45
objectives:
  - "Run a package's binary from an integration test, with `CARGO_BIN_EXE_<name>` and `std::process::Command`"
  - "Give each test a temporary directory of its own with tempfile, and keep the `TempDir` alive while it's used"
  - "Keep tests hermetic: no files left in the package, and no environment variables from outside"
  - "Check a program's status, stdout and stderr with assert_cmd and predicates, and read its failures"
sources:
  - title: Command Line Applications in Rust, Testing
    url: https://rust-cli.github.io/book/tutorial/testing.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
  - title: The Rust Programming Language, Controlling How Tests Are Run
    url: https://doc.rust-lang.org/book/ch11-02-running-tests.html
  - title: tempfile 3.27.0 on docs.rs
    url: https://docs.rs/tempfile/3.27.0/tempfile/
  - title: assert_cmd 2.2.2 on docs.rs
    url: https://docs.rs/assert_cmd/2.2.2/assert_cmd/
  - title: predicates 3.1.4 on docs.rs
    url: https://docs.rs/predicates/3.1.4/predicates/
resources:
  - title: assert_cmd 2.2.2, Assert
    url: https://docs.rs/assert_cmd/2.2.2/assert_cmd/assert/struct.Assert.html
    kind: reference
    note: "Every check on a finished command: `success`, `failure`, `interrupted`, `code`, `stdout`, `stderr`, and their `try_` forms that return a `Result`."
---

## The part of a program unit tests miss

Command Line Applications in Rust, on a program whose logic has unit tests: "There is a lot of code we aren't testing: Everything that we wrote to deal with the outside world! Imagine you wrote the main function but accidentally left in a hard-coded string instead of using the argument of the user-supplied path. We should write tests for that, too! This level of testing is often called integration testing or system testing." The program of this lesson keeps a list of tasks:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;

/// Where the tasks are kept: `$TODO_FILE`, or `todo.txt` in the current directory.
fn todo_file() -> PathBuf {
    env::var_os("TODO_FILE").map_or_else(|| PathBuf::from("todo.txt"), PathBuf::from)
}

/// Runs the command in `args`, and returns what to print, or an error message.
fn run(args: &[String]) -> Result<String, String> {
    let path = todo_file();
    let text = fs::read_to_string(&path).unwrap_or_default();
    let mut tasks: Vec<&str> = text.lines().collect();
    let save = |tasks: &[&str]| {
        let text: String = tasks.iter().map(|t| format!("{t}\n")).collect();
        fs::write(&path, text).map_err(|e| format!("can't write {}: {e}", path.display()))
    };
    match args {
        [cmd, task] if cmd == "add" => {
            tasks.push(task);
            save(&tasks)?;
            Ok(format!("added task {}\n", tasks.len()))
        }
        [cmd] if cmd == "list" => Ok(tasks
            .iter()
            .enumerate()
            .map(|(i, t)| format!("{}. {t}\n", i + 1))
            .collect()),
        [cmd, n] if cmd == "done" => {
            let i = n
                .parse::<usize>()
                .ok()
                .filter(|i| (1..=tasks.len()).contains(i))
                .ok_or(format!("no task {n}"))?;
            let task = tasks.remove(i - 1);
            save(&tasks)?;
            Ok(format!("done: {task}\n"))
        }
        _ => Err("usage: todo add TASK | todo list | todo done N".to_string()),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    match run(&args) {
        Ok(out) => {
            print!("{out}");
            ExitCode::SUCCESS
        }
        Err(message) => {
            eprintln!("todo: {message}");
            ExitCode::FAILURE
        }
    }
}
$ cargo run -q -- add 'buy milk'
added task 1
$ cargo run -q -- add 'call the bank'
added task 2
$ cargo run -q -- list
1. buy milk
2. call the bank
$ cat todo.txt
buy milk
call the bank
$ cargo run -q -- done 1
done: buy milk
$ cargo run -q -- done 5; echo "exit status $?"
todo: no task 5
exit status 1
```

- `run` takes the arguments and returns what to print, or an error message. `main` prints it, on stdout, or the error on stderr, and returns the exit status: `ExitCode::FAILURE` is 1, `exit status 1` for `done 5`.
- The tasks are kept in `todo.txt`, in the current directory, one per line: `cat todo.txt`.
- Or in the file named by the environment variable `TODO_FILE`, when it's set. `env::var_os` returns `None` when it isn't.

## Running the binary from a test

An integration test, in `tests/`, can run the program. The Cargo Book: "Binary targets are automatically built if there is an integration test or benchmark being selected to test. This allows an integration test to execute the binary to exercise and test its behavior. The CARGO_BIN_EXE_<name> environment variable is set when the integration test is built and run so that it can use the env macro or the var function to locate the executable."

```console runnable
$ cat tests/cli.rs
use std::process::Command;

#[test]
fn adds_a_task() {
    let output = Command::new(env!("CARGO_BIN_EXE_todo"))
        .args(["add", "buy milk"])
        .output()
        .unwrap();
    assert!(output.status.success());
    assert_eq!(String::from_utf8_lossy(&output.stdout), "added task 1\n");
}
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ ls
Cargo.lock
Cargo.toml
src
target
tests
todo.txt
$ cat todo.txt
buy milk
```

- `env!("CARGO_BIN_EXE_todo")` is the path of the `todo` binary, read when the test is compiled. `todo` is the binary's name, the package's.
- `Command::new` makes the command, `.args` adds the arguments, and `.output()` runs it, waits for it to end, and collects its status and what it printed. It returns an `io::Result`: `Err` when the program couldn't be started.
- `output.status.success()` is true for status 0. `output.stdout` is bytes, `Vec<u8>`: `String::from_utf8_lossy` makes them text to compare.
- `running 0 tests` is `src/main.rs`, which has no tests, and `running 1 test` is `tests/cli.rs`.

The test passed, and `ls` shows `todo.txt` in the package folder. The test ran `todo` in its own current directory, and the Cargo Book says what that is: "The working directory when running each unit and integration test is set to the root directory of the package the test belongs to."

## A test that fails the second time

The same test, run again:

```console runnable
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
adds_a_task --- FAILED

failures:

---- adds_a_task stdout ----

thread 'adds_a_task' (214298) panicked at tests/cli.rs:10:5:
assertion `left == right` failed
  left: "added task 2\n"
 right: "added task 1\n"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    adds_a_task

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test cli`
```

`left: "added task 2\n"`: the first run's `todo.txt` was still there, with `buy milk` in it, so this run added a second task. A test that depends on what an earlier run left passes once. The Rust Book on tests, which run at the same time by default: "you must make sure your tests don't depend on each other or on any shared state, including a shared environment, such as the current working directory or environment variables." Two tests that run `todo` in the package folder share `todo.txt`, and change it under each other. A test that depends on nothing outside itself is called hermetic.

## A directory for each test

The tempfile crate: "This is a library for creating temporary files and directories that are automatically deleted when no longer referenced (i.e., on drop)." And: "Use tempdir() when you need a temporary directory that will be recursively deleted on drop." The test runs `todo` in a directory of its own, and checks the file it wrote:

```console runnable
$ cargo add --dev tempfile --offline
      Adding tempfile v3.27.0 to dev-dependencies
             Features:
             + getrandom
             - nightly
     Locking 13 packages to highest Rust 1.99.0 compatible versions
      Adding bitflags v2.13.2
      Adding cfg-if v1.0.5
      Adding errno v0.3.14
      Adding fastrand v2.5.0
      Adding getrandom v0.4.3
      Adding libc v0.2.190
      Adding linux-raw-sys v0.12.1
      Adding once_cell v1.21.4
      Adding r-efi v6.0.0
      Adding rustix v1.1.5
      Adding tempfile v3.27.0
      Adding windows-link v0.2.1
      Adding windows-sys v0.61.2
$ cat tests/cli.rs
use std::fs;
use std::process::Command;
use tempfile::tempdir;

#[test]
fn adds_a_task() {
    let dir = tempdir().unwrap();
    eprintln!("in {}", dir.path().display());
    let output = Command::new(env!("CARGO_BIN_EXE_todo"))
        .current_dir(dir.path())
        .args(["add", "buy milk"])
        .output()
        .unwrap();
    assert!(output.status.success());
    assert_eq!(String::from_utf8_lossy(&output.stdout), "added task 1\n");
    let saved = fs::read_to_string(dir.path().join("todo.txt")).unwrap();
    assert_eq!(saved, "buy milk\n");
}
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q -- --nocapture

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
in /tmp/.tmpEH9gP5
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ ls /tmp/.tmpEH9gP5
ls: cannot access '/tmp/.tmpEH9gP5': No such file or directory
$ ls
Cargo.lock
Cargo.toml
src
target
tests
```

- `cargo add --dev tempfile` added it, and the crates it uses, to the dev-dependencies. `+ getrandom` is the feature that's on by default.
- `tempdir()` makes a directory with a random name, `/tmp/.tmpEH9gP5`, in the system's temporary directory, and returns a `TempDir`. `dir.path()` is its path.
- `.current_dir(dir.path())` runs `todo` in it, so `todo.txt` is written there, and `dir.path().join("todo.txt")` reads it back.
- `eprintln!` prints the path, and `--nocapture` shows it. After the run, `ls` can't find the directory: `dir` was dropped at the end of the test, and the `TempDir` doc says what that does: "Once the TempDir value is dropped, the directory at the path will be deleted, along with any files and directories it contains."
- Both runs passed, and the package folder has no `todo.txt`.

## A `TempDir` dropped too early

`current_dir` takes anything that is `AsRef<Path>`, and a `TempDir` is. Given `dir` itself, not `dir.path()`:

```console runnable
$ sed -n '5,15p' tests/cli.rs
fn adds_a_task() {
    let dir = tempdir().unwrap();
    let output = Command::new(env!("CARGO_BIN_EXE_todo"))
        .current_dir(dir)
        .args(["add", "buy milk"])
        .output()
        .unwrap();
    assert!(output.status.success());
    assert_eq!(String::from_utf8_lossy(&output.stdout), "added task 1\n");
}
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
adds_a_task --- FAILED

failures:

---- adds_a_task stdout ----

thread 'adds_a_task' (214585) panicked at tests/cli.rs:11:10:
called `Result::unwrap()` on an `Err` value: Os { code: 2, kind: NotFound, message: "No such file or directory" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    adds_a_task

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test cli`
```

`No such file or directory` at line 11, the `.unwrap()` of `.output()`: `todo` couldn't be started, in a directory that no longer existed. tempfile's documentation calls it the early drop pitfall: "Moving the TempDir into the current_dir call would result in the TempDir being converted into an internal representation, with the original value being dropped and the directory thus being deleted, before the command can be executed." A `TempDir` is kept in a variable for as long as its directory is used, and lent: `dir.path()`, or `&dir`.

## The environment leaks in

A command started by a test gets the test's environment, and the test's is the one `cargo test` ran in. With `TODO_FILE` set in the shell, for the user's own list:

```console runnable
$ TODO_FILE=/home/learner/lab/my-todo.txt cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
adds_a_task --- FAILED

failures:

---- adds_a_task stdout ----

thread 'adds_a_task' (214648) panicked at tests/cli.rs:15:65:
called `Result::unwrap()` on an `Err` value: Os { code: 2, kind: NotFound, message: "No such file or directory" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    adds_a_task

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test cli`
$ cat /home/learner/lab/my-todo.txt
buy milk
```

- `todo` wrote `buy milk` to `/home/learner/lab/my-todo.txt`, as `cat` shows: the test changed a file outside its directory.
- The test failed at line 15, where it reads `todo.txt` in its directory: `todo` wrote none.

`.env_remove("TODO_FILE")` runs the command without it, whatever the test's environment has. assert_cmd's documentation of the same method: "Removes an environment variable mapping."

```console runnable
$ sed -n '8,13p' tests/cli.rs
    let output = Command::new(env!("CARGO_BIN_EXE_todo"))
        .current_dir(dir.path())
        .env_remove("TODO_FILE")
        .args(["add", "buy milk"])
        .output()
        .unwrap();
$ TODO_FILE=/home/learner/lab/my-todo.txt cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ ls /home/learner/lab/my-todo.txt
ls: cannot access '/home/learner/lab/my-todo.txt': No such file or directory
```

The test passed with `TODO_FILE` set, and `my-todo.txt` wasn't made. `.env_clear()` goes further: "Clears the entire environment map for the child process", `PATH` and `HOME` included, which some programs need.

## assert_cmd and predicates

Command Line Applications in Rust: "To make these kinds of tests easier, we're going to use the assert_cmd crate. It has a bunch of neat helpers that allow us to run our main binary and see how it behaves. We'll also add the predicates crate, which helps us write assertions that assert_cmd can test against and that have great error messages." The tests, rewritten:

```console runnable
$ cargo add --dev assert_cmd predicates --offline
      Adding assert_cmd v2.2.2 to dev-dependencies
             Features:
             - color
             - color-auto
      Adding predicates v3.1.4 to dev-dependencies
             Features:
             + color
             + diff
             + float-cmp
             + normalize-line-endings
             + regex
             - unstable
     Locking 24 packages to highest Rust 1.99.0 compatible versions
      Adding aho-corasick v1.1.5
      Adding anstyle v1.0.14
      Adding assert_cmd v2.2.2
      Adding autocfg v1.5.1
      Adding bstr v1.13.1
      Adding difflib v0.4.0
      Adding float-cmp v0.10.0
      Adding memchr v2.8.3
      Adding normalize-line-endings v0.3.0
      Adding num-traits v0.2.19
      Adding predicates v3.1.4
      Adding predicates-core v1.0.10
      Adding predicates-tree v1.0.13
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding regex v1.13.1
      Adding regex-automata v0.4.18
      Adding regex-syntax v0.8.11
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
      Adding syn v3.0.7
      Adding termtree v0.5.1
      Adding unicode-ident v1.0.26
      Adding wait-timeout v0.2.1
$ cat tests/cli.rs
use assert_cmd::cargo::cargo_bin_cmd;
use predicates::prelude::*;
use std::fs;
use tempfile::TempDir;

/// `todo`, run in `dir`, with no `TODO_FILE` from the environment.
fn todo(dir: &TempDir) -> assert_cmd::Command {
    let mut cmd = cargo_bin_cmd!("todo");
    cmd.current_dir(dir.path()).env_remove("TODO_FILE");
    cmd
}

#[test]
fn adds_and_lists() {
    let dir = TempDir::new().unwrap();
    todo(&dir)
        .args(["add", "buy milk"])
        .assert()
        .success()
        .stdout("added task 1\n");
    todo(&dir).args(["add", "call the bank"]).assert().success();
    todo(&dir)
        .arg("list")
        .assert()
        .success()
        .stdout("1. buy milk\n2. call the bank\n");
}

#[test]
fn done_without_such_a_task_fails() {
    let dir = TempDir::new().unwrap();
    todo(&dir)
        .args(["done", "3"])
        .assert()
        .failure()
        .code(1)
        .stdout("")
        .stderr(predicate::str::contains("no task 3"));
}

#[test]
fn uses_todo_file() {
    let dir = TempDir::new().unwrap();
    let file = dir.path().join("work.txt");
    todo(&dir)
        .env("TODO_FILE", &file)
        .args(["add", "write the report"])
        .assert()
        .success();
    assert_eq!(fs::read_to_string(&file).unwrap(), "write the report\n");
    assert!(!dir.path().join("todo.txt").exists());
}
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `cargo_bin_cmd!("todo")` makes an `assert_cmd::Command` for the binary, from `CARGO_BIN_EXE_todo`. It's set up as a `std::process::Command` is, with `current_dir`, `env_remove` and `args`, and has more: `write_stdin` gives the program input, and `timeout` stops it if it runs too long.
- `todo(&dir)` makes the command every test starts from: in `dir`, without `TODO_FILE`. Each test adds its arguments.
- `.assert()`: "Run a Command and make assertions on the Output." The checks after it: `.success()`, "Ensure the command succeeded."; `.failure()`, "Ensure the command failed."; `.code(1)`, "Ensure the command returned the expected code."
- `.stdout("added task 1\n")` checks what the command wrote to stdout, all of it: "Ensure the command wrote the expected data to stdout." `.stdout("")` checks that it wrote nothing.
- `predicate::str::contains("no task 3")` is a predicate, a test of a value: "Creates a new Predicate that ensures a str contains pattern". `.stderr` passes if stderr contains `no task 3`, whatever else is there.
- `uses_todo_file` sets `TODO_FILE` for one run, with `.env`, to a file in the temporary directory. It checks that file, and that `todo.txt` wasn't made.

## A failure, explained

The error message goes to stdout, a bug:

```console runnable
$ sed -n '52,54p' src/main.rs
        Err(message) => {
            println!("todo: {message}");
            ExitCode::FAILURE
$ cargo test -q done_without

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
done_without_such_a_task_fails --- FAILED

failures:

---- done_without_such_a_task_fails stdout ----

thread 'done_without_such_a_task_fails' (215189) panicked at tests/cli.rs:37:10:
Unexpected stdout, failed diff original var
├── original: 
├── diff: 
│   --- 	orig
│   +++ 	var
│   @@ -0,0 +1 @@
│   +todo: no task 3
└── var as str: todo: no task 3

command=`cd "/tmp/.tmpbvwCBp" && env -u TODO_FILE "/home/learner/lab/todo/target/debug/todo" "done" "3"`
code=1
stdout="todo: no task 3\n"
stderr=""

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    done_without_such_a_task_fails

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test cli`
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `Unexpected stdout`: the `.stdout("")` check failed, at `tests/cli.rs:37:10`. `failed diff original var` compares `original`, what the test expected, empty, with `var`, what `todo` wrote: `+todo: no task 3` is a line `todo` wrote that wasn't expected.
- `command=` is the command that ran: `cd` to the temporary directory, `env -u TODO_FILE` for the removed variable, the binary, and its arguments.
- `code=1`, `stdout=` and `stderr=` are the rest of what happened: the status was right, and the message was on the wrong stream.
- `2 filtered out`: `done_without` ran one test.

With the bug gone, the 3 tests pass.

## What to test from outside

Command Line Applications in Rust: "In general, it's a good idea to write integration tests for all types of behavior that a user can observe. This means that you don't need to cover all edge cases. It usually suffices to have examples for the different types and rely on unit tests to cover the edge cases." And on what not to test: "It would be a bad idea to test the exact layout of --help since it is generated for you. Instead, you might just want to check that certain elements are present." That's `predicate::str::contains`.

A hermetic test of a program:

- runs it in a temporary directory of its own, and keeps the `TempDir` until it's done
- removes or sets the environment variables the program reads
- leaves nothing in the package, and passes however many times it's run, alone or with the others

## Check yourself

```quiz
id: second-run
question: "A test runs the program, which adds a task to `todo.txt` in its current directory, and checks it prints `added task 1`. It passes once, then fails with `added task 2`. Why?"
options:
  - text: "The first run left `todo.txt` in the package folder, and the second run added to it"
    correct: true
  - text: "Cargo reuses the binary from the first run"
    why: "Reusing the binary changes nothing: the program reads `todo.txt` each time it runs. What changed is the file."
  - text: "Tests run in parallel, so the test ran twice"
    why: "Each test runs once per `cargo test`. The tests that run at the same time are different tests."
explain: "\"The working directory when running each unit and integration test is set to the root directory of the package the test belongs to.\" The file stays there from one run to the next."
```

```quiz
id: early-drop
question: "`.current_dir(dir)`, with `dir` a `TempDir`, compiles, and the program fails to start with `No such file or directory`. Why?"
options:
  - text: "`dir` was moved into `current_dir` and dropped there, which deleted the directory"
    correct: true
  - text: "`current_dir` only takes a `&Path`"
    why: "It takes anything that is `AsRef<Path>`, and a `TempDir` is. That's why it compiles."
  - text: "Temporary directories can't be a program's working directory"
    why: "With `.current_dir(dir.path())`, the same program ran in the same kind of directory, and passed."
explain: "Keep the `TempDir` in a variable for as long as the directory is used, and pass `dir.path()`."
```

```quiz
id: tempdir-deleted
question: "When is a `TempDir`'s directory deleted?"
options:
  - text: "When the `TempDir` is dropped, with everything in it"
    correct: true
  - text: "When the test binary exits"
    why: "It's deleted earlier, when the value is dropped: at the end of the test, for a `TempDir` in a test's variable. `ls` couldn't find it once the run was over."
  - text: "Never: the system cleans up its temporary directory"
    why: "\"Once the TempDir value is dropped, the directory at the path will be deleted, along with any files and directories it contains.\""
explain: "If the destructor doesn't run, after `std::process::exit()` or a signal, the directory stays."
```

```quiz
id: env-leak
question: "Your tests pass. A colleague with `TODO_FILE` set in their shell runs them: they fail, and their task list has a new task. What's missing from the tests?"
options:
  - text: "`.env_remove(\"TODO_FILE\")` on the command"
    correct: true
  - text: "A `TempDir`"
    why: "The test had one. `TODO_FILE` sent `todo` to another file, outside the directory."
  - text: "`--test-threads=1`"
    why: "Running the tests one at a time doesn't change their environment. The variable comes from the shell `cargo test` ran in."
explain: "A command gets the environment of the test that starts it. Remove, or set, every variable the program reads."
```

```quiz
id: stdout-exact
question: "What's the difference between `.stdout(\"no task 3\\n\")` and `.stdout(predicate::str::contains(\"no task 3\"))`?"
options:
  - text: "The first checks all of stdout, the second that it contains the text"
    correct: true
  - text: "None: a string is turned into `contains`"
    why: "A string is compared with all of the output: `.stdout(\"\")` failed when `todo` wrote one line."
  - text: "The second checks stderr"
    why: "`.stdout` and `.stderr` choose the stream. The predicate is the test of what's on it."
explain: "Check all of an output you control, and only parts of one you don't, such as the layout of `--help`."
```

```quiz
id: dont-pin-generated-help
question: "A test checks the program's `--help`. What should it assert?"
options:
  - text: "That certain elements are present, with a predicate such as `contains` — the exact layout is generated for you and will change when the generator does"
    correct: true
  - text: "The whole text, so that any change to the help is caught"
    correct: false
  - text: "Only the exit status, since help text is not behaviour"
    correct: false
  - text: "The line count, which is stable across versions of the argument parser"
    correct: false
explain: "The same guide gives the wider rule: integration tests cover the kinds of behaviour a user can observe, with examples rather than every edge case, and unit tests take the edges."
```

```command
id: one-test-file
question: "Run only the integration tests in `tests/cli.rs`."
accept: [cargo test --test cli]
pattern: '^cargo test( -q)? --test cli$'
placeholder: cargo test …
```

```command
id: show-output
question: "Run the tests, and show what passing tests print."
accept: [cargo test -- --nocapture]
pattern: '^cargo test( -q)? -- --nocapture$'
placeholder: cargo test …
```
## Practice

The packages have tempfile, and `kv` has assert_cmd and predicates, in their `[dev-dependencies]` already.

```task
id: hermetic-tests
title: Tests that leave nothing behind
goal: |
  `~/lab/crates/visits` is a program that counts its runs in `visits.txt`, in the current directory or in the file `$VISITS_FILE` names: it prints `visit 1`, then `visit 2`, and `visits --reset` deletes the file. The tests in `tests/cli.rs` run it in the package folder, all three at once, and each run of `cargo test` leaves `visits.txt` there for the next.

  Make the tests hermetic:

  - each test runs `visits` in a temporary directory of its own, made with tempfile
  - a `VISITS_FILE` set where `cargo test` runs doesn't reach `visits`

  The tests pass every time they're run, leave no `visits.txt` in the package, and still check what they check. Don't change `src/main.rs`.
hints:
  - "`tempfile::tempdir()` makes the directory, and `Command::current_dir` runs the program in it. Pass the directory to the helper, `fn visits(dir: &Path, args: &[&str])`."
  - "Pass `current_dir` a reference, `dir.path()`. Moved into it, the `TempDir` is dropped, and the directory deleted, before the program starts."
  - "`Command::env_remove(\"VISITS_FILE\")` runs the program without the variable, whatever the test's environment has."
folder: /home/learner/lab/crates/visits
setup: |
  @include shared/testing-programs.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/visits || exit 1
      rm -f visits.txt
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: three runs pass, with VISITS_FILE set, and leave nothing
    run: |
      cd /home/learner/lab/crates/visits || exit 1
      mkdir -p /var/cache/sy-grade && env=/var/cache/sy-grade/visits-env.txt
      rm -f visits.txt $env
      for i in 1 2 3; do
        VISITS_FILE=$env cargo test --offline -q >/dev/null 2>&1 || { echo "Run $i of 3 failed, with VISITS_FILE=$env set where cargo test ran"; exit 0; }
      done
      if [ -e visits.txt ]; then echo "The tests left visits.txt in the package folder"
      elif [ -e $env ]; then echo "The tests wrote the file VISITS_FILE names: $env"
      else echo ok; fi
      rm -f visits.txt $env
    expect: ok
    timeout: 120
  - name: the tests use tempfile
    run: |
      cd /home/learner/lab/crates/visits || exit 1
      if cat tests/*.rs 2>/dev/null | grep -q -E 'tempdir\(|TempDir::|Builder::new'; then echo ok; else echo "tests/ makes no temporary directory with tempfile"; fi
    expect: ok
  - name: the tests still catch each bug
    run: |
      cd /home/learner/lab/crates/visits || exit 1
      w=/var/cache/sy-grade/testing-visits
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      rm -f visits.txt
      cp src/main.rs $w/main.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the program as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "$edit" $w/main.rs > src/main.rs
        rm -f visits.txt
        if cmp -s src/main.rs $w/main.rs; then echo "src/main.rs has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      a run counts two visits
      s/let count = count + 1;/let count = count + 2;/
      --reset leaves the file
      s/let _ = fs::remove_file(&path);/let _ = \&path;/
      the file keeps the count from before the visit
      s/format!("{count}\\n")/format!("{}\\n", count - 1)/
      BUGS
      cp $w/main.rs src/main.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/visits
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/visits
  mkdir -p tests
  cat > tests/cli.rs <<'RS'
  use std::path::Path;
  use std::process::Command;
  use tempfile::tempdir;

  /// Runs `visits` in `dir` with `args`, with no `VISITS_FILE` from the environment, and returns
  /// what it printed.
  fn visits(dir: &Path, args: &[&str]) -> String {
      let output = Command::new(env!("CARGO_BIN_EXE_visits"))
          .current_dir(dir)
          .env_remove("VISITS_FILE")
          .args(args)
          .output()
          .unwrap();
      assert!(output.status.success());
      String::from_utf8(output.stdout).unwrap()
  }

  #[test]
  fn first_visit() {
      let dir = tempdir().unwrap();
      assert_eq!(visits(dir.path(), &[]), "visit 1\n");
  }

  #[test]
  fn counts_visits() {
      let dir = tempdir().unwrap();
      visits(dir.path(), &[]);
      assert_eq!(visits(dir.path(), &[]), "visit 2\n");
  }

  #[test]
  fn reset_starts_over() {
      let dir = tempdir().unwrap();
      visits(dir.path(), &[]);
      assert_eq!(visits(dir.path(), &["--reset"]), "reset\n");
      assert_eq!(visits(dir.path(), &[]), "visit 1\n");
  }
  RS
  rm -f visits.txt
  cargo test -q
```

```task
id: cli-tests
title: A program's behaviour, tested
goal: |
  `~/lab/crates/kv` keeps pairs of a key and a value in `kv.txt`, in the current directory or in the file `$KV_FILE` names. `kv set KEY VALUE` sets a key, and `kv get KEY` prints its value. Don't change `src/main.rs`. Write `tests/cli.rs`, with assert_cmd and predicates, and with each test in a temporary directory of its own and no `KV_FILE` from the environment, unless the test sets one:

  - `set_then_get`: after `kv set name Ada`, `kv get name` succeeds, and prints `Ada` and a newline
  - `get_missing_key_fails`: `kv get name`, with nothing set, exits with status 1, prints nothing on stdout, and `kv: no key name` on stderr
  - `set_replaces`: after `kv set name Ada` and `kv set name Grace`, `kv get name` prints `Grace`
  - `uses_kv_file`: with `KV_FILE` set to a file in the temporary directory, `kv set name Ada` writes that file, and no `kv.txt`

  The tests pass, and fail if any of these bugs were in the program:

  - `get` of a missing key exits with status 0
  - its error is printed on stdout
  - `KV_FILE` is ignored
  - setting a key again keeps its old value
hints:
  - "A helper, `fn kv(dir: &TempDir) -> assert_cmd::Command`, can make the command with `cargo_bin_cmd!(\"kv\")`, `current_dir` and `env_remove(\"KV_FILE\")`. Each test adds its arguments."
  - "`.assert()` runs the program. Then `.success()`, `.code(1)`, `.stdout(\"Ada\\n\")` and `.stderr(predicate::str::contains(\"…\"))` check it."
  - "`.env(\"KV_FILE\", &file)` on the command sets the variable for that run only. `fs::read_to_string(&file)` reads what `kv` wrote."
folder: /home/learner/lab/crates/kv
setup: |
  @include shared/testing-programs.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/kv || exit 1
      rm -f kv.txt
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^Unexpected|^code=|^std(out|err)=|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: the four tests are there, with assert_cmd
    run: |
      cd /home/learner/lab/crates/kv || exit 1
      src=$(cat tests/*.rs 2>/dev/null)
      bad=0
      for f in set_then_get get_missing_key_fails set_replaces uses_kv_file; do
        printf '%s\n' "$src" | grep -q "fn $f()" || { echo "There's no fn $f() in tests/"; bad=1; }
      done
      printf '%s\n' "$src" | grep -q -E 'cargo_bin_cmd!|cargo_bin\(' || { echo "tests/ doesn't make a command with assert_cmd: cargo_bin_cmd!(\"kv\")"; bad=1; }
      printf '%s\n' "$src" | grep -q '\.assert()' || { echo "tests/ never calls .assert()"; bad=1; }
      [ $bad = 0 ] && echo ok
    expect: ok
  - name: the tests pass with KV_FILE set, and leave nothing
    run: |
      cd /home/learner/lab/crates/kv || exit 1
      mkdir -p /var/cache/sy-grade && env=/var/cache/sy-grade/kv-env.txt
      rm -f kv.txt $env
      if ! KV_FILE=$env cargo test --offline -q >/dev/null 2>&1; then echo "The tests fail with KV_FILE=$env set where cargo test runs"
      elif [ -e kv.txt ]; then echo "The tests left kv.txt in the package folder"
      elif [ -e $env ]; then echo "The tests wrote the file KV_FILE names: $env"
      else echo ok; fi
      rm -f kv.txt $env
    expect: ok
    timeout: 120
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/kv || exit 1
      w=/var/cache/sy-grade/testing-kv
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      rm -f kv.txt
      cp src/main.rs $w/main.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the program as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "$edit" $w/main.rs > src/main.rs
        rm -f kv.txt
        if cmp -s src/main.rs $w/main.rs; then echo "src/main.rs has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      get of a missing key exits with status 0
      /kv: no key/{n;s/ExitCode::FAILURE/ExitCode::SUCCESS/}
      the error is printed on stdout
      s/eprintln!("kv: no key {key}");/println!("kv: no key {key}");/
      KV_FILE is ignored
      s/env::var_os("KV_FILE")/env::var_os("KV_PATH")/
      setting a key again keeps its old value
      /pairs.retain/d
      BUGS
      cp $w/main.rs src/main.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/kv
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/kv
  mkdir -p tests
  cat > tests/cli.rs <<'RS'
  use assert_cmd::cargo::cargo_bin_cmd;
  use predicates::prelude::*;
  use std::fs;
  use tempfile::TempDir;

  /// `kv`, run in `dir`, with no `KV_FILE` from the environment.
  fn kv(dir: &TempDir) -> assert_cmd::Command {
      let mut cmd = cargo_bin_cmd!("kv");
      cmd.current_dir(dir.path()).env_remove("KV_FILE");
      cmd
  }

  #[test]
  fn set_then_get() {
      let dir = TempDir::new().unwrap();
      kv(&dir).args(["set", "name", "Ada"]).assert().success();
      kv(&dir)
          .args(["get", "name"])
          .assert()
          .success()
          .stdout("Ada\n");
  }

  #[test]
  fn get_missing_key_fails() {
      let dir = TempDir::new().unwrap();
      kv(&dir)
          .args(["get", "name"])
          .assert()
          .code(1)
          .stdout("")
          .stderr(predicate::str::contains("kv: no key name"));
  }

  #[test]
  fn set_replaces() {
      let dir = TempDir::new().unwrap();
      kv(&dir).args(["set", "name", "Ada"]).assert().success();
      kv(&dir).args(["set", "name", "Grace"]).assert().success();
      kv(&dir)
          .args(["get", "name"])
          .assert()
          .success()
          .stdout("Grace\n");
  }

  #[test]
  fn uses_kv_file() {
      let dir = TempDir::new().unwrap();
      let file = dir.path().join("pairs.txt");
      kv(&dir)
          .env("KV_FILE", &file)
          .args(["set", "name", "Ada"])
          .assert()
          .success();
      assert_eq!(fs::read_to_string(&file).unwrap(), "name\tAda\n");
      assert!(!dir.path().join("kv.txt").exists());
  }
  RS
  cargo test -q
```

```task
id: temp-files
title: Files made for a test
goal: |
  `~/lab/crates/logs` has `prune`, which removes old log files from a directory and returns their names. Don't change it. In `mod tests`, write unit tests that make a temporary directory with tempfile, put files in it, call `prune`, and check what it returns and which files are left. The tests pass, and fail if any of these bugs were in `prune`:

  - the newest logs are removed, not the oldest
  - files that aren't logs are counted and removed too
  - one log more than `keep` is kept
  - the names it returns are newest first
  - with fewer logs than `keep`, it removes them all
hints:
  - "A helper that makes a `TempDir` with an empty file of each name, `fs::write(dir.path().join(name), \"\")`, keeps each test short. Return the `TempDir`, so that the directory lives as long as the test."
  - "`fs::read_dir` lists what's left. Sort the names before comparing them: it lists files in no set order."
  - "Each bug needs a test that sees it: one with a file that isn't a log, one that compares the returned names in order, one with more logs kept than there are."
folder: /home/learner/lab/crates/logs
setup: |
  @include shared/testing-programs.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/logs || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: the tests use tempfile
    run: |
      cd /home/learner/lab/crates/logs || exit 1
      if sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs | grep -q -E 'tempdir\(|TempDir::|Builder::new'; then echo ok; else echo "The tests in src/lib.rs make no temporary directory with tempfile"; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/logs || exit 1
      w=/var/cache/sy-grade/testing-logs
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1; }
      t || { echo "The tests fail on prune as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "prune has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      the newest logs are removed
      s/logs.sort();/logs.sort_by(|a, b| b.cmp(a));/
      files that aren't logs are removed too
      s/if name.ends_with(".log") {/if !name.is_empty() {/
      one log more than keep is kept
      s/logs.len().saturating_sub(keep)/logs.len().saturating_sub(keep + 1)/
      the names are returned newest first
      s/Ok(removed)/Ok(removed.into_iter().rev().collect())/
      with fewer logs than keep, they're all removed
      s/saturating_sub(keep)/wrapping_sub(keep)/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/logs
    expect: ok
    timeout: 120
solution: |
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

  #[cfg(test)]
  mod tests {
      use super::*;
      use tempfile::{TempDir, tempdir};

      /// A temporary directory with an empty file of each name.
      fn dir_with(names: &[&str]) -> TempDir {
          let dir = tempdir().unwrap();
          for name in names {
              fs::write(dir.path().join(name), "").unwrap();
          }
          dir
      }

      /// The names of the files in `dir`, sorted.
      fn names(dir: &Path) -> Vec<String> {
          let mut names: Vec<String> = fs::read_dir(dir)
              .unwrap()
              .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
              .collect();
          names.sort();
          names
      }

      #[test]
      fn removes_the_oldest() {
          let dir = dir_with(&[
              "2026-10-03.log",
              "2026-10-01.log",
              "2026-10-04.log",
              "2026-10-02.log",
          ]);
          let removed = prune(dir.path(), 2).unwrap();
          assert_eq!(removed, ["2026-10-01.log", "2026-10-02.log"]);
          assert_eq!(names(dir.path()), ["2026-10-03.log", "2026-10-04.log"]);
      }

      #[test]
      fn leaves_other_files() {
          let dir = dir_with(&["2026-10-01.log", "2026-10-02.log", "notes.txt"]);
          prune(dir.path(), 1).unwrap();
          assert_eq!(names(dir.path()), ["2026-10-02.log", "notes.txt"]);
      }

      #[test]
      fn keeps_all_when_there_are_fewer() {
          let dir = dir_with(&["2026-10-01.log", "2026-10-02.log"]);
          assert!(prune(dir.path(), 5).unwrap().is_empty());
          assert_eq!(names(dir.path()), ["2026-10-01.log", "2026-10-02.log"]);
      }
  }
  RS
  cargo test -q
```
