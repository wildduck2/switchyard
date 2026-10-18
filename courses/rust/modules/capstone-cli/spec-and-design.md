---
id: spec-and-design
title: "Spec and design"
summary: "This module builds one tool from start to finish: `logq`, which filters and prints the records in JSON lines log files. This lesson is its spec, the document that says what the tool does, which every later lesson's checks are graded against. It reads the spec closely, turns it into a plan, a library with modules for records, filters and output, a thin binary on top, and the types and errors each part needs, and starts the project with the first of those types, the log level, test-first."
minutes: 45
objectives:
  - "Read a tool's spec and list what it promises: inputs, options, output, errors and exit codes"
  - "Split a command-line tool into a library that does the work and a binary that parses arguments and reports errors"
  - "Plan the modules, types and errors before writing the code that uses them"
  - "Implement `FromStr`, `Display` and `Ord` for an enum, test-first"
sources:
  - title: "Command Line Applications in Rust: Testing"
    url: https://rust-cli.github.io/book/tutorial/testing.html
  - title: "The Rust Programming Language: Separation of Concerns for Binary Projects"
    url: https://doc.rust-lang.org/book/ch12-03-improving-error-handling-and-modularity.html
  - title: "Rust API Guidelines: Interoperability"
    url: https://rust-lang.github.io/api-guidelines/interoperability.html
  - title: "JSON Lines"
    url: https://jsonlines.org/
---
## A tool from a spec

Programs, services and many libraries write their logs as JSON lines: one JSON object a line, with the time, how serious it is, a message, and whatever else the program knew at the time. They're easy for programs to write and read, and hard to read by eye. `logq` is the tool this module builds for them: it reads JSON lines logs, keeps the records you ask for, and prints them in the form you ask for.

It's built from a spec, the way tools are built in teams: a document that says what the tool does, written before the code, that both the people writing it and the people using it can check it against. Every lesson's checks in this module are the spec's promises, run against your `logq`. So this lesson reads it closely, and turns it into a plan.

## The spec

A log for the examples, in `~/lab/logq-spec`:

```console runnable
$ cat app.jsonl
{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
{"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
$ wc -l app.jsonl
6 app.jsonl
```

- Six records, one a line. Each has `ts`, the time, `level` and `msg`. `port`, `entries`, `path`, `ms` and `status` are other fields, which differ from record to record: some are strings and some are numbers.
- `wc -l` counts the lines: 6.

### Input

- A log is JSON lines: each line is a JSON object with `ts`, a string, the time in RFC 3339 in UTC, ending in `Z`, like `2026-10-16T08:00:01Z`; `level`, one of `trace`, `debug`, `info`, `warn` and `error`; and `msg`, a string. It can have any other fields, of any JSON type. Blank lines are skipped.
- `logq [OPTIONS] [FILE]...` reads each FILE in order, a line at a time. With no FILE, or for a FILE that's `-`, it reads standard input.

### Options

- `-l, --level LEVEL`: keep the records at LEVEL or above, from `trace`, the least serious, to `error`, the most.
- `-w, --where FIELD=VALUE`, which can be given more than once: keep the records whose FIELD, written as text, is VALUE. A string is written without its quotes, and a number, `true`, `false` or `null` as JSON writes it. A record without FIELD isn't kept. Every `--where` has to hold.
- `--since TS` keeps the records whose `ts` is TS or later, and `--until TS` those whose `ts` is before TS. Times in UTC with the same form sort as text, so they're compared as text.
- `-f, --format FORMAT`, `text`, `json` or `count`, is how the records are printed. Without it, the variable `LOGQ_FORMAT` sets the format, and without that it's `text`.
- `--help` lists every option, with a line on what it does, and `--version` prints `logq 0.1.0`.

### Output

- `text` prints a line for each record: `ts`, the level in capitals padded to five characters, `msg`, then ` FIELD=VALUE` for each other field, sorted by name, with VALUE written as `--where` compares it.
- `json` prints each record's line as it was read.
- `count` prints one line: how many records were kept.

### Errors and exit status

- The exit status is 0 if any record was kept, 1 if none was, and 2 if there was an error. An error wins: a run that kept records and hit an error exits with 2.
- A FILE that can't be read is an error: `logq: FILE: MESSAGE` on standard error, with the error's own message. The other files are still read.
- A line that isn't a record, because it isn't JSON, isn't an object, or has no `ts`, `level` or `msg` of the right type, is an error: `logq: FILE:LINE: MESSAGE` on standard error, with the line's number, counted from 1, and what's wrong with it. The line is skipped, and the rest are still read. Standard input's FILE is `-`.
- A usage error, like an unknown option or level, is reported by the argument parser, with status 2.
- When what reads the output stops early, like `head -n 1`, `logq` stops quietly, with status 0.

### Examples

What the finished `logq` prints for `app.jsonl`:

```text
$ logq app.jsonl
2026-10-16T08:00:01Z INFO  server started port=8080
2026-10-16T08:00:05Z DEBUG cache warmed entries=512
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
2026-10-16T08:02:31Z INFO  request done path=/api/items status=200
2026-10-16T08:03:00Z TRACE tick
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
$ logq -w path=/api/items -f json app.jsonl
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
$ logq --since 2026-10-16T08:01:00Z --until 2026-10-16T08:02:31Z -f count app.jsonl
2
$ logq -l error -w path=/api/items app.jsonl; echo "status $?"
status 1
$ logq app.jsonl missing.jsonl > /dev/null; echo "status $?"
logq: missing.jsonl: No such file or directory (os error 2)
status 2
```

These are the spec's, written before any code, and the later lessons run your `logq` on the same file to check them.

## From the spec to a plan

Each part of the spec is something the code has to do, and the plan says where. The Rust book's advice for binaries is to split them: `main.rs` parses the arguments, calls the library, and turns errors into messages and exit codes, and `lib.rs` does the work, where tests can call it without starting a process. For `logq`:

- `record`: a `Record`, parsed from one line, with its `ts`, `level`, `msg` and other fields, and the line as it was read, for `json`. `Level`, with the five levels in order. A `ParseError` for a line that isn't a record, which says what's wrong.
- `filter`: a `Filter`, with a minimum level, the `--where` conditions and the time range, and a method that says whether it keeps a record.
- `format`: a `Format`, `text`, `json` or `count`, and the function that writes a record as a line of text.
- `main.rs`: the options, with clap, reading each FILE or standard input a line at a time, the messages on standard error, the exit status, and the closed pipe.

The order of the lessons follows the plan: the library, test-first, against the spec's examples; the command-line layer; errors and exit codes; tests, documentation and Clippy; and a release build, published to the sandbox's registry.

The plan as one picture: a line of the log down the left, the messages on the right, and the status the shell sees at the bottom.

```diagram logq-pipeline
One line through logq: the three library modules, the two kinds of message on standard error, and the exit status.
```

## The skeleton

```console runnable
$ cargo new --lib logq
    Creating library `logq` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
//! logq: filters and prints the records in JSON lines log files.
//!
//! The library does the work, and `src/main.rs` only parses arguments and reports errors.

pub mod filter;
pub mod format;
pub mod record;
$ cat src/record.rs
//! One log record: its time, level, message and other fields.
$ cat src/filter.rs
//! Which records to keep: a level, `FIELD=VALUE` conditions and a time range.
$ cat src/format.rs
//! How to print the records that are kept: as text, as JSON, or as a count.
$ cat src/main.rs
//! The `logq` command.

fn main() {
    println!("logq {}", env!("CARGO_PKG_VERSION"));
}
$ cargo run -q
logq 0.1.0
$ find src -type f | sort
src/filter.rs
src/format.rs
src/lib.rs
src/main.rs
src/record.rs
```

- `cargo new --lib` makes a library. A package can have a library and a binary at once: `src/main.rs` is the binary, named after the package, `logq`, and it can use the library as `logq::…`.
- `pub mod` declares each module, whose code is in the file of its name. Each starts with a `//!` comment, which says what it's for. The documentation shows it, and so does anyone who opens the file.
- `env!("CARGO_PKG_VERSION")` is the `version` in `Cargo.toml`, read when it's compiled, which is where `--version` will get it.

## Level, test-first

The first type is `Level`. The spec says what it has to do: be parsed from the five words, be ordered from `trace` to `error`, and be printed in capitals padded to five characters. The tests say that, before the code:

```console runnable
$ cat src/record.rs
//! One log record: its time, level, message and other fields.

use std::{error::Error, fmt, str::FromStr};

/// How serious a record is, from `Trace`, the least, to `Error`, the most
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Level {
    Trace,
    Debug,
    Info,
    Warn,
    Error,
}

/// The error for a level that isn't one of the five
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnknownLevel(pub String);

impl fmt::Display for UnknownLevel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "unknown level {:?}: expected trace, debug, info, warn or error",
            self.0
        )
    }
}

impl Error for UnknownLevel {}

impl FromStr for Level {
    type Err = UnknownLevel;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        todo!("parse {s}")
    }
}

impl fmt::Display for Level {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        todo!()
    }
}

#[cfg(test)]
mod tests {
    use super::{Level, UnknownLevel};

    #[test]
    fn parses_each_level() {
        assert_eq!("trace".parse(), Ok(Level::Trace));
        assert_eq!("warn".parse(), Ok(Level::Warn));
        assert_eq!("error".parse(), Ok(Level::Error));
    }

    #[test]
    fn rejects_other_words() {
        assert_eq!(
            "WARN".parse::<Level>(),
            Err(UnknownLevel("WARN".to_string()))
        );
        assert_eq!(
            "fatal".parse::<Level>(),
            Err(UnknownLevel("fatal".to_string()))
        );
    }

    #[test]
    fn orders_by_severity() {
        assert!(Level::Trace < Level::Debug);
        assert!(Level::Warn > Level::Info);
        assert_eq!(Level::Error.max(Level::Debug), Level::Error);
    }

    #[test]
    fn displays_in_capitals_and_pads() {
        assert_eq!(Level::Info.to_string(), "INFO");
        assert_eq!(format!("{:5}|", Level::Warn), "WARN |");
    }
}
$ cargo test -q 2>&1 | grep -E '^(test |running|test result)|panicked|not yet'
running 4 tests
thread 'record::tests::parses_each_level' (53544) panicked at src/record.rs:35:9:
not yet implemented: parse trace
thread 'record::tests::displays_in_capitals_and_pads' (53542) panicked at src/record.rs:41:9:
not yet implemented
thread 'record::tests::rejects_other_words' (53545) panicked at src/record.rs:35:9:
not yet implemented: parse WARN
test result: FAILED. 1 passed; 3 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sed -n '/^impl FromStr/,$p' src/record.rs | sed '/^#\[cfg(test)\]/,$d'
impl FromStr for Level {
    type Err = UnknownLevel;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s {
            "trace" => Ok(Level::Trace),
            "debug" => Ok(Level::Debug),
            "info" => Ok(Level::Info),
            "warn" => Ok(Level::Warn),
            "error" => Ok(Level::Error),
            other => Err(UnknownLevel(other.to_string())),
        }
    }
}

impl fmt::Display for Level {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.pad(match self {
            Level::Trace => "TRACE",
            Level::Debug => "DEBUG",
            Level::Info => "INFO",
            Level::Warn => "WARN",
            Level::Error => "ERROR",
        })
    }
}

$ cargo test -q 2>&1 | grep -E '^(running|test result)'
running 4 tests
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo clippy -q --all-targets -- -D warnings && echo clean
clean
```

- `#[derive(PartialOrd, Ord)]` on an enum orders the variants in the order they're declared, so `Trace` is the least and `Error` the most, which is what `--level` needs. `PartialEq` and `Eq` come with them, and `Copy`, since a level is a small value.
- `UnknownLevel` is the error for any other word. It implements `Display`, with a message that lists the five levels, and `Error`, so it can be used wherever an error can, like clap's value parsers in lesson 3.
- `FromStr` is what `"warn".parse()` calls: its `Err` type is `UnknownLevel`. `todo!` compiles, so the tests can run, and panics with "not yet implemented" when it's called.
- The first run is the failing one: three tests panic in the `todo!`s. `orders_by_severity` already passes, since the derive did that work. Each `panicked at` line has the thread's ID in parentheses, which differs from run to run.
- `from_str` matches the five words. Any other is `Err`, with the word, `WARN` too: the spec's levels are in lower case.
- `f.pad` writes a string the way `{:5}` asks: padded to the width. `write!(f, "WARN")` would ignore the width, and `{:5}|` would give `WARN|`.
- Then all four pass. The other two `running` lines are the binary's tests and the documentation's tests, none yet.
- `cargo clippy --all-targets -- -D warnings` checks the tests too, and makes every warning an error. The spec doesn't say so, but lesson 5 does: it stays clean from the start.

## Check yourself

```quiz
id: exit-status
question: "`logq -l error app.jsonl` keeps one record, and the file after it can't be read. What's the exit status?"
options:
  - text: "2: an error happened, and that wins over having kept a record"
    correct: true
  - text: "0: at least one record was kept"
    why: "The spec says an error wins: a run that kept records and also hit an error exits with 2, not 0."
  - text: "1: as if nothing was kept"
    why: "1 is for a clean run that kept nothing. A file that can't be read is an error, which is 2."
explain: "0 is a clean run with records, 1 a clean run with none, and 2 is any error."
```

```quiz
id: where-field
question: "`logq -w status=200 app.jsonl` is run on the spec's sample log. Which records does it keep?"
options:
  - text: "Only the one whose `status` field is `200`; records with no `status` field aren't kept"
    correct: true
  - text: "Every record, since `-w` only narrows what's printed, not what's kept"
    why: "`-w` is a filter like `-l`: a record that doesn't match isn't kept, and the exit status reflects that."
  - text: "Every record whose message mentions 200"
    why: "`--where` compares a named field's value, not the message's text."
explain: "A missing field doesn't match, so only records that have `status` set to `200` are kept."
```

```quiz
id: why-lib-bin
question: "Why does the plan put the work in `lib.rs` and leave `main.rs` thin?"
options:
  - text: "So the logic can be tested directly, as a library, without starting the `logq` process"
    correct: true
  - text: "A binary crate can't have unit tests at all"
    why: "It can, but a library's tests run without a process to start and arguments to pass it, which is simpler to write a lot of tests against."
  - text: "`clap` only works in a library crate"
    why: "`clap` works in either kind of crate. `main.rs` using it is the CLI layer, lesson 3."
explain: "Lesson 2 writes the library's tests test-first, calling its functions directly."
```

```quiz
id: unknown-level
question: "What does `\"fatal\".parse::<Level>()` return?"
options:
  - text: "`Err(UnknownLevel(\"fatal\".to_string()))`"
    correct: true
  - text: "`Ok(Level::Error)`, since `fatal` is at least as serious"
    why: "`FromStr` doesn't guess a closest match: `fatal` isn't one of the five words the spec names, so it's an error."
  - text: "It panics"
    why: "`from_str` returns a `Result`; nothing in it panics, once the `todo!`s are filled in."
explain: "`UnknownLevel` carries the word that didn't match, for the message."
```

```quiz
id: format-from-the-environment
question: "`logq` is run with no `-f`. Which format does it use?"
options:
  - text: "`LOGQ_FORMAT` if it is set, and `text` if it is not — the flag beats the variable, and the variable beats the default"
    correct: true
  - text: "`text` always: the variable is only read when the flag names it"
    why: "The variable is there so a shell can set a format once for every run."
  - text: "`json`, since a program reading another program's output is the common case"
    why: "The spec picks the human format by default and leaves `json` to the flag or the variable."
  - text: "`count`, the cheapest to produce"
    why: "Counting is a format you ask for, not a default."
explain: "Three places, in a fixed order, is the usual shape for a command-line tool's settings — and writing it down in the spec is what makes it testable."
```

```quiz
id: times-compared-as-text
question: "`--since` and `--until` compare a record's `ts` as text rather than parsing it. Why is that sound here?"
options:
  - text: "Because the spec requires RFC 3339 in UTC ending in `Z`, and times written that way sort as text in the same order they sort as times"
    correct: true
  - text: "Because the comparison is only approximate, and a filter does not need to be exact"
    why: "It is exact for the input the spec allows; that is the reason it is allowed."
  - text: "Because parsing a timestamp needs a dependency the tool does not have"
    why: "A dependency could be added. The point is that it is not needed for this input."
  - text: "Because the records are already in order, so only the first and last matter"
    why: "Each record is compared on its own, and nothing in the spec promises a sorted file."
explain: "Change the input to allow an offset such as `+02:00` and the trick breaks at once — which is why the restriction is in the spec rather than in a comment."
```

## Practice

```task
id: level-type
title: The Level type
goal: |
  `~/lab/logq` is the project's skeleton, with the four modules and the thin binary. `src/record.rs` has the tests for `Level` and the `UnknownLevel` error, and the code they test panics with `todo!`. Make them pass, without changing the tests:

  - `Level` has `Trace`, `Debug`, `Info`, `Warn` and `Error`, in that order, and comparing two levels compares how serious they are.
  - `"warn".parse::<Level>()` gives `Ok(Level::Warn)`, for each of the five lower-case words. Any other word gives `Err(UnknownLevel(word))`, with the word as it was given.
  - `Level::Info.to_string()` is `INFO`, and `format!("{:5}|", Level::Warn)` is `WARN |`: the level in capitals, padded to the width the format asks for.
  - `cargo clippy --all-targets -- -D warnings` is clean.
hints:
  - "`#[derive(PartialOrd, Ord)]` on an enum orders the variants in the order they're declared, which is why `orders_by_severity` passes before anything is written."
  - "`from_str` can `match s` on the five words, with `other => Err(UnknownLevel(other.to_string()))` for the rest."
  - "`f.pad(\"WARN\")` writes the string the way `{:5}` asks. `write!(f, \"WARN\")` ignores the width."
  - "`cargo test -q` after each change says which tests still fail."
folder: /home/learner/lab/logq
setup: |
  if [ ! -e /home/learner/lab/logq/Cargo.toml ]; then
    mkdir -p /home/learner/lab/logq/src
    cd /home/learner/lab/logq
    printf '[package]\nname = "logq"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    printf '//! logq: filters and prints the records in JSON lines log files.\n//!\n//! The library does the work, and `src/main.rs` only parses arguments and reports errors.\n\npub mod filter;\npub mod format;\npub mod record;\n' > src/lib.rs
    printf '//! Which records to keep: a level, `FIELD=VALUE` conditions and a time range.\n' > src/filter.rs
    printf '//! How to print the records that are kept: as text, as JSON, or as a count.\n' > src/format.rs
    printf '//! The `logq` command.\n\nfn main() {\n    println!("logq {}", env!("CARGO_PKG_VERSION"));\n}\n' > src/main.rs
    cat > src/record.rs <<'RS'
  //! One log record: its time, level, message and other fields.

  use std::{error::Error, fmt, str::FromStr};

  /// How serious a record is, from `Trace`, the least, to `Error`, the most
  #[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
  pub enum Level {
      Trace,
      Debug,
      Info,
      Warn,
      Error,
  }

  /// The error for a level that isn't one of the five
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct UnknownLevel(pub String);

  impl fmt::Display for UnknownLevel {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          write!(f, "unknown level {:?}: expected trace, debug, info, warn or error", self.0)
      }
  }

  impl Error for UnknownLevel {}

  impl FromStr for Level {
      type Err = UnknownLevel;

      fn from_str(s: &str) -> Result<Self, Self::Err> {
          todo!("parse {s}")
      }
  }

  impl fmt::Display for Level {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          todo!()
      }
  }

  #[cfg(test)]
  mod tests {
      use super::{Level, UnknownLevel};

      #[test]
      fn parses_each_level() {
          assert_eq!("trace".parse(), Ok(Level::Trace));
          assert_eq!("warn".parse(), Ok(Level::Warn));
          assert_eq!("error".parse(), Ok(Level::Error));
      }

      #[test]
      fn rejects_other_words() {
          assert_eq!("WARN".parse::<Level>(), Err(UnknownLevel("WARN".to_string())));
          assert_eq!("fatal".parse::<Level>(), Err(UnknownLevel("fatal".to_string())));
      }

      #[test]
      fn orders_by_severity() {
          assert!(Level::Trace < Level::Debug);
          assert!(Level::Warn > Level::Info);
          assert_eq!(Level::Error.max(Level::Debug), Level::Error);
      }

      #[test]
      fn displays_in_capitals_and_pads() {
          assert_eq!(Level::Info.to_string(), "INFO");
          assert_eq!(format!("{:5}|", Level::Warn), "WARN |");
      }
  }
  RS
  fi
checks:
  - name: "The tests are as they were, and they all pass"
    run: |
      cd /home/learner/lab/logq || exit 0
      grep -q 'assert_eq!(format!("{:5}|", Level::Warn), "WARN |")' src/record.rs && grep -q 'Err(UnknownLevel("fatal".to_string()))' src/record.rs && echo "tests unchanged" || echo "a test was changed"
      cargo test -q --offline --lib > /var/tmp/logq.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/logq.out)"
      grep -q -E '^test result: ok\. 4 passed' /var/tmp/logq.out && echo "4 tests" || echo "not 4 tests: $(grep -m 1 '^test result' /var/tmp/logq.out)"
    expect: "tests unchanged\ntests pass\n4 tests"
    timeout: 180
  - name: "Every level parses, in both directions, and an unknown one is an error"
    run: |
      rm -rf /var/tmp/logq-probe && mkdir -p /var/tmp/logq-probe/examples
      cp -R /home/learner/lab/logq/Cargo.toml /home/learner/lab/logq/src /var/tmp/logq-probe/ 2>/dev/null
      cat > /var/tmp/logq-probe/examples/levels.rs <<'RS'
      use logq::record::Level;
      fn main() {
          for word in ["trace", "debug", "info", "warn", "error", "Info", ""] {
              match word.parse::<Level>() {
                  Ok(level) => println!("{word} -> {level}"),
                  Err(e) => println!("{word} -> error: {e}"),
              }
          }
      }
      RS
      cd /var/tmp/logq-probe && cargo run -q --offline --example levels --target-dir /var/tmp/logq-target 2>/var/tmp/logq.err || echo "Level can't be used: $(grep -m 1 -E '^error' /var/tmp/logq.err)"
    expect: "trace -> TRACE\ndebug -> DEBUG\ninfo -> INFO\nwarn -> WARN\nerror -> ERROR\nInfo -> error: unknown level \"Info\": expected trace, debug, info, warn or error\n -> error: unknown level \"\": expected trace, debug, info, warn or error"
    timeout: 180
  - name: "The levels are ordered by how serious they are, and padding works"
    run: |
      cd /var/tmp/logq-probe 2>/dev/null || { echo "no probe crate"; exit 0; }
      cat > examples/order.rs <<'RS'
      use logq::record::Level::{Debug, Error, Info, Trace, Warn};
      fn main() {
          let mut levels = [Error, Trace, Warn, Debug, Info];
          levels.sort();
          println!("{}", levels.iter().map(|l| format!("{l:5}")).collect::<Vec<_>>().join("|"));
          println!("{}", Info >= Debug && Trace < Error && Warn.max(Info) == Warn);
      }
      RS
      cargo run -q --offline --example order --target-dir /var/tmp/logq-target 2>/var/tmp/logq.err || echo "the levels can't be ordered: $(grep -m 1 -E '^error' /var/tmp/logq.err)"
    expect: "TRACE|DEBUG|INFO |WARN |ERROR\ntrue"
    timeout: 180
  - name: "The modules are there, the binary runs, and Clippy is clean"
    run: |
      cd /home/learner/lab/logq || exit 0
      ls src | sort | tr '\n' ' '; echo
      cargo run -q --offline 2>/var/tmp/logq.err || echo "the binary doesn't run: $(grep -m 1 -E '^error' /var/tmp/logq.err)"
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/logq.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/logq.clippy)"
    expect: "filter.rs format.rs lib.rs main.rs record.rs\nlogq 0.1.0\nclippy clean"
    timeout: 240
solution: |
  cd /home/learner/lab/logq
  python3 - <<'PY'
  p = "src/record.rs"; t = open(p).read()
  t = t.replace('        todo!("parse {s}")', '''        match s {
              "trace" => Ok(Level::Trace),
              "debug" => Ok(Level::Debug),
              "info" => Ok(Level::Info),
              "warn" => Ok(Level::Warn),
              "error" => Ok(Level::Error),
              other => Err(UnknownLevel(other.to_string())),
          }''')
  t = t.replace("""    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          todo!()
      }""", """    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          f.pad(match self {
              Level::Trace => "TRACE",
              Level::Debug => "DEBUG",
              Level::Info => "INFO",
              Level::Warn => "WARN",
              Level::Error => "ERROR",
          })
      }""")
  open(p, "w").write(t)
  PY
  cargo test
  cargo clippy --all-targets -- -D warnings
```
