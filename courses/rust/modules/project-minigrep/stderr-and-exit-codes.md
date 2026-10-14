---
id: stderr-and-exit-codes
title: "Standard error and exit codes"
summary: "minigrep's error messages go to standard output, so `> output.txt` hides them in the file. `eprintln!` sends them to standard error, the stream a redirect or a pipe leaves on the screen. Then exit codes: minigrep exits with 0 when nothing matched, where `grep` exits with 1, and with 1 on an error, where `grep` exits with 2. `run` returns whether it found a line, and `main` turns that into grep's three codes, which `&&`, `||` and `if` in the shell can test."
minutes: 40
objectives:
  - "Print error messages on standard error with `eprintln!`, and results on standard output with `println!`"
  - "Redirect standard output and standard error with `>`, `2>` and `2>&1`, and know what a pipe carries"
  - "Read a program's exit status with `$?`, and use it with `&&`, `||` and `if`"
  - "Give minigrep grep's exit codes: 0 for a match, 1 for none, 2 for an error"
  - "Know what `process::exit` skips"
sources:
  - title: The Rust Programming Language, Redirecting Errors to Standard Error
    url: https://doc.rust-lang.org/book/ch12-06-writing-to-stderr-instead-of-stdout.html
  - title: std, eprintln!
    url: https://doc.rust-lang.org/std/macro.eprintln.html
  - title: std, process::exit
    url: https://doc.rust-lang.org/std/process/fn.exit.html
resources:
  - title: GNU grep manual, Exit Status
    url: https://www.gnu.org/software/grep/manual/grep.html#Exit-Status
    kind: reference
    note: "The three exit codes this lesson gives minigrep."
  - title: GNU Bash manual, Redirections
    url: https://www.gnu.org/software/bash/manual/html_node/Redirections.html
    kind: reference
    note: "`>`, `2>`, `2>&1` and the order they're applied in."
---

## Two streams

The Book: "In most terminals, there are two kinds of output: standard output (stdout) for general information and standard error (stderr) for error messages. This distinction enables users to choose to direct the successful output of a program to a file but still print error messages to the screen."

"The println! macro is only capable of printing to standard output". minigrep prints its results with `println!`, and its two error messages too.

## Errors in the file

`>` sends a command's standard output to a file instead of the screen. Without arguments, minigrep fails:

```console runnable
$ cargo run > output.txt
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/minigrep`
$ cat output.txt
Problem parsing arguments: not enough arguments
```

- `Compiling`, `Finished` and `Running` are on the screen: Cargo prints its progress on standard error, which `>` doesn't redirect.
- minigrep's own message isn't on the screen. It's in `output.txt`. The Book: "Our program is not currently well behaved". "It's much more useful for error messages like this to be printed to standard error so that only data from a successful run ends up in the file."

## eprintln!

Listing 12-24 changes the two `println!` calls in `main` to `eprintln!`. The std documentation: "Equivalent to the println! macro, except that output goes to io::stderr instead of io::stdout." And: "Use eprintln! only for error and progress messages. Use println! instead for the primary output of your program."

```console runnable
$ sed -n '/^fn main/,/^}/p' src/main.rs
fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        eprintln!("Problem parsing arguments: {err}");
        process::exit(1);
    });

    if let Err(e) = run(config) {
        eprintln!("Application error: {e}");
        process::exit(1);
    }
}
$ cargo run -q > output.txt; echo "exit $?"
Problem parsing arguments: not enough arguments
exit 1
$ wc -c output.txt
0 output.txt
```

- Both error messages use `eprintln!`. Everything else is as it was: `run` still prints the lines it finds with `println!`.
- The message is on the screen now, though stdout went to the file, and `exit 1`: `$?` is the exit status of the last command, here `cargo run`, which exits with minigrep's status.
- `wc -c output.txt` counts `0` bytes. `>` creates the file, or empties it, before the command runs, so it's there even when nothing was written to it.

## Results in the file

```console runnable
$ cargo run -q -- to poem.txt > output.txt
$ cat output.txt
Are you nobody, too?
How dreary to be somebody!
$ cargo run -q -- to missing.txt > output.txt; echo "exit $?"
Application error: No such file or directory (os error 2)
exit 1
```

- With a query and a file, nothing on the screen: the two lines went to `output.txt`. The Book: "This demonstrates that we're now using standard output for successful output and standard error for error output as appropriate."
- `missing.txt` doesn't exist. `fs::read_to_string` fails, `run` returns the error, and `main` prints `Application error: No such file or directory (os error 2)` on stderr. `(os error 2)` is Linux's error number for `ENOENT`.

## Redirecting standard error

Standard output is stream 1 and standard error is stream 2. `>` is short for `1>`:

```console runnable
$ cargo run -q 2> errors.txt; echo "exit $?"
exit 1
$ cat errors.txt
Problem parsing arguments: not enough arguments
$ cargo run -q -- to missing.txt 2> /dev/null; echo "exit $?"
exit 1
$ cargo run -q -- to missing.txt > all.txt 2>&1; cat all.txt
Application error: No such file or directory (os error 2)
```

- `2> errors.txt` sends stderr to the file: nothing on the screen but `exit 1`, from `echo`.
- `2> /dev/null` throws the message away. `/dev/null` discards what's written to it. The status still says it failed.
- `> all.txt 2>&1` sends stdout to `all.txt`, then stream 2 to where stream 1 goes now: both in the file. The order matters: `2>&1 > all.txt` would send stderr to the screen, where stdout was when `2>&1` was applied.

## Pipes carry standard output

A pipe, `|`, connects one command's stdout to the next one's standard input:

```console runnable
$ cargo run -q -- body poem.txt | wc -l
3
$ cargo run -q -- body missing.txt | wc -l
Application error: No such file or directory (os error 2)
0
```

- `wc -l` counts the 3 lines minigrep found.
- With a missing file, the error goes to the screen, not into the pipe, and `wc -l` counts `0` lines. With `println!`, it would have counted the message as one line found.

## Exit status

Every program exits with a status, a number from 0 to 255. 0 means success. `grep` uses three:

```console runnable
$ grep frog poem.txt; echo "exit $?"
How public, like a frog
exit 0
$ grep monomorphization poem.txt; echo "exit $?"
exit 1
$ grep frog missing.txt; echo "exit $?"
grep: missing.txt: No such file or directory
exit 2
$ grep --help | tail -n 6 | head -n 2
fewer than two FILEs, assume -h.  Exit status is 0 if any line is selected,
1 otherwise; if any error occurs and -q is not given, the exit status is 2.
```

- `exit 0`: a line matched. `exit 1`: none did, and `grep` printed nothing. `exit 2`: an error, with the message on stderr.
- `grep --help` says so: "Exit status is 0 if any line is selected, 1 otherwise; if any error occurs and -q is not given, the exit status is 2."

minigrep:

```console runnable
$ cargo run -q -- frog poem.txt; echo "exit $?"
How public, like a frog
exit 0
$ cargo run -q -- monomorphization poem.txt; echo "exit $?"
exit 0
$ cargo run -q -- frog missing.txt; echo "exit $?"
Application error: No such file or directory (os error 2)
exit 1
```

- `exit 0` for `monomorphization`, which isn't in the poem: `run` returned `Ok(())`, and `main` returned normally. A script can't tell "nothing found" from "found something".
- `exit 1` for the missing file, from `process::exit(1)`.

## grep's codes in minigrep

`run` knows whether it found a line, so it returns that, `Ok(true)` or `Ok(false)`, and `main` chooses the code:

```console runnable
$ sed -n '/^fn main/,/^}/p' src/main.rs
fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        eprintln!("Problem parsing arguments: {err}");
        process::exit(2);
    });

    match run(config) {
        Ok(true) => {}
        Ok(false) => process::exit(1),
        Err(e) => {
            eprintln!("Application error: {e}");
            process::exit(2);
        }
    }
}
$ sed -n '/^fn run/,/^}/p' src/main.rs
fn run(config: Config) -> Result<bool, Box<dyn Error>> {
    let contents = fs::read_to_string(config.file_path)?;

    let results = if config.ignore_case {
        search_case_insensitive(&config.query, &contents)
    } else {
        search(&config.query, &contents)
    };

    let found = !results.is_empty();
    for line in results {
        println!("{line}");
    }

    Ok(found)
}
$ cargo build -q
```

- `run` returns `Result<bool, Box<dyn Error>>`. `let found = !results.is_empty();` comes before the `for` loop: `for line in results` moves the vector into the loop, and it can't be used after.
- `Ok(found)` is the last expression.
- `match run(config)` has three arms. `Ok(true) => {}` does nothing, and `main` returns: status 0. `Ok(false) => process::exit(1)`. `Err(e)` prints the message, then `process::exit(2)`.
- The argument error exits with `2` too: it's an error, not a search that found nothing.

```console runnable
$ cargo run -q -- frog poem.txt; echo "exit $?"
How public, like a frog
exit 0
$ cargo run -q -- monomorphization poem.txt; echo "exit $?"
exit 1
$ cargo run -q -- frog missing.txt; echo "exit $?"
Application error: No such file or directory (os error 2)
exit 2
$ cargo run -q; echo "exit $?"
Problem parsing arguments: not enough arguments
exit 2
```

- `0`, `1`, `2` and `2`, as `grep` does.

The `bool` in the signature makes the compiler check the end of `run`. Left as it was:

```console runnable
$ cargo build -q
error[E0308]: mismatched types
   --> src/main.rs:64:8
    |
 64 |     Ok(())
    |     -- ^^ expected `bool`, found `()`
    |     |
    |     arguments to this enum variant are incorrect
    |
help: the type constructed contains `()` due to the type of the argument passed
   --> src/main.rs:64:5
    |
 64 |     Ok(())
    |     ^^^--^
    |        |
    |        this argument influences the type of `Ok`
note: tuple variant defined here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/result.rs:562:5
    |
562 |     Ok(#[stable(feature = "rust1", since = "1.0.0")] T),
    |     ^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `error[E0308]: mismatched types`: `expected bool, found ()`. `Ok(())` would be an `Ok` of the wrong type.

## Using the status

The shell tests exit statuses:

```console runnable
$ cargo run -q -- frog poem.txt > /dev/null && echo "a frog"
a frog
$ cargo run -q -- toad poem.txt > /dev/null || echo "no toad"
no toad
$ if ./target/debug/minigrep body poem.txt > /dev/null; then echo "some body"; fi
some body
```

- `a && b` runs `b` when `a` exits with 0: `frog` is in the poem, so `a frog` is printed.
- `a || b` runs `b` when `a` exits with something else: `toad` isn't in the poem, status 1, so `no toad`.
- `if a; then ...; fi` runs the `then` part when `a` exits with 0. `./target/debug/minigrep` is the program Cargo built, run without Cargo.
- `> /dev/null` hides the lines: only the status matters here.

## What process::exit skips

The std documentation: "Note that because this function never returns, and that it terminates the process, no destructors on the current stack or any other thread's stack will be run." Values in `main`, like `args`, aren't dropped: the operating system takes the memory back anyway. A value whose `drop` has work to do, like writing a file's last bytes, would lose it.

It also says: "it is recommended to only call this function at a known point where there are no more destructors left to run; or, preferably, simply return a type implementing Termination (such as ExitCode or Result) from the main function and avoid this function altogether". minigrep calls it at the end of `main`, where nothing is left to run.

## Check yourself

```quiz
id: println-stream
question: "Which stream does `println!` write to?"
options:
  - text: "Standard output"
    correct: true
  - text: "Standard error"
    why: "That's `eprintln!`."
  - text: "Whichever one isn't redirected"
    why: "The shell sets up the streams before the program starts, and `println!` writes to stream 1 wherever it goes."
explain: "\"The println! macro is only capable of printing to standard output\"."
```

```quiz
id: output-before
question: "Before Listing 12-24, what does `cargo run > output.txt`, without arguments, put in `output.txt`?"
options:
  - text: "`Problem parsing arguments: not enough arguments`"
    correct: true
  - text: "Nothing: the error is on the screen"
    why: "That's after Listing 12-24. Before, the message was printed with `println!`."
  - text: "Cargo's `Compiling` and `Running` lines"
    why: "Cargo prints those on stderr: they stayed on the screen."
explain: "\"Our program is not currently well behaved\"."
```

```quiz
id: cargo-progress
question: "Why are Cargo's `Compiling` and `Running` lines on the screen when stdout goes to a file?"
options:
  - text: "Cargo prints its progress on standard error"
    correct: true
  - text: "`>` only redirects the program Cargo runs"
    why: "`>` redirects `cargo`'s stdout, which minigrep inherits. Cargo's own lines aren't on it."
  - text: "Cargo writes them to the terminal directly"
    why: "They're on stream 2: `2> /dev/null` hides them."
explain: "\"Use eprintln! only for error and progress messages.\""
```

```quiz
id: both-to-file
question: "Which command puts minigrep's results and its error messages in `all.txt`?"
options:
  - text: "`minigrep to poem.txt > all.txt 2>&1`"
    correct: true
  - text: "`minigrep to poem.txt 2>&1 > all.txt`"
    why: "`2>&1` comes first, while stdout is still the screen: stderr goes there."
  - text: "`minigrep to poem.txt 2> all.txt`"
    why: "That's stderr only: the results stay on the screen."
explain: "Redirections apply from left to right."
```

```quiz
id: pipe-count
question: "After Listing 12-24, `minigrep body missing.txt | wc -l` prints what?"
options:
  - text: "The error message on the screen, then `0`"
    correct: true
  - text: "`1`: the error message is a line"
    why: "That was before Listing 12-24. A pipe carries stdout only."
  - text: "Nothing: the pipe stops at the error"
    why: "`wc -l` still runs and counts what it read: nothing."
explain: "The error is on stderr, which isn't in the pipe."
```

```quiz
id: grep-codes
question: "`grep monomorphization poem.txt` finds nothing. What's its exit status?"
options:
  - text: "1"
    correct: true
  - text: "0"
    why: "0 means a line was selected."
  - text: "2"
    why: "2 is for errors, like a missing file. Not finding a line isn't an error."
explain: "\"Exit status is 0 if any line is selected, 1 otherwise; if any error occurs and -q is not given, the exit status is 2.\""
```

```quiz
id: book-status
question: "With the Book's code, after Listing 12-24, what's minigrep's exit status when no line matches?"
options:
  - text: "0: `run` returns `Ok(())`, and `main` returns normally"
    correct: true
  - text: "1, as `grep`'s"
    why: "Nothing in the Book's `main` exits with 1 unless there's an error."
  - text: "2"
    why: "The Book's errors exit with 1, and finding nothing isn't one of them."
explain: "`monomorphization` printed nothing, then `exit 0`."
```

```quiz
id: found-before-loop
question: "Why is `let found = !results.is_empty();` before `for line in results`, not after?"
options:
  - text: "The loop moves `results`, so it can't be used after it"
    correct: true
  - text: "`is_empty` changes the vector"
    why: "It takes `&self` and only reads the length."
  - text: "The loop empties the vector as it goes"
    why: "It doesn't empty it: it takes it, and the vector is dropped at the end of the loop."
explain: "`for line in &results` would borrow it instead, and `Ok(!results.is_empty())` could come after."
```

```quiz
id: or-runs
question: "`minigrep toad poem.txt > /dev/null || echo \"no toad\"` prints `no toad`. Why?"
options:
  - text: "minigrep exits with 1, and `||` runs `echo` when the status isn't 0"
    correct: true
  - text: "`> /dev/null` makes minigrep fail"
    why: "`/dev/null` accepts anything. The status comes from the search."
  - text: "`||` runs `echo` after any command"
    why: "That's `;`. `&&` would run it only after a status of 0."
explain: "With grep's codes, scripts can use minigrep the way they use `grep`."
```

```quiz
id: exit-destructors
question: "What doesn't run when `process::exit` is called?"
options:
  - text: "The destructors of the values still alive, on every thread's stack"
    correct: true
  - text: "The `eprintln!` just before it"
    why: "That ran before the call, and it's written: stderr isn't buffered."
  - text: "Nothing: it's the same as returning from `main`"
    why: "Returning from `main` drops its values first. `process::exit` ends the process where it is."
explain: "The documentation recommends calling it where no destructors are left to run, or returning from `main` instead."
```

```command
id: stdout-to-file
question: "Run minigrep with `cargo run` to search `poem.txt` for `to`, with its standard output written to `output.txt`."
accept: ["cargo run -- to poem.txt > output.txt"]
pattern: '^cargo run( -q)? -- to poem\.txt ?> ?output\.txt$'
placeholder: cargo run …
```

```command
id: last-status
question: "Print the exit status of the last command."
accept: ["echo $?"]
pattern: '^echo "?\$\?"?$'
placeholder: echo …
```

## Practice

Errors on standard error, then grep's exit codes, in `~/lab/minigrep/src/main.rs`.

```task
id: errors-to-stderr
title: Errors on standard error
goal: |
  In `~/lab/minigrep/src/main.rs`, as Listing 12-24 does, print both error messages, `Problem parsing arguments: ...` and `Application error: ...`, on standard error. The lines minigrep finds stay on standard output, and an error still exits with a status other than 0.
hints:
  - "`eprintln!` takes the same arguments as `println!`."
  - "`cargo run > output.txt` should print the error on the screen and leave `output.txt` empty."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 9
checks:
  - name: The argument error is on stderr, not stdout, and the status isn't 0
    run: |
      @include shared/mg.sh
      out=$(mg 2>/dev/null); echo "stdout: [$out]"
      mg 2>&1 >/dev/null
      mg >/dev/null 2>&1; [ $? -ne 0 ] && echo "the status isn't 0"
    expect: |
      stdout: []
      Problem parsing arguments: not enough arguments
      the status isn't 0
  - name: The application error is on stderr, not stdout
    run: |
      @include shared/mg.sh
      out=$(mg to no-such-file.txt 2>/dev/null); echo "stdout: [$out]"
      mg to no-such-file.txt 2>&1 >/dev/null
    expect: |
      stdout: []
      Application error: No such file or directory (os error 2)
  - name: The lines found are on stdout, and stderr is empty
    run: |
      @include shared/mg.sh
      mg to poem.txt 2>/dev/null; echo "stderr: [$(mg to poem.txt 2>&1 >/dev/null)]"
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
      stderr: []
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          eprintln!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          eprintln!("Application error: {e}");
          process::exit(1);
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          let ignore_case = env::var("IGNORE_CASE").is_ok();

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      let results = if config.ignore_case {
          search_case_insensitive(&config.query, &contents)
      } else {
          search(&config.query, &contents)
      };

      for line in results {
          println!("{line}");
      }

      Ok(())
  }
  RS
  cargo run > output.txt
  cat output.txt
```

```task
id: grep-exit-codes
title: grep's exit codes
goal: |
  Make minigrep exit as `grep` does: with status 0 when it printed at least one line, 1 when no line matched, and 2 on an error, the argument error too. The messages stay as they are, on standard error.
hints:
  - "Make `run` return `Result<bool, Box<dyn Error>>`: whether it found a line."
  - "Compute it before the `for` loop, which moves the vector."
  - "`match run(config)` with `Ok(true)`, `Ok(false)` and `Err(e)` arms."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 10
checks:
  - name: A match prints the lines and exits with 0
    run: |
      @include shared/mg.sh
      mg frog poem.txt; echo "exit $?"
    expect: |
      How public, like a frog
      exit 0
  - name: No match prints nothing and exits with 1
    run: |
      @include shared/mg.sh
      mg monomorphization poem.txt; echo "exit $?"
    expect: exit 1
  - name: A missing file prints the error on stderr and exits with 2
    run: |
      @include shared/mg.sh
      mg frog no-such-file.txt 2>&1 >/dev/null; echo "exit $?"
    expect: |
      Application error: No such file or directory (os error 2)
      exit 2
  - name: Missing arguments exit with 2
    run: |
      @include shared/mg.sh
      mg 2>/dev/null; echo "exit $?"; mg frog 2>/dev/null; echo "exit $?"
    expect: |
      exit 2
      exit 2
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          eprintln!("Problem parsing arguments: {err}");
          process::exit(2);
      });

      match run(config) {
          Ok(true) => {}
          Ok(false) => process::exit(1),
          Err(e) => {
              eprintln!("Application error: {e}");
              process::exit(2);
          }
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          let ignore_case = env::var("IGNORE_CASE").is_ok();

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<bool, Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      let results = if config.ignore_case {
          search_case_insensitive(&config.query, &contents)
      } else {
          search(&config.query, &contents)
      };

      let found = !results.is_empty();
      for line in results {
          println!("{line}");
      }

      Ok(found)
  }
  RS
  cargo run -- monomorphization poem.txt; echo "exit $?"
```
