---
id: errors-and-exit-codes
title: "Errors and exit codes"
summary: "The tool prints the right lines and the wrong statuses: everything exits 0. This lesson gives it the spec's three codes. A `Failure` enum holds the two message shapes in one place, a `Run` keeps what was printed, counted and lost, `main` returns an `ExitCode` instead of a `Result`, and a closed pipe ends the run quietly instead of dying with a Rust panic message."
minutes: 45
objectives:
  - "Return an `ExitCode` from `main`, and say what each status means"
  - "Collect a program's failures as values, with one `Display` for the messages a spec writes"
  - "Keep the count and the failure flag with the writer, so the status comes from what happened"
  - "Tell a closed pipe apart from a real write error, and end quietly for the first"
  - "Check a tool's exit status from a shell, including through a pipe"
sources:
  - title: "std::process::ExitCode"
    url: https://doc.rust-lang.org/std/process/struct.ExitCode.html
  - title: "std::process::Termination"
    url: https://doc.rust-lang.org/std/process/trait.Termination.html
  - title: "std::io::ErrorKind"
    url: https://doc.rust-lang.org/std/io/enum.ErrorKind.html
  - title: "Command Line Applications in Rust: Exit codes"
    url: https://rust-cli.github.io/book/in-depth/exit-code.html
  - title: "std::error::Error::source"
    url: https://doc.rust-lang.org/std/error/trait.Error.html#method.source
---
## The statuses the tool has now

Every line the spec's examples ask for comes out right. What a shell sees afterwards doesn't:

```console runnable
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
status 0
$ logq -l error --since 2026-10-16T09:00:00Z app.jsonl
status 0
$ logq -f count missing.jsonl
logq: missing.jsonl: No such file or directory (os error 2)
0
status 0
$ logq /var/tmp/mixed.jsonl
logq: /var/tmp/mixed.jsonl:1: expected ident at line 1 column 2
2026-10-16T08:00:00Z INFO  kept
logq: /var/tmp/mixed.jsonl:4: not a JSON object
status 0
$ logq -l fatal app.jsonl
error: invalid value 'fatal' for '--level <LEVEL>': unknown level "fatal": expected trace, debug, info, warn or error

For more information, try '--help'.
status 2
```

- A run that kept records exits 0, which is right, and so does a run that kept none, which the spec says is 1. Nothing tells them apart yet.
- A FILE that isn't there is reported, and the status is still 0: a script that checks `logq` would carry on as though the log had been read.
- A line that isn't a record is reported, and the status is 0 again. The spec says 2 for both.
- The one status that is already right is clap's: a bad `--level` exits 2, because clap exits by itself when it can't parse the arguments.

A command-line tool's status is part of its interface. `grep` returns 0 for a match, 1 for no match and 2 for an error, and a shell leans on it: `if logq -l error app.jsonl > /dev/null; then …`. The spec asks for those three, with errors winning over matches.

## And what a closed pipe does

```console runnable
$ awk 'BEGIN { for (i = 0; i < 5000; i++) printf "{\"ts\":\"2026-10-16T08:00:00Z\",\"level\":\"info\",\"msg\":\"tick\",\"n\":%d}\n", i }' > /var/tmp/big.jsonl; wc -l < /var/tmp/big.jsonl
5000
$ set -o pipefail; cargo run -q --manifest-path /home/learner/lab/logq/Cargo.toml -- /var/tmp/big.jsonl | head -n 1; echo status $?
2026-10-16T08:00:00Z INFO  tick n=0
Error: Os { code: 32, kind: BrokenPipe, message: "Broken pipe" }
status 1
```

- `awk` writes a log with 5000 records, enough that the output doesn't fit in a pipe's buffer.
- `head -n 1` prints the first line and exits, which closes the pipe. The next write has nowhere to go.
- On Unix, writing to a closed pipe raises `SIGPIPE`, which ends a program silently. Rust's standard library ignores that signal before `main` runs, so the write returns an `io::Error` with `kind` `BrokenPipe` instead.
- `main` returned `io::Result<()>`, so that error became the program's exit: the standard library's `Termination` for a `Result` prints `Error:` and the error's `Debug`, then exits 1. The message is the raw `Os { code: 32, … }` struct, which is not what a user of a tool should ever see.
- `set -o pipefail` is what makes the shell report the first command's status instead of `head`'s. Without it, `$?` after a pipeline is the last command's, which is 0 here.

Three things to fix, then: the statuses, the messages, and the pipe.

## Failures as values

The two message shapes in the spec — `logq: FILE: MESSAGE` and `logq: FILE:LINE: MESSAGE` — are printed from two places in `main` today, each with its own `eprintln!`. One enum holds both, and one `Display` writes them:

```console runnable
$ sed -n '/^\/\/\/ Something the spec/,/^}$/p' src/main.rs
/// Something the spec says to report: any of these makes the exit status 2
#[derive(Debug)]
enum Failure {
    /// A FILE that couldn't be opened or read
    File(String, io::Error),
    /// A line that isn't a record: the FILE, the line's number from 1, and why
    Line(String, usize, ParseError),
    /// Writing the output failed, for a reason other than a closed pipe
    Output(io::Error),
}
$ sed -n '/^impl fmt::Display for Failure/,/^\/\/\/ One .--level/p' src/main.rs
impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Failure::File(name, e) => write!(f, "{name}: {e}"),
            Failure::Line(name, number, e) => write!(f, "{name}:{number}: {e}"),
            Failure::Output(e) => write!(f, "standard output: {e}"),
        }
    }
}

impl Error for Failure {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Failure::File(_, e) | Failure::Output(e) => Some(e),
            Failure::Line(_, _, e) => Some(e),
        }
    }
}

/// One `--level` value
```

- `Failure::File` is a FILE that couldn't be opened or read: its name, and the `io::Error` that says why.
- `Failure::Line` is a line that isn't a record: the FILE, the line's number counted from 1, and the `ParseError` from lesson 2.
- `Failure::Output` is a write that failed for a reason other than a closed pipe. The spec doesn't name it, because a tool that can't write has nothing left to say — but it happens, and a message is better than silence.
- `Display` writes each one the way the spec does, without the `logq: ` prefix, so whoever prints it decides on that. `{name}:{number}: {e}` is the whole of the line message's shape.
- `Error::source` gives back the error inside, which is what a caller walks when it wants the cause chain. `Failure::File(_, e) | Failure::Output(e) => Some(e)` is one arm for the two variants that hold an `io::Error`, because an or-pattern can bind the same name in both.
- The enum is in `main.rs`, not the library: it's about the command's messages, and a program using `logq` as a library reports its own way.

## The run, as it goes

`main` tracked `kept` in a local variable and printed failures as it met them. Both belong with the writer: the count is of what was printed, and the status is of what the whole run did.

```console runnable
$ sed -n '/^\/\/\/ The run as it goes/,/^impl<W: Write>/p' src/main.rs
/// The run as it goes: where the records are printed, how many were kept, and what went wrong
#[derive(Debug)]
struct Run<W> {
    out: W,
    kept: usize,
    failed: bool,
}

impl<W: Write> Run<W> {
$ sed -n '/^    \/\/\/ A run that has read nothing/,/^}$/p' src/main.rs
    /// A run that has read nothing yet and prints to `out`
    fn new(out: W) -> Run<W> {
        Run {
            out,
            kept: 0,
            failed: false,
        }
    }

    /// Reports `failure` the way the spec writes it, and remembers that something went wrong
    fn failure(&mut self, failure: Failure) {
        eprintln!("logq: {failure}");
        self.failed = true;
    }

    /// Reads `lines` from the FILE named `name`, printing the records `filter` keeps in `format`
    fn read(
        &mut self,
        lines: impl BufRead,
        name: &str,
        filter: &Filter,
        format: Format,
    ) -> io::Result<()> {
        for (number, line) in lines.lines().enumerate() {
            let line = line?;
            if line.trim().is_empty() {
                continue;
            }
            match Record::parse(&line) {
                Ok(record) if filter.matches(&record) => {
                    self.kept += 1;
                    if let Some(text) = render(&record, format) {
                        writeln!(self.out, "{text}")?;
                    }
                }
                Ok(_) => {}
                Err(e) => self.failure(Failure::Line(name.to_string(), number + 1, e)),
            }
        }
        Ok(())
    }

    /// Prints how many records were kept, which is all the `count` format prints
    fn count(&mut self) -> io::Result<()> {
        let kept = self.kept;
        writeln!(self.out, "{kept}")
    }

    /// The spec's status: 2 if anything went wrong, 1 if nothing was kept, 0 otherwise
    fn code(&self) -> ExitCode {
        match self {
            Run { failed: true, .. } => ExitCode::from(2),
            Run { kept: 0, .. } => ExitCode::from(1),
            _ => ExitCode::SUCCESS,
        }
    }
}
```

- `Run<W>` is generic over where it writes. `main` gives it a locked standard output; a test can give it a `Vec<u8>` and read back the lines, which is what lesson 5 does.
- `out` is owned, not borrowed, so there's one place the output goes and no lifetime to pass around.
- `kept` counts the records that matched, for `count` and for the status. `failed` remembers that something went wrong, which is all the status needs: the spec asks for 2, not for a list.
- `failure` is the one place `logq: ` is printed, and the one place `failed` is set. A failure that's reported but not remembered would exit 0, which is the bug this lesson is here to fix.
- `read` is lesson 3's loop as a method: `self.kept += 1` instead of a local, `self.failure(…)` instead of `eprintln!`, and `writeln!(self.out, …)` instead of a `&mut impl Write` parameter. A bad line is still reported and skipped, and the next line is still read.
- `count` prints the number. `let kept = self.kept;` first, because `writeln!(self.out, "{kept}")` borrows `self.out` for the write and the format arguments are read before that borrow ends.
- `code` is the spec's table, in the spec's order: anything failed is 2, nothing kept is 1, otherwise 0. `ExitCode::from(2)` takes a `u8`, and `ExitCode::SUCCESS` is the named 0. Matching `self` against `Run { failed: true, .. }` reads the rule off the struct, and `..` means the other fields don't matter for that arm.

## main returns a status

```console runnable
$ sed -n '/^fn main(/,/^}$/p' src/main.rs
fn main() -> ExitCode {
    let args = Args::parse();
    let (filter, format) = (args.filter(), args.format.into());
    let mut run = Run::new(io::stdout().lock());
    let files = if args.files.is_empty() {
        vec!["-".to_string()]
    } else {
        args.files.clone()
    };
    for name in files {
        let read = if name == "-" {
            run.read(io::stdin().lock(), "-", &filter, format)
        } else {
            match File::open(&name) {
                Ok(file) => run.read(BufReader::new(file), &name, &filter, format),
                Err(e) => {
                    run.failure(Failure::File(name.clone(), e));
                    Ok(())
                }
            }
        };
        match read {
            Ok(()) => {}
            // the spec: a closed pipe ends the run quietly, whatever is left to read
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::File(name.clone(), e)),
        }
    }
    if format == Format::Count {
        match run.count() {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::Output(e)),
        }
    }
    run.code()
}
```

- `fn main() -> ExitCode` is the other `Termination` the standard library gives: whatever `ExitCode` is returned becomes the process's status, with no `Error:` line printed.
- `Run::new(io::stdout().lock())` locks standard output once, for the whole run, as lesson 3 did.
- Each FILE is read through `run.read(…)`, and a file that won't open is a `Failure::File` with `Ok(())` in its place, so the loop goes on to the next file: the spec's rule.
- The `match read` is the pipe: a `BrokenPipe` returns `ExitCode::SUCCESS` right there, which stops the loop and says the run is fine. Any other write or read error is a failure, reported and remembered.
- `Err(e) if e.kind() == io::ErrorKind::BrokenPipe` is a match guard on the error's kind. The arms are tried in order, so the guard has to come before the catch-all `Err(e)`.
- The `count` write gets the same two arms, with `Failure::Output` for a real error, since the number isn't written per record but once at the end.
- `run.code()` is the last expression: the status comes from what the run did, in one place.

## Every status the spec asks for

```console runnable
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
status 0
$ logq -l error --since 2026-10-16T09:00:00Z app.jsonl
status 1
$ logq -w level=info app.jsonl
status 1
$ logq -f count missing.jsonl
logq: missing.jsonl: No such file or directory (os error 2)
0
status 2
$ logq /var/tmp/mixed.jsonl
logq: /var/tmp/mixed.jsonl:1: expected ident at line 1 column 2
2026-10-16T08:00:00Z INFO  kept
logq: /var/tmp/mixed.jsonl:4: not a JSON object
status 2
$ logq app.jsonl missing.jsonl
2026-10-16T08:00:01Z INFO  server started port=8080
2026-10-16T08:00:05Z DEBUG cache warmed entries=512
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
2026-10-16T08:02:31Z INFO  request done path=/api/items status=200
2026-10-16T08:03:00Z TRACE tick
logq: missing.jsonl: No such file or directory (os error 2)
status 2
```

- Records matched: 0.
- Nothing matched, because the range is after every record: 1. Nothing is printed, and that's not an error — grep's 1 means the same thing.
- Nothing matched because `level` isn't one of the other fields, so `-w level=info` can never hold: 1 again. The spec says a missing field doesn't match, and lesson 2's `Filter` is where that happened.
- A FILE that isn't there: the message, the count that was still printed, and 2.
- A file whose first line isn't JSON, whose second is blank and whose fourth is JSON but not an object: two messages, the one record that was good, and 2.
- A good file and a missing one: all six records, the message, and 2. Errors win over matches, which is why `code` asks about `failed` first.

## The pipe, and a write that really fails

```console runnable
$ set -o pipefail; cargo run -q --manifest-path /home/learner/lab/logq/Cargo.toml -- /var/tmp/big.jsonl | head -n 1; echo status $?
2026-10-16T08:00:00Z INFO  tick n=0
status 0
$ logq app.jsonl > /dev/full
logq: app.jsonl: No space left on device (os error 28)
status 2
$ logq -f count app.jsonl > /dev/full
logq: standard output: No space left on device (os error 28)
status 2
```

- `logq big.jsonl | head -n 1` now prints the first line and exits 0, quietly. Nothing is reported, because a reader that stops reading isn't the tool's failure.
- `/dev/full` is a device that accepts nothing: every write to it fails with `ENOSPC`. It's the easiest way to see the other half of the match arm.
- With the text format, the failing write is inside `read`, so the error comes back as that FILE's: `logq: app.jsonl: No space left on device (os error 28)`, and the status is 2.
- With `count`, the failing write is the one at the end, which is `Failure::Output`: `logq: standard output: …`, and 2 again. Both are real errors, not a reader that left, and the spec's 2 is right for them.

## Clean

```console runnable
clippy: clean
logq: formatted
$ wc -l < src/main.rs
227
```

Clippy with `-D warnings` and rustfmt still have nothing to say, and `main.rs` is 227 lines: the arguments, the failures, the run, and 37 lines of `main`.

What the tool hasn't got is a test that runs it. Every check so far has been a command typed by hand or by this lesson's checks; lesson 5 writes the tests that run the built binary, the docs that say what it does, and the doctest that proves an example in a comment still works.

## Check yourself

```quiz
id: result-main
question: "Before this lesson, a closed pipe made `logq` print `Error: Os { code: 32, kind: BrokenPipe, … }` and exit 1. Who printed that?"
options:
  - text: "The standard library's `Termination` for `Result`, which prints the error's `Debug` and exits 1"
    correct: true
  - text: "The `?` in `run`, which prints the error before returning it"
    why: "`?` only returns the error. Nothing was printed until `main` gave it back."
  - text: "The shell, which reports a failed pipeline that way"
    why: "The shell prints no such line. `set -o pipefail` only changes which status it reports."
explain: "`main` returning a `Result` is fine for a quick program, and wrong for a tool: the user sees a Rust struct instead of a sentence."
```

```quiz
id: exit-two-wins
question: "`logq app.jsonl missing.jsonl` prints six records and reports the missing file. What status does the spec want, and why does `code` get it right?"
options:
  - text: "2, because `code` asks about `failed` before it asks about `kept`"
    correct: true
  - text: "0, because records matched, and a missing file is only a warning"
    why: "The spec says errors win over matches. A script that ignored the 2 would think it had read every log it named."
  - text: "1, because one of the two files gave nothing"
    why: "1 is for a run that kept nothing at all. Here six records matched, and something also went wrong, so it's 2."
explain: "The order of the arms in `code` is the spec's rule, written once."
```

```quiz
id: broken-pipe-kind
question: "Why does the pipe arm come before the catch-all `Err(e)`?"
options:
  - text: "Match arms are tried in order, so a guarded arm has to be above the arm that would also match"
    correct: true
  - text: "Guards are always tried first, wherever they are"
    why: "There's no such rule. An arm below a catch-all is never reached."
  - text: "Because `ErrorKind::BrokenPipe` is a more specific type than `io::Error`"
    why: "Both arms match the same type. The guard is what tells them apart, and order is what decides."
explain: "`Err(e) if e.kind() == io::ErrorKind::BrokenPipe` and `Err(e)` both match any error, so swapping them would make the first unreachable — and the compiler wouldn't complain, because the catch-all is still valid."
```

```quiz
id: sigpipe
question: "Writing to a closed pipe raises `SIGPIPE`, which ends a process silently. Why does `logq` see an `io::Error` instead?"
options:
  - text: "Rust's standard library ignores `SIGPIPE` before `main` runs, so the write returns `EPIPE` to the program"
    correct: true
  - text: "A pipe that's been closed is a Rust error, not a signal, because the standard library uses its own pipes"
    why: "They're the same operating system pipes. What differs is what happens to the signal."
  - text: "`BufWriter` catches the signal and turns it into an error"
    why: "A buffer can't catch a signal. The runtime's choice to ignore it is what turns the failed write into a returned error."
explain: "It's a trade: a Rust program gets to decide what a closed pipe means, and in exchange every tool has to decide, which is this lesson's arm."
```

```quiz
id: own-the-writer
question: "`Run<W>` owns its `out` instead of borrowing a `&mut impl Write`. What does that buy?"
options:
  - text: "One place the output goes, no lifetime to thread through the struct, and a test can hand it a `Vec<u8>`"
    correct: true
  - text: "Writes that can't fail, since the struct controls the writer"
    why: "A write can still fail: that's what `Failure::Output` is for."
  - text: "It's required: a struct can't hold a `&mut` reference"
    why: "It can, with a lifetime parameter. Owning it is a choice that keeps the type simple."
explain: "`Run::new(Vec::new())` is the whole reason the generic is there rather than a `StdoutLock` field."
```

```quiz
id: pipefail
question: "In a shell, `logq big.jsonl | head -n 1; echo $?` prints 0 even when `logq` fails. Why?"
options:
  - text: "`$?` after a pipeline is the last command's status, so it's `head`'s; `set -o pipefail` is what reports the first failure instead"
    correct: true
  - text: "A pipeline hides the statuses of every command in it"
    why: "They're available — zsh keeps them in `$pipestatus`, and `pipefail` folds them into `$?`."
  - text: "`logq` exits 0 whenever its output is a pipe"
    why: "It exits 0 for a closed pipe only. A bad file still gives 2, pipe or no pipe."
explain: "It's worth knowing when testing a tool's statuses by hand: without `pipefail`, a pipe swallows the number you're looking for."
```

## Your turn

```task
id: exit-codes
title: The spec's exit codes
goal: |
  `~/lab/logq` is the tool as lesson 3 left it: every option works, every line comes out right, and every run exits 0. Give it the spec's statuses and the spec's messages.

  - A `Failure` enum with the two shapes the spec writes, `FILE: MESSAGE` and `FILE:LINE: MESSAGE`, in one `Display`, and a variant for a write that fails.
  - The count, the failure flag and the writer in one place, so the status comes from what the run did: 2 if anything went wrong, 1 if nothing was kept, 0 otherwise. Errors win over matches.
  - `main` returns an `ExitCode`, so no run ever prints a Rust `Error:` line.
  - A closed pipe — `logq big.jsonl | head -n 1` — ends the run quietly, with status 0. A write that fails for any other reason is reported and exits 2.

  `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`fn main() -> ExitCode` is the other `Termination` the standard library implements. `ExitCode::from(2)` takes a `u8`, and `ExitCode::SUCCESS` is 0."
  - "One enum with `File(String, io::Error)`, `Line(String, usize, ParseError)` and `Output(io::Error)` holds every failure, and its `Display` is the only place the shapes live. The `logq: ` prefix belongs to whoever prints it."
  - "A struct that owns the writer — `struct Run<W> { out: W, kept: usize, failed: bool }` — can keep lesson 3's loop as a method, count into `self.kept`, and report through a `failure` method that also sets `failed`."
  - "`match self { Run { failed: true, .. } => …, Run { kept: 0, .. } => …, _ => … }` reads the spec's table off the struct, in the spec's order."
  - "`Err(e) if e.kind() == io::ErrorKind::BrokenPipe` has to come before the catch-all `Err(e)`: arms are tried in order."
  - "`cargo run -q -- /var/tmp/big.jsonl | head -n 1; echo status $pipestatus[1]` is how to see the status of the command on the left of a pipe in zsh."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
  logq_cli
checks:
  - name: a run that kept records is 0, one that kept none is 1, a usage error is 2
    run: |
      sy-run /home/learner/lab/logq -l warn /home/learner/lab/logq-spec/app.jsonl > /dev/null; echo "match $?"
      sy-run /home/learner/lab/logq -l error --since 2026-10-16T09:00:00Z /home/learner/lab/logq-spec/app.jsonl > /dev/null; echo "none $?"
      sy-run /home/learner/lab/logq -l fatal /home/learner/lab/logq-spec/app.jsonl > /dev/null; echo "usage $?"
    expect: |
      match 0
      none 1
      usage 2
  - name: an error is 2, whether anything matched or not, and the records still come out
    run: |
      sy-run /home/learner/lab/logq /home/learner/lab/logq-spec/app.jsonl /home/learner/lab/nope.jsonl > /dev/null; echo "and-matches $?"
      sy-run /home/learner/lab/logq /home/learner/lab/nope.jsonl > /dev/null; echo "no-matches $?"
      printf 'not json\n\n{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"kept"}\n[1]\n' > /var/tmp/mixed.jsonl
      sy-run /home/learner/lab/logq /var/tmp/mixed.jsonl; echo "bad-line $?"
    expect: |
      and-matches 2
      no-matches 2
      2026-10-16T08:00:00Z INFO  kept
      bad-line 2
  - name: a closed pipe ends the run quietly, with status 0
    run: |
      awk 'BEGIN { for (i = 0; i < 5000; i++) printf "{\"ts\":\"2026-10-16T08:00:00Z\",\"level\":\"info\",\"msg\":\"tick\",\"n\":%d}\n", i }' > /var/tmp/big.jsonl
      { sy-run /home/learner/lab/logq /var/tmp/big.jsonl; echo "pipe $?" > /var/tmp/pipe-status; } | head -n 1
      cat /var/tmp/pipe-status
    expect: |
      2026-10-16T08:00:00Z INFO  tick n=0
      pipe 0
  - name: the spec's two message shapes, on standard error
    run: |
      cd /home/learner/lab/logq
      cargo build -q --offline 2>/dev/null
      printf 'not json\n\n{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"kept"}\n[1]\n' > /var/tmp/mixed.jsonl
      cargo run -q --offline -- /var/tmp/mixed.jsonl 2>&1 >/dev/null | grep -F 'mixed.jsonl:4:'
      cargo run -q --offline -- /home/learner/lab/nope.jsonl 2>&1 >/dev/null
    expect: |
      logq: /var/tmp/mixed.jsonl:4: not a JSON object
      logq: /home/learner/lab/nope.jsonl: No such file or directory (os error 2)
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/logq
    expect: ok
solution: |
  cd /home/learner/lab/logq
  cat > src/main.rs <<'RS'
  //! The `logq` command: it parses the arguments, reads the files, and prints what the library keeps.

  use clap::{Parser, ValueEnum};
  use logq::{
      filter::Filter,
      format::{Format, render},
      record::{Level, ParseError, Record, UnknownLevel},
  };
  use std::{
      error::Error,
      fmt,
      fs::File,
      io::{self, BufRead, BufReader, Write},
      process::ExitCode,
  };

  /// Filters and prints the records in JSON lines log files
  #[derive(Debug, Parser)]
  #[command(version, about)]
  struct Args {
      /// The logs to read, or `-` for standard input
      #[arg(value_name = "FILE")]
      files: Vec<String>,

      /// Keep the records at this level or above
      #[arg(short, long, value_name = "LEVEL", value_parser = level)]
      level: Option<Level>,

      /// Keep the records whose FIELD is VALUE, as many times as needed
      #[arg(short, long = "where", value_name = "FIELD=VALUE", value_parser = condition)]
      wheres: Vec<(String, String)>,

      /// Keep the records at this time or later
      #[arg(long, value_name = "TS")]
      since: Option<String>,

      /// Keep the records before this time
      #[arg(long, value_name = "TS")]
      until: Option<String>,

      /// How to print the records that are kept
      #[arg(short, long, value_enum, default_value_t, env = "LOGQ_FORMAT")]
      format: Form,
  }

  /// `Format`, as clap takes it from the command line
  #[derive(Debug, Default, Clone, Copy, PartialEq, Eq, ValueEnum)]
  enum Form {
      /// `TS LEVEL MSG` and the other fields
      #[default]
      Text,
      /// Each record's line as it was read
      Json,
      /// How many records were kept
      Count,
  }

  impl From<Form> for Format {
      fn from(form: Form) -> Format {
          match form {
              Form::Text => Format::Text,
              Form::Json => Format::Json,
              Form::Count => Format::Count,
          }
      }
  }

  /// Something the spec says to report: any of these makes the exit status 2
  #[derive(Debug)]
  enum Failure {
      /// A FILE that couldn't be opened or read
      File(String, io::Error),
      /// A line that isn't a record: the FILE, the line's number from 1, and why
      Line(String, usize, ParseError),
      /// Writing the output failed, for a reason other than a closed pipe
      Output(io::Error),
  }

  impl fmt::Display for Failure {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          match self {
              Failure::File(name, e) => write!(f, "{name}: {e}"),
              Failure::Line(name, number, e) => write!(f, "{name}:{number}: {e}"),
              Failure::Output(e) => write!(f, "standard output: {e}"),
          }
      }
  }

  impl Error for Failure {
      fn source(&self) -> Option<&(dyn Error + 'static)> {
          match self {
              Failure::File(_, e) | Failure::Output(e) => Some(e),
              Failure::Line(_, _, e) => Some(e),
          }
      }
  }

  /// One `--level` value
  fn level(value: &str) -> Result<Level, UnknownLevel> {
      value.parse()
  }

  /// One `--where` value, `FIELD=VALUE`
  fn condition(value: &str) -> Result<(String, String), String> {
      match value.split_once('=') {
          Some(("", _)) => Err("no field before the =".to_string()),
          Some((field, wanted)) => Ok((field.to_string(), wanted.to_string())),
          None => Err(format!("expected FIELD=VALUE, with an =, not {value:?}")),
      }
  }

  impl Args {
      /// The filter these arguments ask for
      fn filter(&self) -> Filter {
          Filter {
              level: self.level,
              wheres: self.wheres.clone(),
              since: self.since.clone(),
              until: self.until.clone(),
          }
      }
  }

  /// The run as it goes: where the records are printed, how many were kept, and what went wrong
  #[derive(Debug)]
  struct Run<W> {
      out: W,
      kept: usize,
      failed: bool,
  }

  impl<W: Write> Run<W> {
      /// A run that has read nothing yet and prints to `out`
      fn new(out: W) -> Run<W> {
          Run {
              out,
              kept: 0,
              failed: false,
          }
      }

      /// Reports `failure` the way the spec writes it, and remembers that something went wrong
      fn failure(&mut self, failure: Failure) {
          eprintln!("logq: {failure}");
          self.failed = true;
      }

      /// Reads `lines` from the FILE named `name`, printing the records `filter` keeps in `format`
      fn read(
          &mut self,
          lines: impl BufRead,
          name: &str,
          filter: &Filter,
          format: Format,
      ) -> io::Result<()> {
          for (number, line) in lines.lines().enumerate() {
              let line = line?;
              if line.trim().is_empty() {
                  continue;
              }
              match Record::parse(&line) {
                  Ok(record) if filter.matches(&record) => {
                      self.kept += 1;
                      if let Some(text) = render(&record, format) {
                          writeln!(self.out, "{text}")?;
                      }
                  }
                  Ok(_) => {}
                  Err(e) => self.failure(Failure::Line(name.to_string(), number + 1, e)),
              }
          }
          Ok(())
      }

      /// Prints how many records were kept, which is all the `count` format prints
      fn count(&mut self) -> io::Result<()> {
          let kept = self.kept;
          writeln!(self.out, "{kept}")
      }

      /// The spec's status: 2 if anything went wrong, 1 if nothing was kept, 0 otherwise
      fn code(&self) -> ExitCode {
          match self {
              Run { failed: true, .. } => ExitCode::from(2),
              Run { kept: 0, .. } => ExitCode::from(1),
              _ => ExitCode::SUCCESS,
          }
      }
  }

  fn main() -> ExitCode {
      let args = Args::parse();
      let (filter, format) = (args.filter(), args.format.into());
      let mut run = Run::new(io::stdout().lock());
      let files = if args.files.is_empty() {
          vec!["-".to_string()]
      } else {
          args.files.clone()
      };
      for name in files {
          let read = if name == "-" {
              run.read(io::stdin().lock(), "-", &filter, format)
          } else {
              match File::open(&name) {
                  Ok(file) => run.read(BufReader::new(file), &name, &filter, format),
                  Err(e) => {
                      run.failure(Failure::File(name.clone(), e));
                      Ok(())
                  }
              }
          };
          match read {
              Ok(()) => {}
              // the spec: a closed pipe ends the run quietly, whatever is left to read
              Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
              Err(e) => run.failure(Failure::File(name.clone(), e)),
          }
      }
      if format == Format::Count {
          match run.count() {
              Ok(()) => {}
              Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
              Err(e) => run.failure(Failure::Output(e)),
          }
      }
      run.code()
  }
  RS
  cargo fmt
  cargo clippy --all-targets -- -D warnings
```
