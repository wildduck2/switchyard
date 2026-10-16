---
id: tests-and-docs
title: "Tests and docs"
summary: "The library has had tests since lesson 2; the command has had none. This lesson gives it three kinds: unit tests for the `Run` that owns its writer, integration tests in `tests/cli.rs` that run the real binary through `CARGO_BIN_EXE_logq` and check its output, its messages and its exit status, and doctests on the library's two main functions. Then `missing_docs` with `-D warnings` finds every public item without a comment, and a README becomes the crate's front page and one more test."
minutes: 55
objectives:
  - "Unit-test a struct that writes, by handing it a `Vec<u8>` instead of standard output"
  - "Run the built binary from an integration test with `env!(\"CARGO_BIN_EXE_<name>\")`, and check its output, its errors and its status"
  - "Feed a command standard input from a test, and set one environment variable without touching the others"
  - "Turn on `missing_docs` and document what it finds, including fields and variants"
  - "Write examples that are tests: doctests on the public functions, and a README that is the crate's front page"
sources:
  - title: "The Cargo Book: Environment variables Cargo sets for crates"
    url: https://doc.rust-lang.org/cargo/reference/environment-variables.html#environment-variables-cargo-sets-for-crates
  - title: "The Rust Programming Language: Test Organization"
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
  - title: "The rustdoc book: Documentation tests"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html
  - title: "std::process::Command"
    url: https://doc.rust-lang.org/std/process/struct.Command.html
  - title: "rustc lint: missing_docs"
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html#missing-docs
---
## What is tested, and what isn't

Three lessons have added code and not one test. `cargo test` says so:

```console runnable
$ cargo test 2>&1 | grep -E '^(     Running|   Doc-tests|test result)'
     Running unittests src/lib.rs (target/debug/deps/logq-e6eeb3529e3ff202)
test result: ok. 17 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running unittests src/main.rs (target/debug/deps/logq-a5967f122ea3f6f1)
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
   Doc-tests logq
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sed -n '/^#\[cfg(test)\]/,$p' src/main.rs
#[cfg(test)]
mod tests {
    use super::{Form, Run};
    use logq::{filter::Filter, format::Format, record::Level};

    /// Three lines: a record, a line that isn't one, and another record
    const LOG: &[u8] =
        br#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
not json
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
"#;

    /// What a run over `LOG` printed, how many records it kept, and whether anything went wrong
    fn over_the_log(filter: Filter, format: Format) -> (String, usize, bool) {
        let mut run = Run::new(Vec::new());
        run.read(LOG, "log", &filter, format)
            .expect("a Vec never fails to take a write");
        (
            String::from_utf8(run.out).expect("the lines are text"),
            run.kept,
            run.failed,
        )
    }

    #[test]
    fn prints_the_records_it_keeps() {
        let (out, kept, failed) = over_the_log(
            Filter {
                level: Some(Level::Warn),
                ..Filter::default()
            },
            Format::Text,
        );
        assert_eq!(
            out,
            "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n"
        );
        assert_eq!(kept, 1);
        assert!(failed, "the line that isn't a record is a failure");
    }

    #[test]
    fn counts_without_printing_anything() {
        let (out, kept, _) = over_the_log(Filter::default(), Format::Count);
        assert_eq!(out, "");
        assert_eq!(kept, 2);
    }

    #[test]
    fn a_form_becomes_the_librarys_format() {
        assert_eq!(Format::from(Form::Text), Format::Text);
        assert_eq!(Format::from(Form::Json), Format::Json);
        assert_eq!(Format::from(Form::Count), Format::Count);
    }
}
$ cargo test -q --bin logq 2>&1 | tail -n 4
running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `unittests src/lib.rs` is the library's own module tests, the 17 from lesson 2. They still pass, and they are everything the project has.
- `unittests src/main.rs` is the binary's target: Cargo looks for a test module in it too, and finds none.
- `Doc-tests logq` is the examples in the library's doc comments, run as tests. There are no examples yet either.
- The hash after each target's path is Cargo's name for that build of it, and differs from one machine to the next.
- The `Run` of lesson 4 is generic over where it writes, which is what makes it testable: `Run::new(Vec::new())` collects the lines in memory instead of sending them to a terminal.
- `LOG` is a byte string, because `&[u8]` is a `BufRead` — the same trait a `File` and standard input reach, so `read` takes it as it is.
- `over_the_log` returns the three things a test wants to know: what was printed, how many records were kept, and whether anything went wrong. Every test then reads like the spec: this filter over that log prints this.
- `prints_the_records_it_keeps` covers three rules at once: the level filter keeps `warn` and above, the text line is the spec's, and the line that isn't a record is a failure, so the status would be 2.
- `counts_without_printing_anything` is the `count` format's whole job: nothing on the way, the number at the end.
- `a_form_becomes_the_librarys_format` is three lines over the `From` that keeps clap out of the library. It would catch a `Form::Json` wired to `Format::Text`, which no other test here would notice.
- `cargo test --bin logq` runs that one target: 3 tests, and the library's 17 stay out of the way.

## Tests that run the command

A unit test can't say whether `logq -l warn app.jsonl` works, because `main` is what glues the arguments, the files and the status together. For that a test has to run the program:

```console runnable
$ cat tests/cli.rs
//! The spec's examples, messages and exit codes, run as the command.

use std::{
    io::Write,
    process::{Command, Output, Stdio},
};

/// The log of the spec's examples
const LOG: &str = r#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
{"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
"#;

/// Runs the binary these tests were built with, with `args` and `input` on its standard input, and
/// `LOGQ_FORMAT` either set to `format` or not set at all
fn logq_env(format: Option<&str>, args: &[&str], input: &str) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_logq"));
    command
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    match format {
        Some(value) => {
            command.env("LOGQ_FORMAT", value);
        }
        None => {
            command.env_remove("LOGQ_FORMAT");
        }
    }
    let mut child = command.spawn().expect("the binary should start");
    let mut stdin = child
        .stdin
        .take()
        .expect("its standard input should be a pipe");
    stdin
        .write_all(input.as_bytes())
        .expect("it should read its input");
    drop(stdin);
    child.wait_with_output().expect("it should finish")
}

/// The same, for the tests that don't care what `LOGQ_FORMAT` is
fn logq(args: &[&str], input: &str) -> Output {
    logq_env(None, args, input)
}

/// What the command printed
fn out(output: &Output) -> &str {
    std::str::from_utf8(&output.stdout).expect("its output should be text")
}

/// What the command reported
fn err(output: &Output) -> &str {
    std::str::from_utf8(&output.stderr).expect("its errors should be text")
}

/// The status the command exited with
fn code(output: &Output) -> Option<i32> {
    output.status.code()
}

#[test]
fn reads_standard_input_when_there_is_no_file() {
    let output = logq(&[], LOG);
    assert_eq!(out(&output).lines().count(), 6);
    assert_eq!(
        out(&output).lines().next(),
        Some("2026-10-16T08:00:01Z INFO  server started port=8080")
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn level_keeps_that_level_and_above() {
    let output = logq(&["-l", "warn"], LOG);
    assert_eq!(
        out(&output),
        "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n\
         2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500\n"
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn where_keeps_the_records_whose_field_has_that_value() {
    let output = logq(&["-w", "path=/api/items", "-f", "json"], LOG);
    assert_eq!(out(&output).lines().count(), 2);
    assert!(
        out(&output)
            .lines()
            .all(|line| line.contains(r#""path":"/api/items""#))
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn a_time_range_is_counted() {
    let range = [
        "--since",
        "2026-10-16T08:01:00Z",
        "--until",
        "2026-10-16T08:02:31Z",
    ];
    let output = logq(&[&range[..], &["-f", "count"]].concat(), LOG);
    assert_eq!(out(&output), "2\n");
    assert_eq!(code(&output), Some(0));
}

#[test]
fn keeping_nothing_is_one_and_says_nothing() {
    let output = logq(&["-l", "error", "--since", "2026-10-16T09:00:00Z"], LOG);
    assert_eq!(out(&output), "");
    assert_eq!(err(&output), "");
    assert_eq!(code(&output), Some(1));
}

#[test]
fn the_environment_is_the_default_and_the_option_wins() {
    let from_the_environment = logq_env(Some("count"), &[], LOG);
    assert_eq!(out(&from_the_environment), "6\n");
    let from_the_option = logq_env(Some("count"), &["-f", "text"], LOG);
    assert_eq!(out(&from_the_option).lines().count(), 6);
}

#[test]
fn a_named_file_is_read() {
    let path = std::env::temp_dir().join("logq-cli-a-named-file.jsonl");
    std::fs::write(&path, LOG).expect("the test's log should be written");
    let output = logq(&[path.to_str().expect("a path of text"), "-f", "count"], "");
    assert_eq!(out(&output), "6\n");
    assert_eq!(code(&output), Some(0));
    std::fs::remove_file(&path).expect("the test's log should be removed");
}

#[test]
fn a_file_that_is_not_there_is_two() {
    let output = logq(&["logq-no-such-file.jsonl"], "");
    assert_eq!(out(&output), "");
    assert!(
        err(&output).starts_with("logq: logq-no-such-file.jsonl: "),
        "{}",
        err(&output)
    );
    assert_eq!(code(&output), Some(2));
}

#[test]
fn a_line_that_is_not_a_record_is_reported_and_skipped() {
    let output = logq(&[], &format!("[1]\n{LOG}"));
    assert_eq!(out(&output).lines().count(), 6);
    assert_eq!(err(&output), "logq: -:1: not a JSON object\n");
    assert_eq!(code(&output), Some(2));
}

#[test]
fn the_version_is_the_specs_and_a_usage_error_is_two() {
    let version = logq(&["--version"], "");
    assert_eq!(out(&version), "logq 0.1.0\n");
    assert_eq!(code(&version), Some(0));
    let usage = logq(&["-l", "fatal"], "");
    assert!(err(&usage).contains("unknown level"), "{}", err(&usage));
    assert_eq!(code(&usage), Some(2));
}
$ cargo test -q --test cli 2>&1 | tail -n 4
running 10 tests
..........
test result: ok. 10 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

$ cargo test -q --test cli -- --format terse 2>&1 | head -n 12

running 10 tests
..........
test result: ok. 10 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- A file in `tests/` is an integration test: its own crate, built into its own binary, which sees only the library's public interface — and, through an environment variable, the built command.
- `env!("CARGO_BIN_EXE_logq")` is that variable, read at compile time: Cargo sets `CARGO_BIN_EXE_<name>` for every binary in the package when it builds a test, so the path is exactly the binary this test was built with. No `cargo install`, no guessing at `target/debug`, no extra crate.
- `Command::new(path)` builds the run; `.args(args)` adds the options; the three `Stdio::piped()` calls say that the test wants to write the input and read both outputs.
- `.env("LOGQ_FORMAT", value)` sets one variable and keeps the rest of the environment; `.env_remove` takes one away, which the other tests use so that a variable left over in a shell can't change what they see.
- `spawn` starts it. `child.stdin.take()` takes the pipe out of the child, `write_all` fills it, and `drop(stdin)` closes it — which is what tells the program its input has ended. Without the drop, both sides would wait for the other.
- `wait_with_output` waits and collects everything: `stdout`, `stderr` and the status, in one `Output`.
- `out`, `err` and `code` are three lines each so the tests below can say what they mean. `output.status.code()` is an `Option`, because a process can end without a status of its own — killed by a signal, say — and `Some(2)` is the spec's.
- `reads_standard_input_when_there_is_no_file` is the spec's default: no FILE means standard input. It checks the count and the first line, not all six, because the text format has its own test in the library.
- `level_keeps_that_level_and_above` compares the whole output against a string with a `\` at the end of the first line, which is how a Rust string literal continues on the next line without a newline in it.
- `a_time_range_is_counted` builds its arguments from two slices with `concat`, which is tidier than one long line.
- `keeping_nothing_is_one_and_says_nothing` is the lesson-4 rule from the outside: no output, nothing on standard error, status 1.
- `the_environment_is_the_default_and_the_option_wins` is the one test that needs `LOGQ_FORMAT`, and it checks both halves of the rule in four lines.
- `a_named_file_is_read` writes a log in the temporary folder, reads it by name and removes it. It's the only test that touches the file system, and it uses a name of its own so that tests running at the same time can't collide.
- `a_file_that_is_not_there_is_two` checks the message's beginning and the status, and not the operating system's own words for a missing file, which differ between systems.
- `a_line_that_is_not_a_record_is_reported_and_skipped` is the whole rule in three assertions: the six good records are printed, the bad line is reported as `-:1:` because standard input's name is `-`, and the status is 2.
- `the_version_is_the_specs_and_a_usage_error_is_two` ends with clap's half of the contract: `logq 0.1.0`, and 2 for an argument it can't parse.
- `--format terse` prints a dot for each test instead of a line, which is how to see at a glance that ten ran.

## Every public item, documented

The library's items have doc comments, because this course writes them as it goes. Nothing has been checking:

```console runnable
$ cat src/lib.rs
//! logq: filters and prints the records in JSON lines log files.
//!
//! The library does the work, and `src/main.rs` only parses arguments and reports errors.

#![warn(missing_docs)]

pub mod filter;
pub mod format;
pub mod record;
$ cargo clippy -q --all-targets -- -D warnings 2>&1 | head -n 14
error: missing documentation for a variant
 --> src/record.rs:8:5
  |
8 |     Trace,
  |     ^^^^^
  |
  = note: `-D missing-docs` implied by `-D warnings`
  = help: to override `-D warnings` add `#[allow(missing_docs)]`

error: missing documentation for a variant
 --> src/record.rs:9:5
  |
9 |     Debug,
  |     ^^^^^
$ cargo clippy -q --all-targets --message-format short -- -D warnings 2>&1 | grep -c 'missing documentation'
10
$ sed -n '/^pub enum Level/,/^}$/p' src/record.rs
pub enum Level {
    /// The least serious: what a program says to itself
    Trace,
    /// What someone looking into a problem wants
    Debug,
    /// What happened, in the ordinary course of things
    Info,
    /// Something that may become a problem
    Warn,
    /// Something that went wrong
    Error,
}
$ sed -n '/^pub struct Record/,/^}$/p' src/record.rs
pub struct Record {
    /// When the record was written, as the log wrote it
    pub ts: String,
    /// How serious it is
    pub level: Level,
    /// Its message
    pub msg: String,
    /// Every other field, as text, in order by name
    pub fields: BTreeMap<String, String>,
    /// The line it was read from, which is what the `json` format prints
    pub line: String,
}
$ cargo clippy -q --all-targets -- -D warnings && echo 'clippy: clean'
clippy: clean
```

- `#![warn(missing_docs)]` is an inner attribute, so it goes at the top of `src/lib.rs` and covers the whole crate. It only warns; `-D warnings` turns it into an error, which is what the project's Clippy line already does.
- The lint found 10 items: `Level`'s five variants and `Record`'s five fields. A doc comment on the type says nothing about what a field means, and a reader of `record.fields` wants to know that the values are text and sorted by name.
- `--message-format short` and `grep -c` count them without 80 lines of output. Each one is `error: missing documentation for a variant` or `… for a struct field`, with the line it's on.
- The comments are one line each, and they say what the thing is for rather than what it's called. `/// Its message` is worth no more than nothing; `/// The line it was read from, which is what the json format prints` tells a reader why the field is there at all.
- With the ten written, Clippy is clean again, and from now on a new public item without a comment stops the build.

## Examples that are tests

A doc comment can hold an example, and rustdoc runs it:

```console runnable
$ sed -n '/The record that .line. holds/,/pub fn parse/p' src/record.rs
    /// The record that `line` holds
    ///
    /// ```
    /// use logq::record::{Level, Record};
    ///
    /// let line = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","ms":1840}"#;
    /// let record = Record::parse(line).unwrap();
    ///
    /// assert_eq!(record.level, Level::Warn);
    /// assert_eq!(record.msg, "slow request");
    /// assert_eq!(record.fields["ms"], "1840");
    /// ```
    pub fn parse(line: &str) -> Result<Record, ParseError> {
$ cargo test -q --doc 2>&1 | tail -n 4
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.28s; merged doctests compilation took 0.28s
```

- The example goes in the doc comment, inside a fenced block. rustdoc compiles each one as its own tiny crate, with `logq` as a dependency, and runs it.
- `use logq::record::{Level, Record};` is in the example because a doctest is a program on its own: it sees the crate from outside, the way a user of the library does. That's what makes a doctest worth more than a comment — it proves the public interface is enough to do the thing.
- `unwrap` is fine here: a doctest that panics is a test that failed, and the point is the three `assert_eq!` lines below it.
- `record.fields["ms"]` is a `BTreeMap`'s `Index`, which panics for a missing field. In an example it reads better than `get("ms").unwrap()`, and the field is right there in the line above.
- The second example, on `Filter::matches`, shows both answers: a filter that keeps the record and one that doesn't. An example with only the happy path teaches half.
- `cargo test --doc` runs the two of them. The last line says the doctests were compiled together, which is how the toolchain keeps a crate with a hundred examples quick.

## A README that is also the front page

````console runnable
$ cat README.md
# logq

`logq` filters and prints the records in a JSON lines log: one JSON object to a line, each with a
timestamp, a level and a message, and any other fields it likes.

## Usage

```console
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
```

With no FILE, or with `-`, it reads standard input. Several FILEs are read in order.

## Options

- `-l, --level LEVEL` keeps the records at LEVEL or above, out of `trace`, `debug`, `info`, `warn` and `error`.
- `-w, --where FIELD=VALUE` keeps the records whose FIELD is VALUE. Given more than once, every one has to hold.
- `--since TS` keeps the records at TS or later, `--until TS` the ones before TS.
- `-f, --format text|json|count` prints a line for each record, the JSON it was read from, or how many were kept. `LOGQ_FORMAT` sets the default.

## Exit codes

- `0`: at least one record was kept.
- `1`: nothing was kept.
- `2`: something went wrong — a usage error, a FILE that couldn't be read, or a line that isn't a record. An error wins over a match.

## The library

The command is a thin layer over the library, which parses a line, filters the record and renders it:

```rust
use logq::{
    filter::Filter,
    format::{Format, render},
    record::Record,
};

let line = r#"{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}"#;
let record = Record::parse(line).unwrap();

assert!(Filter::default().matches(&record));
assert_eq!(render(&record, Format::Text).unwrap(), "2026-10-16T08:03:00Z TRACE tick");
```
$ cat src/lib.rs
//! logq: filters and prints the records in JSON lines log files.
//!
//! The library does the work, and `src/main.rs` only parses arguments and reports errors.
//!
//! The README is the rest of this page, so the tool has one description and not two:
#![doc = include_str!("../README.md")]
#![warn(missing_docs)]

pub mod filter;
pub mod format;
pub mod record;
$ cargo test -q --doc 2>&1 | tail -n 5
running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.31s; merged doctests compilation took 0.30s
$ cargo doc -q --no-deps && ls target/doc/logq
all.html
filter
format
index.html
record
sidebar-items.js
````

- The README is the spec's usage, options and exit codes, written for someone who has the tool and not the spec. Its `console` block is a real run from this lesson.
- `#![doc = include_str!("../README.md")]` reads the file at compile time and makes it part of the crate's documentation, right after the `//!` lines. One description, in two places it's needed: the repository's front page and `cargo doc`.
- The Rust block in the README is now a doctest too, so the example on the front page can't rot: `cargo test --doc` runs 3 tests instead of 2, and the third is the README's.
- The `console` block is left alone, because rustdoc only runs blocks it thinks are Rust. A block marked `console`, `text` or `sh` is shown and not run.
- `cargo doc --no-deps` builds the pages for this crate alone — `target/doc/logq/index.html` and a folder per module — which is what `docs.rs` serves for a published crate.

## Everything, together

```console runnable
$ cargo test 2>&1 | grep -E '^(     Running|   Doc-tests|test result)'
     Running unittests src/lib.rs (target/debug/deps/logq-e6eeb3529e3ff202)
test result: ok. 17 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running unittests src/main.rs (target/debug/deps/logq-a5967f122ea3f6f1)
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running tests/cli.rs (target/debug/deps/cli-9904bb6564e90e01)
test result: ok. 10 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s
   Doc-tests logq
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo clippy -q --all-targets -- -D warnings && echo 'clippy: clean'
clippy: clean
$ cargo fmt --check && echo 'logq: formatted'
logq: formatted
$ wc -l src/*.rs tests/cli.rs README.md
  114 src/filter.rs
   69 src/format.rs
   11 src/lib.rs
  283 src/main.rs
  280 src/record.rs
  167 tests/cli.rs
   45 README.md
  969 total
```

- Four targets, 33 tests: 17 in the library's modules, 3 in the binary's, 10 that run the command, 3 in the comments. Each kind covers what the others can't, and none of them needs a crate that isn't already there.
- Clippy with `-D warnings` and rustfmt are clean, over the tests as well: `--all-targets` is what makes Clippy look at `tests/cli.rs` and at the test modules.
- 969 lines, of which 167 are the integration tests and 45 the README.

The tool works, says what it does, and proves it. What's left is giving it away: a release build, the package's metadata, and `cargo publish` — which is lesson 6.

## Check yourself

```quiz
id: bin-exe-env
question: "An integration test in `tests/cli.rs` needs the path of the binary it's testing. Where does `env!(\"CARGO_BIN_EXE_logq\")` get it?"
options:
  - text: "Cargo sets that variable while building the test, so the path is baked in at compile time and points at the binary from this build"
    correct: true
  - text: "The test reads it from the environment when it runs, so the shell has to set it"
    why: "`env!` reads it at compile time; `std::env::var` is the one that reads at run time. Cargo sets it for the build, not for your shell."
  - text: "It's a path the test writes itself, from `target/debug/logq`"
    why: "That guesses the profile and the target folder. The variable is right whether the test runs in debug, release or a cross build."
explain: "There's one of these per binary in the package: `CARGO_BIN_EXE_<name>`, and it needs no dependency at all."
```

```quiz
id: drop-stdin
question: "Why does the test helper `drop(stdin)` after writing the input?"
options:
  - text: "Closing the pipe is what tells the program its input has ended; without it, both sides wait"
    correct: true
  - text: "To free the memory the written bytes used"
    why: "The bytes are already in the pipe. What the drop does is close the writing end."
  - text: "Because `write_all` leaves the pipe in a broken state"
    why: "`write_all` succeeded. The program is simply still reading, because nothing has said there's no more."
explain: "`logq` reads lines until the end of its input, so the test has to give it one."
```

```quiz
id: vec-writer
question: "The unit tests build a `Run::new(Vec::new())`. What would have to change to test the same thing if `Run` held a `StdoutLock` instead?"
options:
  - text: "The test would have to run the program and read its output, because there is nothing else a `StdoutLock` writes to"
    correct: true
  - text: "Nothing: a test can lock standard output too"
    why: "It can, and then the lines go to the test runner's own output, where no assertion can see them."
  - text: "The test would capture standard output with `print!` and a flag"
    why: "There's no such flag for a library's writes. Being generic over the writer is what makes the lines readable."
explain: "`Run<W>` is one type parameter that buys three tests which need no process at all."
```

```quiz
id: missing-docs-scope
question: "`#![warn(missing_docs)]` in `src/lib.rs` found ten items. What kind were they?"
options:
  - text: "Public struct fields and enum variants, which the lint checks as well as the types themselves"
    correct: true
  - text: "Private functions that had no comment"
    why: "The lint is about what a user of the crate can see. A private function is nobody else's business."
  - text: "The modules, which had no `//!` line of their own"
    why: "The three modules each start with a `//!` line. What was missing was a line per field and per variant."
explain: "A type's comment says what it is; a field's says what the value means, which is what someone reading `record.fields` needs."
```

```quiz
id: doctest-crate
question: "Why does the example on `Record::parse` start with `use logq::record::{Level, Record};`, when it's written inside that very module?"
options:
  - text: "rustdoc compiles each example as its own crate that depends on `logq`, so it sees the library from outside"
    correct: true
  - text: "rustdoc needs the import to find the types in the documentation it writes"
    why: "The links in the page come from the code, not the example. The import is there because the example is a separate program."
  - text: "Because doc comments can't see the module they're in"
    why: "That's nearly the right shape, for the right reason: the example isn't in that module at all, it's its own crate."
explain: "Which is what makes a doctest worth more than a comment: if the public interface isn't enough to do the thing, the doctest won't compile."
```

```quiz
id: readme-doctest
question: "After `#![doc = include_str!(\"../README.md\")]`, `cargo test --doc` ran 3 tests instead of 2. Why not 4, when the README has two fenced blocks?"
options:
  - text: "Only the Rust block is run; the one marked `console` is shown and left alone"
    correct: true
  - text: "The second block ran too, and one of the three is the crate's own description"
    why: "A crate description isn't a test. The count went up by exactly the one Rust block."
  - text: "rustdoc runs the first block in a file and skips the rest"
    why: "It runs every Rust block. The language on the fence is what decides."
explain: "It's why a README's shell transcript can be pasted in as it is, and why its Rust example can't rot."
```

## Your turn

```task
id: cli-tests
title: Tests that run the command
goal: |
  `~/lab/logq` is the finished tool: the library's 17 tests pass, and nothing tests the command. Write both kinds of test the binary needs.

  - A `#[cfg(test)]` module in `src/main.rs` with at least one test of `Run`: build it over a `Vec<u8>`, read a log of a few lines from a byte string, and check what was printed, what was counted and whether anything failed.
  - `tests/cli.rs` with at least eight tests that run the built binary through `env!("CARGO_BIN_EXE_logq")`, feeding it standard input and reading back its output, its errors and its exit status. Between them they should cover: standard input with no FILE, `--level`, `--where` with `--format json`, a time range with `count`, nothing kept being 1, `LOGQ_FORMAT` and the option that beats it, a named FILE, a FILE that isn't there being 2, a line that isn't a record being reported and skipped, and `--version`.

  `cargo test` passes, and `cargo clippy --all-targets -- -D warnings` stays clean over the tests as well.
hints:
  - "`Run::new(Vec::new())` is the whole trick for the unit tests: `run.out` is a `Vec<u8>`, so `String::from_utf8(run.out)` is what the run printed."
  - "`const LOG: &[u8] = br#\"…\"#;` is a raw byte string, and `&[u8]` is already a `BufRead`, so it can be passed to `read` as it is."
  - "`Command::new(env!(\"CARGO_BIN_EXE_logq\"))` is the binary Cargo built for this test. `env!` reads the variable at compile time, so there's nothing to set up."
  - "`.stdin(Stdio::piped())`, then `child.stdin.take()`, `write_all` and `drop` — the drop is what tells the program its input has ended."
  - "`child.wait_with_output()` gives an `Output` with `stdout`, `stderr` and `status`. `output.status.code()` is an `Option<i32>`, so the assertion is against `Some(2)`."
  - "`.env_remove(\"LOGQ_FORMAT\")` in the helper keeps a variable left over in a shell from changing what the tests see."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
  logq_cli
  logq_codes
checks:
  - name: the binary's own tests and the ones that run it both pass
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      printf 'bin %s\n' "$(cargo test -q --offline --bin logq 2>/dev/null | grep -c -E '^test result: ok\. [1-9]')"
      printf 'cli %s\n' "$(cargo test -q --offline --test cli 2>/dev/null | grep -c -E '^test result: ok\. ([89]|[1-9][0-9]) ')"
      grep -q -F 'CARGO_BIN_EXE_logq' tests/cli.rs && echo "the built binary yes"
    expect: |
      bin 1
      cli 1
      the built binary yes
  - name: every test in the package passes
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo test -q --offline 2>/dev/null | grep -c -E '^test result: ok\.'
      cargo test -q --offline 2>/dev/null | grep -c -E '^test result: FAILED'
    expect: |
      4
      0
  - name: Clippy and rustfmt are clean, over the tests too
    timeout: 300
    run: sy-lint /home/learner/lab/logq
    expect: ok
solution: |
  cd /home/learner/lab/logq
  mkdir -p tests
  cat >> src/main.rs <<'RS'

  #[cfg(test)]
  mod tests {
      use super::{Form, Run};
      use logq::{filter::Filter, format::Format, record::Level};

      /// Three lines: a record, a line that isn't one, and another record
      const LOG: &[u8] =
          br#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
  not json
  {"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
  "#;

      /// What a run over `LOG` printed, how many records it kept, and whether anything went wrong
      fn over_the_log(filter: Filter, format: Format) -> (String, usize, bool) {
          let mut run = Run::new(Vec::new());
          run.read(LOG, "log", &filter, format)
              .expect("a Vec never fails to take a write");
          (
              String::from_utf8(run.out).expect("the lines are text"),
              run.kept,
              run.failed,
          )
      }

      #[test]
      fn prints_the_records_it_keeps() {
          let (out, kept, failed) = over_the_log(
              Filter {
                  level: Some(Level::Warn),
                  ..Filter::default()
              },
              Format::Text,
          );
          assert_eq!(
              out,
              "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n"
          );
          assert_eq!(kept, 1);
          assert!(failed, "the line that isn't a record is a failure");
      }

      #[test]
      fn counts_without_printing_anything() {
          let (out, kept, _) = over_the_log(Filter::default(), Format::Count);
          assert_eq!(out, "");
          assert_eq!(kept, 2);
      }

      #[test]
      fn a_form_becomes_the_librarys_format() {
          assert_eq!(Format::from(Form::Text), Format::Text);
          assert_eq!(Format::from(Form::Json), Format::Json);
          assert_eq!(Format::from(Form::Count), Format::Count);
      }
  }
  RS
  cat > tests/cli.rs <<'RS'
  //! The spec's examples, messages and exit codes, run as the command.

  use std::{
      io::Write,
      process::{Command, Output, Stdio},
  };

  /// The log of the spec's examples
  const LOG: &str = r#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
  {"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
  {"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
  {"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
  {"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
  {"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
  "#;

  /// Runs the binary these tests were built with, with `args` and `input` on its standard input, and
  /// `LOGQ_FORMAT` either set to `format` or not set at all
  fn logq_env(format: Option<&str>, args: &[&str], input: &str) -> Output {
      let mut command = Command::new(env!("CARGO_BIN_EXE_logq"));
      command
          .args(args)
          .stdin(Stdio::piped())
          .stdout(Stdio::piped())
          .stderr(Stdio::piped());
      match format {
          Some(value) => {
              command.env("LOGQ_FORMAT", value);
          }
          None => {
              command.env_remove("LOGQ_FORMAT");
          }
      }
      let mut child = command.spawn().expect("the binary should start");
      let mut stdin = child
          .stdin
          .take()
          .expect("its standard input should be a pipe");
      stdin
          .write_all(input.as_bytes())
          .expect("it should read its input");
      drop(stdin);
      child.wait_with_output().expect("it should finish")
  }

  /// The same, for the tests that don't care what `LOGQ_FORMAT` is
  fn logq(args: &[&str], input: &str) -> Output {
      logq_env(None, args, input)
  }

  /// What the command printed
  fn out(output: &Output) -> &str {
      std::str::from_utf8(&output.stdout).expect("its output should be text")
  }

  /// What the command reported
  fn err(output: &Output) -> &str {
      std::str::from_utf8(&output.stderr).expect("its errors should be text")
  }

  /// The status the command exited with
  fn code(output: &Output) -> Option<i32> {
      output.status.code()
  }

  #[test]
  fn reads_standard_input_when_there_is_no_file() {
      let output = logq(&[], LOG);
      assert_eq!(out(&output).lines().count(), 6);
      assert_eq!(
          out(&output).lines().next(),
          Some("2026-10-16T08:00:01Z INFO  server started port=8080")
      );
      assert_eq!(code(&output), Some(0));
  }

  #[test]
  fn level_keeps_that_level_and_above() {
      let output = logq(&["-l", "warn"], LOG);
      assert_eq!(
          out(&output),
          "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n\
           2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500\n"
      );
      assert_eq!(code(&output), Some(0));
  }

  #[test]
  fn where_keeps_the_records_whose_field_has_that_value() {
      let output = logq(&["-w", "path=/api/items", "-f", "json"], LOG);
      assert_eq!(out(&output).lines().count(), 2);
      assert!(
          out(&output)
              .lines()
              .all(|line| line.contains(r#""path":"/api/items""#))
      );
      assert_eq!(code(&output), Some(0));
  }

  #[test]
  fn a_time_range_is_counted() {
      let range = [
          "--since",
          "2026-10-16T08:01:00Z",
          "--until",
          "2026-10-16T08:02:31Z",
      ];
      let output = logq(&[&range[..], &["-f", "count"]].concat(), LOG);
      assert_eq!(out(&output), "2\n");
      assert_eq!(code(&output), Some(0));
  }

  #[test]
  fn keeping_nothing_is_one_and_says_nothing() {
      let output = logq(&["-l", "error", "--since", "2026-10-16T09:00:00Z"], LOG);
      assert_eq!(out(&output), "");
      assert_eq!(err(&output), "");
      assert_eq!(code(&output), Some(1));
  }

  #[test]
  fn the_environment_is_the_default_and_the_option_wins() {
      let from_the_environment = logq_env(Some("count"), &[], LOG);
      assert_eq!(out(&from_the_environment), "6\n");
      let from_the_option = logq_env(Some("count"), &["-f", "text"], LOG);
      assert_eq!(out(&from_the_option).lines().count(), 6);
  }

  #[test]
  fn a_named_file_is_read() {
      let path = std::env::temp_dir().join("logq-cli-a-named-file.jsonl");
      std::fs::write(&path, LOG).expect("the test's log should be written");
      let output = logq(&[path.to_str().expect("a path of text"), "-f", "count"], "");
      assert_eq!(out(&output), "6\n");
      assert_eq!(code(&output), Some(0));
      std::fs::remove_file(&path).expect("the test's log should be removed");
  }

  #[test]
  fn a_file_that_is_not_there_is_two() {
      let output = logq(&["logq-no-such-file.jsonl"], "");
      assert_eq!(out(&output), "");
      assert!(
          err(&output).starts_with("logq: logq-no-such-file.jsonl: "),
          "{}",
          err(&output)
      );
      assert_eq!(code(&output), Some(2));
  }

  #[test]
  fn a_line_that_is_not_a_record_is_reported_and_skipped() {
      let output = logq(&[], &format!("[1]\n{LOG}"));
      assert_eq!(out(&output).lines().count(), 6);
      assert_eq!(err(&output), "logq: -:1: not a JSON object\n");
      assert_eq!(code(&output), Some(2));
  }

  #[test]
  fn the_version_is_the_specs_and_a_usage_error_is_two() {
      let version = logq(&["--version"], "");
      assert_eq!(out(&version), "logq 0.1.0\n");
      assert_eq!(code(&version), Some(0));
      let usage = logq(&["-l", "fatal"], "");
      assert!(err(&usage).contains("unknown level"), "{}", err(&usage));
      assert_eq!(code(&usage), Some(2));
  }
  RS
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: docs-and-readme
title: The docs, and a README that is a test
goal: |
  `~/lab/logq` has no README, and nothing checks that its public items are documented. Both, and an example that can't rot.

  - `#![warn(missing_docs)]` at the top of `src/lib.rs`. With the project's `-D warnings` it finds ten items — `Level`'s five variants and `Record`'s five fields — and each one gets a line saying what it's for.
  - An example in the doc comment on `Record::parse` and another on `Filter::matches`, each one a program of its own that uses the crate from outside, with assertions rather than printed output. `Filter::matches` shows a filter that keeps the record and one that doesn't.
  - `README.md` with the tool's name, a `console` block of a real run, and `## Usage`, `## Options` and `## Exit codes` sections, then a Rust example of the library.
  - `#![doc = include_str!("../README.md")]` so the README is the crate's front page, which makes its Rust block a doctest too: `cargo test --doc` runs three.

  `cargo clippy --all-targets -- -D warnings` is clean with the new lint on.
hints:
  - "`#![warn(missing_docs)]` is an inner attribute: it goes at the top of `src/lib.rs`, after the `//!` lines, and covers the crate."
  - "`cargo clippy --all-targets --message-format short -- -D warnings` lists what the lint found, one item to a line."
  - "The lint reaches fields and variants, not only the types: `pub ts: String` needs its own line."
  - "An example is fenced inside the doc comment, with `/// ` in front of every line of it, and `use logq::…;` at the top because rustdoc compiles it as its own crate."
  - "A fence marked `console` is shown and not run, so a shell transcript can go in the README as it is. An unmarked fence, or one marked `rust`, is a test."
  - "`#![doc = include_str!(\"../README.md\")]` reads the file at compile time, so the build fails if the README isn't there."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
  logq_cli
  logq_codes
checks:
  - name: the lint is on and the README is the crate's front page
    run: |
      cd /home/learner/lab/logq
      grep -q -F '#![warn(missing_docs)]' src/lib.rs && echo "missing_docs yes"
      grep -q -F 'include_str!("../README.md")' src/lib.rs && echo "the README yes"
      grep -c -E '^## (Usage|Options|Exit codes)' README.md
    expect: |
      missing_docs yes
      the README yes
      3
  - name: three doctests pass, one of them the README's
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo test -q --offline --doc 2>/dev/null | grep -c -E '^test result: ok\. [3-9]'
    expect: "1"
  - name: nothing public is left undocumented
    timeout: 300
    run: sy-lint /home/learner/lab/logq
    expect: ok
solution: |
  cd /home/learner/lab/logq
  python3 - <<'PY'
  p = "src/record.rs"; t = open(p).read()
  for field, doc in (
      ("    pub ts: String,", "    /// When the record was written, as the log wrote it"),
      ("    pub level: Level,", "    /// How serious it is"),
      ("    pub msg: String,", "    /// Its message"),
      ("    pub fields: BTreeMap<String, String>,", "    /// Every other field, as text, in order by name"),
      ("    pub line: String,", "    /// The line it was read from, which is what the `json` format prints"),
      ("    Trace,", "    /// The least serious: what a program says to itself"),
      ("    Debug,", "    /// What someone looking into a problem wants"),
      ("    Info,", "    /// What happened, in the ordinary course of things"),
      ("    Warn,", "    /// Something that may become a problem"),
      ("    Error,", "    /// Something that went wrong"),
  ):
      t = t.replace(field, doc + "\n" + field)
  old = "    /// The record that `line` holds\n"
  new = '''    /// The record that `line` holds
      ///
      /// ```
      /// use logq::record::{Level, Record};
      ///
      /// let line = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","ms":1840}"#;
      /// let record = Record::parse(line).unwrap();
      ///
      /// assert_eq!(record.level, Level::Warn);
      /// assert_eq!(record.msg, "slow request");
      /// assert_eq!(record.fields["ms"], "1840");
      /// ```
  '''
  open(p, "w").write(t.replace(old, new))

  p = "src/filter.rs"; t = open(p).read()
  old = "    /// Whether `record` meets every condition\n"
  new = '''    /// Whether `record` meets every condition
      ///
      /// ```
      /// use logq::{
      ///     filter::Filter,
      ///     record::{Level, Record},
      /// };
      ///
      /// let line = r#"{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"failed","status":500}"#;
      /// let record = Record::parse(line).unwrap();
      ///
      /// let serious = Filter { level: Some(Level::Warn), ..Filter::default() };
      /// assert!(serious.matches(&record));
      ///
      /// let ok = Filter { wheres: vec![("status".to_string(), "200".to_string())], ..Filter::default() };
      /// assert!(!ok.matches(&record));
      /// ```
  '''
  open(p, "w").write(t.replace(old, new))
  PY
  cat > README.md <<'MD'
  # logq

  `logq` filters and prints the records in a JSON lines log: one JSON object to a line, each with a
  timestamp, a level and a message, and any other fields it likes.

  ## Usage

  ```console
  $ logq -l warn app.jsonl
  2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
  2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
  ```

  With no FILE, or with `-`, it reads standard input. Several FILEs are read in order.

  ## Options

  - `-l, --level LEVEL` keeps the records at LEVEL or above, out of `trace`, `debug`, `info`, `warn` and `error`.
  - `-w, --where FIELD=VALUE` keeps the records whose FIELD is VALUE. Given more than once, every one has to hold.
  - `--since TS` keeps the records at TS or later, `--until TS` the ones before TS.
  - `-f, --format text|json|count` prints a line for each record, the JSON it was read from, or how many were kept. `LOGQ_FORMAT` sets the default.

  ## Exit codes

  - `0`: at least one record was kept.
  - `1`: nothing was kept.
  - `2`: something went wrong — a usage error, a FILE that couldn't be read, or a line that isn't a record. An error wins over a match.

  ## The library

  The command is a thin layer over the library, which parses a line, filters the record and renders it:

  ```rust
  use logq::{
      filter::Filter,
      format::{Format, render},
      record::Record,
  };

  let line = r#"{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}"#;
  let record = Record::parse(line).unwrap();

  assert!(Filter::default().matches(&record));
  assert_eq!(render(&record, Format::Text).unwrap(), "2026-10-16T08:03:00Z TRACE tick");
  ```
  MD
  cat > src/lib.rs <<'RS'
  //! logq: filters and prints the records in JSON lines log files.
  //!
  //! The library does the work, and `src/main.rs` only parses arguments and reports errors.
  //!
  //! The README is the rest of this page, so the tool has one description and not two:
  #![doc = include_str!("../README.md")]
  #![warn(missing_docs)]

  pub mod filter;
  pub mod format;
  pub mod record;
  RS
  cargo fmt
  cargo test --doc
  cargo clippy --all-targets -- -D warnings
```
