---
id: arguments-and-files
title: "Arguments and files"
summary: "The Book's command-line project, minigrep, starts here: a package that reads its arguments with `std::env::args` and a file with `fs::read_to_string`. This lesson prints the arguments with `dbg!` and finds the program's own path in the first one, sets that first one to any text, watches the shell expand `*.toml` before the program starts, passes `-i` past Cargo with `--`, and makes `env::args` panic on an argument that isn't UTF-8. Then it keeps the two arguments it needs, reads the poem the project searches, and reads what `expect` prints for a file that's missing, a file that isn't UTF-8, and a directory."
minutes: 40
objectives:
  - "Read a program's arguments with `env::args().collect()`, and know that the first one is the program's name"
  - "Pass arguments through `cargo run` with `--`, and know what the shell does to them first"
  - "Choose between `env::args` and `env::args_os` for arguments that may not be UTF-8"
  - "Read a whole file with `fs::read_to_string`, and read the errors it returns"
sources:
  - title: The Rust Programming Language, An I/O Project
    url: https://doc.rust-lang.org/book/ch12-00-an-io-project.html
  - title: The Rust Programming Language, Accepting Command Line Arguments
    url: https://doc.rust-lang.org/book/ch12-01-accepting-command-line-arguments.html
  - title: The Rust Programming Language, Reading a File
    url: https://doc.rust-lang.org/book/ch12-02-reading-a-file.html
  - title: std, env::args
    url: https://doc.rust-lang.org/std/env/fn.args.html
  - title: std, fs::read_to_string
    url: https://doc.rust-lang.org/std/fs/fn.read_to_string.html
resources:
  - title: std, env::args_os
    url: https://doc.rust-lang.org/std/env/fn.args_os.html
    kind: reference
    note: "The arguments as `OsString`s, which can hold any bytes the system gives a program; nothing panics."
  - title: Command Line Applications in Rust, Parsing command-line arguments
    url: https://rust-cli.github.io/book/tutorial/cli-args.html
    kind: guide
    note: "The same first step for another small grep, then the clap crate, which parses options, makes `--help` and reports bad arguments."
---

## The project

This module builds the Book's project from chapter 12, which says what it is: "we'll make our own version of the classic command line search tool grep (globally search a regular expression and print). In the simplest use case, grep searches a specified file for a specified string. To do so, grep takes as its arguments a file path and a string. Then, it reads the file, finds lines in that file that contain the string argument, and prints those lines."

The six lessons follow the Book's six sections, and each one changes the same package, `~/lab/minigrep`:

1. This lesson reads the two arguments and the file.
2. *Refactoring* moves the code out of `main`, into a `Config` and a `run` function that returns a `Result`, and starts a library crate.
3. *Test-driven search* writes the `search` function, test first.
4. *Environment variables* adds a search that ignores case, switched on by `IGNORE_CASE`.
5. *stderr and exit codes* prints errors where they belong, and makes the exit status mean something.
6. *minigrep with iterators* rewrites parts of it with the iterators of chapter 13.

The Book: "Our grep project will combine a number of concepts you've learned so far", which are modules, vectors and strings, error handling, traits and lifetimes, and tests.

## A new package

```console runnable
$ cargo new minigrep
    Creating binary (application) `minigrep` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ ls -a
.
..
.git
.gitignore
Cargo.toml
src
```

- `cargo new minigrep` makes a binary package, as the guessing game did: `Cargo.toml`, `src/main.rs` with *Hello, world!*, and a Git repository, `.git` and `.gitignore`.
- The name keeps it apart from `grep`, which is already on the system: `minigrep` is the package's name and its binary's.

## Reading the arguments

The Book: "To enable minigrep to read the values of command line arguments we pass to it, we'll need the std::env::args function provided in Rust's standard library. This function returns an iterator of the command line arguments passed to minigrep."

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let args: Vec<String> = env::args().collect();
    dbg!(args);
}
$ cargo run
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/minigrep`
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
]
$ cargo run -- needle haystack
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/minigrep needle haystack`
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
    "needle",
    "haystack",
]
$ cargo run -q -- needle haystack 2>/dev/null
```

- `env::args()` returns an `Args`, an iterator of `String`s: one for each argument.
- `.collect()` takes every item of the iterator and puts them in a collection, here the `Vec<String>` that `args` is declared as.
- `dbg!(args)` prints the file, line and column it's on, `[src/main.rs:5:5]`, the expression, `args`, and its value, formatted with `{:#?}`: one element per line.
- `cargo run` with no arguments: `args` has one element, `"target/debug/minigrep"`, the path Cargo started the program with. It's the path of the binary, relative to the package folder.
- `cargo run -- needle haystack`: what comes after `--` goes to the program. `Running` shows the command, and `args` has three elements: the path, then `needle` and `haystack`, in order.
- The second `cargo run` printed `Finished` and no `Compiling`: nothing had changed since the first build.
- `2>/dev/null` threw away stderr, and nothing was left: `dbg!` prints to stderr. It's for debugging, and doesn't mix with what a program prints on stdout.

`use std::env;` and then `env::args()` is the Book's style for functions: "in cases where the desired function is nested in more than one module, we've chosen to bring the parent module into scope rather than the function. By doing so, we can easily use other functions from std::env. It's also less ambiguous than adding use std::env::args and then calling the function with just args".

## The first argument is the program

The Book on `args[0]`: "This matches the behavior of the arguments list in C, letting programs use the name by which they were invoked in their execution." Whatever starts the program chooses it:

```console runnable
$ ./target/debug/minigrep needle
[src/main.rs:5:5] args = [
    "./target/debug/minigrep",
    "needle",
]
$ bash -c 'exec -a anything ./target/debug/minigrep needle'
[src/main.rs:5:5] args = [
    "anything",
    "needle",
]
```

- Run from the shell as `./target/debug/minigrep`, the first argument is `./target/debug/minigrep`, as typed. Cargo had started it as `target/debug/minigrep`.
- `exec -a anything` is a bash builtin that runs a program with `anything` as its first argument. The program is the same, and `args[0]` is `anything`.

The std documentation says what follows from that: "The first element is traditionally the path of the executable, but it can be set to arbitrary text, and might not even exist. This means this property should not be relied upon for security purposes." minigrep ignores it, and reads its arguments from index 1.

## What the shell does first

A program gets its arguments after the shell has read the command line. The std documentation: "On Unix systems the shell usually expands unquoted arguments with glob patterns (such as * and ?)."

```console runnable
$ cargo run -q -- *.toml
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
    "Cargo.toml",
]
$ cargo run -q -- '*.toml'
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
    "*.toml",
]
$ cargo run -q -- "two words" one
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
    "two words",
    "one",
]
```

- `*.toml`, without quotes: the shell replaced it with the file names that match, `Cargo.toml`, before `cargo` started. minigrep never saw a `*`.
- `'*.toml'`, in single quotes: the shell passed it as it is.
- `"two words" one`: quotes keep the space in one argument, so `args` has two arguments after the path, not three.

## Two hyphens

```console runnable
$ cargo run -q -i hello
error: unexpected argument '-i' found

  tip: to pass '-i' as a value, use '-- -i'

Usage: cargo run [OPTIONS] [ARGS]...

For more information, try '--help'.
$ cargo run -q -- -i hello
[src/main.rs:5:5] args = [
    "target/debug/minigrep",
    "-i",
    "hello",
]
```

- `cargo run -q -i hello`: Cargo reads `-i` as one of its own options, has none of that name, and stops with `error: unexpected argument '-i' found`. Its `tip` says what to do.
- `cargo run -q -- -i hello`: `--` ends Cargo's options. Everything after it goes to the program, `-i` too. The Book writes `--` in every `cargo run` of the project, even when the arguments don't start with `-`.
- `-q`, before `--`, is Cargo's: it leaves out `Compiling`, `Finished` and `Running`, so only the program's output is left. The rest of the lesson uses it.

## Arguments that aren't Unicode

An argument is bytes, and a `String` must be UTF-8. The std documentation: "The returned iterator will panic during iteration if any argument to the process is not valid Unicode. If this is not desired, use the args_os function instead."

```console runnable
$ cargo run -q -- "$(printf 'caf\351')"

thread 'main' (272942) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/env.rs:878:51:
called `Result::unwrap()` on an `Err` value: "caf\xE9"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `printf 'caf\351'` writes the bytes `caf` and `0xE9`, which is `é` in Latin-1 and isn't UTF-8.
- The panic comes from `env.rs` in std: turning the argument into a `String` failed, and `Args` unwrapped the `Err`. The value is printed as `"caf\xE9"`, with the byte that isn't UTF-8 escaped.
- `(272549)` after `'main'` is the thread's ID, which changes from run to run.

`env::args_os` returns `OsString`s, which hold what the system gave the program:

```console runnable
$ cat src/main.rs
use std::env;
use std::ffi::OsString;

fn main() {
    let args: Vec<OsString> = env::args_os().collect();
    dbg!(args);
}
$ cargo run -q -- "$(printf 'caf\351')"
[src/main.rs:6:5] args = [
    "target/debug/minigrep",
    "caf\xE9",
]
```

The same argument is there, and nothing panicked. The Book keeps `env::args`: "We've chosen to use std::env::args here for simplicity because OsString values differ per platform and are more complex to work with than String values." A search tool for any file name would use `args_os`; minigrep's arguments are typed text.

## Why collect needs a type

The Book: "We can use the collect function to create many kinds of collections, so we explicitly annotate the type of args to specify that we want a vector of strings." Without the annotation:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let args = env::args().collect();
    dbg!(args);
}
$ cargo build
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
error[E0283]: type annotations needed
    --> src/main.rs:4:9
     |
   4 |     let args = env::args().collect();
     |         ^^^^               ------- type must be known at this point
     |
     = note: multiple `impl`s satisfying `_: FromIterator<String>` found in the `alloc` crate:
             - impl FromIterator<String> for Box<str>;
             - impl FromIterator<String> for String;
note: required by a bound in `collect`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:2073:19
     |
2073 |     fn collect<B: FromIterator<Self::Item>>(self) -> B
     |                   ^^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::collect`
help: consider giving `args` an explicit type
     |
   4 |     let args: Vec<_> = env::args().collect();
     |             ++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `error[E0283]: type annotations needed`: `collect` can make anything that implements `FromIterator<String>`, and nothing says which.
- The note lists two of the candidates, `Box<str>` and `String`: a `String` can be made from `String`s, by joining them. `Vec<String>` is another.
- `help: consider giving args an explicit type` suggests `Vec<_>`: the `_` is filled in from the iterator, as `String`.

## Saving the arguments

Listing 12-2 keeps the two arguments in variables, and prints them:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let args: Vec<String> = env::args().collect();

    let query = &args[1];
    let file_path = &args[2];

    println!("Searching for {query}");
    println!("In file {file_path}");
}
$ cargo run -- test sample.txt
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/minigrep test sample.txt`
Searching for test
In file sample.txt
```

- `&args[1]` is a reference to the second element, the first argument after the program's path: the string to search for. `&args[2]` is the file's path. `args` keeps the `String`s; `query` and `file_path` are `&String`s that point into it.
- `sample.txt` doesn't exist, and nothing has opened it yet: the program prints its arguments and ends.

## Reading the file

The Book's test file is a poem by Emily Dickinson, `poem.txt` in the package folder, next to `Cargo.toml`. Listing 12-4 reads it:

```console runnable
$ cat poem.txt
I'm nobody! Who are you?
Are you nobody, too?
Then there's a pair of us - don't tell!
They'd banish us, you know.

How dreary to be somebody!
How public, like a frog
To tell your name the livelong day
To an admiring bog!
$ cat src/main.rs
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();

    let query = &args[1];
    let file_path = &args[2];

    println!("Searching for {query}");
    println!("In file {file_path}");

    let contents = fs::read_to_string(file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}
$ cargo run -- the poem.txt
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/minigrep the poem.txt`
Searching for the
In file poem.txt
With text:
I'm nobody! Who are you?
Are you nobody, too?
Then there's a pair of us - don't tell!
They'd banish us, you know.

How dreary to be somebody!
How public, like a frog
To tell your name the livelong day
To an admiring bog!
```

- `use std::fs;` brings in the module, as for `env`.
- The Book: "the new statement fs::read_to_string takes the file_path, opens that file, and returns a value of type std::io::Result<String> that contains the file's contents." `expect` returns the `String` in the `Ok`, or panics with its message.
- `poem.txt` is found because `cargo run` runs the program in the package folder, where the file is. A relative path is relative to the current directory.
- `With text:` and the poem: `{contents}` is the whole file, its newlines too. The empty line at the end is the poem's last newline followed by the one `println!` adds.
- rustfmt keeps the call on one line, under its 100 columns. The Book splits it before `.expect` to fit its page.

## When the file can't be read

The std documentation: "This function will return an error if path does not already exist. Other errors may also be returned according to OpenOptions::open. If the contents of the file are not valid UTF-8, then an error will also be returned."

```console runnable
$ cargo run -q -- the nothere.txt; echo "exit status $?"
Searching for the
In file nothere.txt

thread 'main' (273080) panicked at src/main.rs:13:50:
Should have been able to read the file: Os { code: 2, kind: NotFound, message: "No such file or directory" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

- `Os { code: 2, kind: NotFound, message: "No such file or directory" }` is the `io::Error`, printed with `{:?}` after the `expect` message: the system's error number, 2, its `ErrorKind`, and the system's text for it.
- `panicked at src/main.rs:13:50` is the `expect` call.
- `exit status 101` is what a Rust program that panics exits with.

```console runnable
$ printf 'caf\351\n' > latin1.txt
$ cargo run -q -- caf latin1.txt
Searching for caf
In file latin1.txt

thread 'main' (273087) panicked at src/main.rs:13:50:
Should have been able to read the file: Error { kind: InvalidData, message: "stream did not contain valid UTF-8" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- the src
Searching for the
In file src

thread 'main' (273093) panicked at src/main.rs:13:50:
Should have been able to read the file: Os { code: 21, kind: IsADirectory, message: "Is a directory" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `latin1.txt` has the same `0xE9` byte. The file opened and was read, and turning it into a `String` failed: `kind: InvalidData`, and no `code`, since the system didn't return an error, std did.
- `src` is a directory. Opening it worked, reading it didn't: `code: 21, kind: IsADirectory`.

Every error ends in a panic, with a message for the programmer. The Book: "the main function has multiple responsibilities: Generally, functions are clearer and easier to maintain if each function is responsible for only one idea. The other problem is that we're not handling errors as well as we could." The next lesson fixes both.

## Check yourself

```quiz
id: first-element
question: "`cargo run -- needle haystack`: what is `args[0]`?"
options:
  - text: "`\"target/debug/minigrep\"`, the path the program was started with"
    correct: true
  - text: "`\"needle\"`"
    why: "`needle` is `args[1]`. The first element is the program's name."
  - text: "`\"--\"`"
    why: "`--` is read by Cargo, which ends its options there, and doesn't pass it on."
explain: "That's why `query` is `&args[1]` and `file_path` is `&args[2]`."
```

```quiz
id: argv0-trust
question: "Can a program trust `args[0]` to be the path of its executable?"
options:
  - text: "No: whatever starts the program chooses it, and `exec -a anything` made it `anything`"
    correct: true
  - text: "Yes: the system always sets it to the executable's path"
    why: "The same binary had `target/debug/minigrep`, `./target/debug/minigrep` and `anything`."
  - text: "Only when the program was started by Cargo"
    why: "Cargo chose `target/debug/minigrep`, a relative path. Another program could choose anything."
explain: "\"The first element is traditionally the path of the executable, but it can be set to arbitrary text, and might not even exist.\""
```

```quiz
id: dash-i
question: "`cargo run -q -i hello` stops with `error: unexpected argument '-i' found`. Why?"
options:
  - text: "Cargo read `-i` as one of its own options; `cargo run -q -- -i hello` passes it to the program"
    correct: true
  - text: "minigrep doesn't accept `-i`"
    why: "minigrep never ran. The error is Cargo's, with Cargo's usage line."
  - text: "Options must come after the arguments"
    why: "Order isn't the problem: any `-i` before `--` is Cargo's."
explain: "Everything after `--` goes to the program, as it is."
```

```quiz
id: glob-expansion
question: "In a folder with `a.txt` and `b.txt`, `cargo run -q -- *.txt` runs the `dbg!` program. What's in `args` after the path?"
options:
  - text: "`\"a.txt\"` and `\"b.txt\"`"
    correct: true
  - text: "`\"*.txt\"`"
    why: "That's what `'*.txt'`, quoted, would pass. Unquoted, the shell expands it first."
  - text: "Nothing: Rust expands globs only with the glob crate"
    why: "The program gets the names; it's the shell that matched them."
explain: "\"On Unix systems the shell usually expands unquoted arguments with glob patterns (such as * and ?).\""
```

```quiz
id: invalid-unicode
question: "An argument has a byte that isn't UTF-8. What does `env::args().collect::<Vec<String>>()` do?"
options:
  - text: "It panics while iterating, with `called Result::unwrap() on an Err value`"
    correct: true
  - text: "It replaces the byte with `�`"
    why: "That's `String::from_utf8_lossy`. `Args` panics instead."
  - text: "It leaves the argument out"
    why: "Nothing is left out: the iterator panics on that argument."
explain: "`env::args_os` returns `OsString`s, which hold any argument, and doesn't panic."
```

```quiz
id: collect-annotation
question: "Why does `let args = env::args().collect();` fail with E0283?"
options:
  - text: "`collect` can build any `FromIterator<String>` type, and nothing says which one"
    correct: true
  - text: "`env::args` returns a type that can't be collected"
    why: "With `Vec<String>` or `Vec<_>`, the same call compiles."
  - text: "`dbg!` needs to know the type"
    why: "The error is at `let args`, before `dbg!`: the type must be known where `collect` is called."
explain: "The note listed `Box<str>` and `String` as two of the types it could be."
```

```quiz
id: read-to-string-type
question: "What does `fs::read_to_string(file_path)` return?"
options:
  - text: "`io::Result<String>`: the whole file as a `String`, or an `io::Error`"
    correct: true
  - text: "`String`, or a panic"
    why: "It returns the error. In Listing 12-4, it's `expect` that panics."
  - text: "`Vec<String>`, one per line"
    why: "It's one `String`, newlines and all. `lines()` splits it, in a later lesson."
explain: "Errors are returned for a path that doesn't exist, for any other error `OpenOptions::open` can return, and for contents that aren't valid UTF-8."
```

```quiz
id: latin1-file
question: "`fs::read_to_string` on a file with the byte `0xE9` returns which error?"
options:
  - text: "`kind: InvalidData`, `stream did not contain valid UTF-8`"
    correct: true
  - text: "`kind: NotFound`"
    why: "The file was found and read. The bytes couldn't become a `String`."
  - text: "None: it reads the byte as `é`"
    why: "`é` is two bytes in UTF-8, `0xC3 0xA9`. `0xE9` alone isn't UTF-8."
explain: "The error has no `code`: the system read the file fine, and std rejected what it read."
```

```quiz
id: panic-status
question: "`expect` panics on a missing file. What's the program's exit status?"
options:
  - text: "101"
    correct: true
  - text: "1"
    why: "1 is what `process::exit(1)` gives, in the next lesson. A panic that ends a Rust program exits with 101."
  - text: "2, the error's code"
    why: "`code: 2` is the system's error number for *No such file or directory*, not the exit status."
explain: "`echo \"exit status $?\"` printed `exit status 101`."
```

```quiz
id: dbg-stream
question: "`cargo run -q -- needle haystack 2>/dev/null` with the `dbg!` program prints nothing. Why?"
options:
  - text: "`dbg!` prints to stderr, and `2>/dev/null` threw stderr away"
    correct: true
  - text: "`-q` hides what the program prints"
    why: "`-q` hides Cargo's own lines. The program's output is untouched."
  - text: "`dbg!` prints only in tests"
    why: "It printed in every `cargo run` before this one."
explain: "`dbg!` is for the programmer, and stays out of what a program prints on stdout."
```

```command
id: run-with-args
question: "Run minigrep with Cargo, searching for `the` in `poem.txt`."
accept: [cargo run -- the poem.txt]
pattern: '^cargo run( -q)? -- the poem\.txt$'
placeholder: cargo run …
```

```command
id: run-binary
question: "Run the binary Cargo built in `target/debug`, with the same two arguments, without Cargo."
accept: [./target/debug/minigrep the poem.txt]
pattern: '^(\./)?target/debug/minigrep the poem\.txt$'
placeholder: ./target/…
```

## Practice

Each task is one step of the project in `~/lab/minigrep`, and the checks run minigrep with arguments and read what it prints. They check the program as that step leaves it: later lessons change what it prints, as the Book does.

```task
id: read-arguments
title: Read the arguments
goal: |
  Make the package `minigrep` in `~/lab` with `cargo new`, and give it Listing 12-2: it keeps the first argument in `query` and the second in `file_path`, and prints `Searching for ` and the query, then `In file ` and the path.
hints:
  - "`env::args().collect()` needs `Vec<String>` on the variable it goes into."
  - "`args[0]` is the program's path; the first argument is `args[1]`."
  - "`cargo run -- frog poem.txt` runs it with two arguments."
folder: /home/learner/lab/minigrep
checks:
  - name: The package is named minigrep
    run: grep -c '^name = "minigrep"$' /home/learner/lab/minigrep/Cargo.toml
    expect: "1"
  - name: "`minigrep frog poem.txt` prints the query and the path"
    run: |
      @include shared/mg.sh
      mg frog poem.txt 2>&1
    expect: |
      Searching for frog
      In file poem.txt
  - name: Arguments with spaces stay whole
    run: |
      @include shared/mg.sh
      mg "two words" "my notes.txt" 2>&1
    expect: |
      Searching for two words
      In file my notes.txt
solution: |
  cd /home/learner/lab
  cargo new minigrep
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;

  fn main() {
      let args: Vec<String> = env::args().collect();

      let query = &args[1];
      let file_path = &args[2];

      println!("Searching for {query}");
      println!("In file {file_path}");
  }
  RS
  cargo run -- frog poem.txt
```

```task
id: read-the-file
title: Read the file
goal: |
  In `~/lab/minigrep`, write the poem of Listing 12-3 to `poem.txt`, next to `Cargo.toml`, and make minigrep read the file it's given with `fs::read_to_string`, as in Listing 12-4: after the two lines it prints now, it prints `With text:` and the file.
hints:
  - "The poem is in *Reading the file*: nine lines, the fifth empty."
  - "`expect` gets the `String` out of the `io::Result`."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 1
checks:
  - name: poem.txt is the poem
    run: cat /home/learner/lab/minigrep/poem.txt
    expect: |
      I'm nobody! Who are you?
      Are you nobody, too?
      Then there's a pair of us - don't tell!
      They'd banish us, you know.

      How dreary to be somebody!
      How public, like a frog
      To tell your name the livelong day
      To an admiring bog!
  - name: "`minigrep the poem.txt` prints the poem after the two lines"
    run: |
      @include shared/mg.sh
      mg the poem.txt 2>&1 | head -n 5
    expect: |
      Searching for the
      In file poem.txt
      With text:
      I'm nobody! Who are you?
      Are you nobody, too?
  - name: It reads the file it's given
    run: |
      @include shared/mg.sh
      f=$(mktemp)
      printf 'first line\nsecond line\n' > "$f"
      mg x "$f" 2>&1 | tail -n +3
      rm -f "$f"
    expect: |
      With text:
      first line
      second line
solution: |
  cd /home/learner/lab/minigrep
  cat > poem.txt <<'TXT'
  I'm nobody! Who are you?
  Are you nobody, too?
  Then there's a pair of us - don't tell!
  They'd banish us, you know.

  How dreary to be somebody!
  How public, like a frog
  To tell your name the livelong day
  To an admiring bog!
  TXT
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;

  fn main() {
      let args: Vec<String> = env::args().collect();

      let query = &args[1];
      let file_path = &args[2];

      println!("Searching for {query}");
      println!("In file {file_path}");

      let contents = fs::read_to_string(file_path).expect("Should have been able to read the file");

      println!("With text:\n{contents}");
  }
  RS
  cargo run -- the poem.txt
```
