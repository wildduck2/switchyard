---
id: refactoring
title: "Refactoring"
summary: "minigrep reads its arguments and its file, all in `main`, and every error is a panic. This lesson follows the Book's refactoring one step at a time, compiling after each: the arguments go into a `Config` (after E0508 says why it can't take them from the slice without `clone`), `Config::new` panics with a better message, then becomes `Config::build`, which returns a `Result` that `main` turns into a message and `process::exit(1)`. The file is read in a `run` function that returns `Result<(), Box<dyn Error>>`; ignoring that `Result` hides a missing file behind exit status 0. Last, `src/lib.rs` starts the library crate with `search`, which `main.rs` uses as `minigrep::search`."
minutes: 45
objectives:
  - "Split a binary's work between `main` and functions it calls: parse the arguments, set up, run, handle errors"
  - "Group the configuration in a struct, and choose `clone` to own its strings"
  - "Return a `Result` from a constructor that can fail, and turn its error into a message and an exit status with `unwrap_or_else` and `process::exit`"
  - "Return `Result<(), Box<dyn Error>>` from `run`, propagate errors with `?`, and handle them in `main` with `if let`"
  - "Add a library crate to a binary package, and use it from `main.rs` by the package's name"
sources:
  - title: The Rust Programming Language, Refactoring to Improve Modularity and Error Handling
    url: https://doc.rust-lang.org/book/ch12-03-improving-error-handling-and-modularity.html
  - title: std, process::exit
    url: https://doc.rust-lang.org/std/process/fn.exit.html
resources:
  - title: std, Result::unwrap_or_else
    url: https://doc.rust-lang.org/std/result/enum.Result.html#method.unwrap_or_else
    kind: reference
    note: "Returns the `Ok` value, or calls the closure with the `Err` value and returns what the closure returns."
  - title: The Cargo Book, Cargo Targets
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
    kind: reference
    note: "`src/lib.rs` and `src/main.rs` are found without any configuration; the library target takes the package's name, with `-` turned into `_`."
---

## Four problems

The Book lists what's wrong with the program the last lesson left:

1. `main` parses the arguments and reads the file. "As a function gains responsibilities, it becomes more difficult to reason about, harder to test, and harder to change without breaking one of its parts."
2. `query` and `file_path` configure the program, and `contents` is part of its work, all in one scope. "It's best to group the configuration variables into one structure to make their purpose clear."
3. Every error reading the file prints `Should have been able to read the file`, whatever went wrong.
4. Too few arguments gives an `index out of bounds` panic, "that doesn't clearly explain the problem."

The Book's plan for a binary, what stays in `main`: "Calling the command line parsing logic with the argument values", "Setting up any other configuration", "Calling a run function in lib.rs", "Handling the error if run returns an error". The rest moves out, where tests can reach it: "Because you can't test the main function directly, this structure lets you test all of your program's logic by moving it out of the main function."

The Book takes small steps and compiles after each one: "It's good to check your progress often, to help identify the cause of problems when they occur." So does this lesson.

## No arguments

```console runnable
$ cargo run -q; echo "exit status $?"

thread 'main' (275013) panicked at src/main.rs:7:22:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

- `args` has only the program's path, so `args[1]` is past its end: `the len is 1 but the index is 1`.
- `src/main.rs:7:22` is `&args[1]`, the first index that fails.
- `exit status 101` is a panic's. The Book: "The line index out of bounds: the len is 1 but the index is 1 is an error message intended for programmers. It won't help our end users understand what they should do instead."

## A function for the arguments

Listing 12-5 moves the indexing into `parse_config`:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();

    let (query, file_path) = parse_config(&args);

    println!("Searching for {query}");
    println!("In file {file_path}");

    let contents = fs::read_to_string(file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}

fn parse_config(args: &[String]) -> (&str, &str) {
    let query = &args[1];
    let file_path = &args[2];

    (query, file_path)
}
$ cargo run -q -- the poem.txt | head -n 3
Searching for the
In file poem.txt
With text:
```

- `parse_config` borrows the arguments as a slice, `&[String]`: `&args`, a `&Vec<String>`, is turned into one.
- It returns a tuple of two `&str`s that point into `args`. One input reference, so the return value's references get its lifetime, by the elision rules.
- `main` still makes `query` and `file_path`; it no longer knows which index is which.

## A struct for the configuration

A tuple that's taken apart at once is "a sign that perhaps we don't have the right abstraction yet." Listing 12-6 returns a `Config` with named fields, which own their `String`s. Taking them out of the slice doesn't work:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = parse_config(&args);

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    let contents =
        fs::read_to_string(config.file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}

struct Config {
    query: String,
    file_path: String,
}

fn parse_config(args: &[String]) -> Config {
    let query = args[1];
    let file_path = args[2];

    Config { query, file_path }
}
$ cargo build -q
error[E0508]: cannot move out of type `[String]`, a non-copy slice
  --> src/main.rs:24:17
   |
24 |     let query = args[1];
   |                 ^^^^^^^
   |                 |
   |                 cannot move out of here
   |                 move occurs because `args[_]` has type `String`, which does not implement the `Copy` trait
   |
help: consider borrowing here
   |
24 |     let query = &args[1];
   |                 +
help: consider cloning the value if the performance cost is acceptable
   |
24 |     let query = args[1].clone();
   |                        ++++++++

error[E0508]: cannot move out of type `[String]`, a non-copy slice
  --> src/main.rs:25:21
   |
25 |     let file_path = args[2];
   |                     ^^^^^^^
   |                     |
   |                     cannot move out of here
   |                     move occurs because `args[_]` has type `String`, which does not implement the `Copy` trait
   |
help: consider borrowing here
   |
25 |     let file_path = &args[2];
   |                     +
help: consider cloning the value if the performance cost is acceptable
   |
25 |     let file_path = args[2].clone();
   |                            ++++++++

For more information about this error, try `rustc --explain E0508`.
error: could not compile `minigrep` (bin "minigrep") due to 2 previous errors
```

- `error[E0508]: cannot move out of type [String], a non-copy slice`: `args[1]` is a `String` in a slice that `parse_config` only borrows. Moving it out would leave a hole in `main`'s vector.
- The first `help` borrows, `&args[1]`, which gives a `&String`, and the fields are `String`s. The second clones.

The Book takes the clone: "the easiest, though somewhat inefficient, route is to call the clone method on the values. This will make a full copy of the data for the Config instance to own, which takes more time and memory than storing a reference to the string data. However, cloning the data also makes our code very straightforward because we don't have to manage the lifetimes of the references".

```console runnable
$ sed -n '/^fn parse_config/,$p' src/main.rs
fn parse_config(args: &[String]) -> Config {
    let query = args[1].clone();
    let file_path = args[2].clone();

    Config { query, file_path }
}
$ cargo run -q -- the poem.txt | head -n 3
Searching for the
In file poem.txt
With text:
```

Two short strings, copied once. Lesson 6 removes the copies with an iterator, which gives the strings up instead of lending them.

## A constructor

A function whose job is to make a `Config` belongs to `Config`, as `String::new` belongs to `String`. Listing 12-7 makes it `Config::new`, and Listing 12-8 checks the number of arguments before indexing:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::new(&args);

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    let contents =
        fs::read_to_string(config.file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}

struct Config {
    query: String,
    file_path: String,
}

impl Config {
    fn new(args: &[String]) -> Config {
        if args.len() < 3 {
            panic!("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        Config { query, file_path }
    }
}
$ cargo run -q; echo "exit status $?"

thread 'main' (275126) panicked at src/main.rs:26:13:
not enough arguments
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

- `impl Config` holds the functions associated with `Config`. `Config::new(&args)` calls `new` on the type, not on a value.
- `args.len() < 3`: the path and two arguments. Fewer, and `panic!` stops the program with its own message, `not enough arguments`.
- The message is better; the rest isn't. `thread 'main'`, the line of the source, the `RUST_BACKTRACE` note and status 101 are for programmers. The Book: "A call to panic! is more appropriate for a programming problem than a usage problem".

## A constructor that returns a Result

Listing 12-9 returns the error instead, and renames the function: "many programmers expect new functions to never fail." `main` isn't changed yet:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args);

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    let contents =
        fs::read_to_string(config.file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}

struct Config {
    query: String,
    file_path: String,
}

impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        Ok(Config { query, file_path })
    }
}
$ cargo build -q
error[E0609]: no field `query` on type `Result<Config, &str>`
 --> src/main.rs:9:41
  |
9 |     println!("Searching for {}", config.query);
  |                                         ^^^^^ unknown field
  |
help: one of the expressions' fields has a field of the same name
  |
9 |     println!("Searching for {}", config.unwrap().query);
  |                                         +++++++++

error[E0609]: no field `file_path` on type `Result<Config, &str>`
  --> src/main.rs:10:35
   |
10 |     println!("In file {}", config.file_path);
   |                                   ^^^^^^^^^ unknown field
   |
help: one of the expressions' fields has a field of the same name
   |
10 |     println!("In file {}", config.unwrap().file_path);
   |                                   +++++++++

error[E0609]: no field `file_path` on type `Result<Config, &str>`
  --> src/main.rs:13:35
   |
13 |         fs::read_to_string(config.file_path).expect("Should have been able to read the file");
   |                                   ^^^^^^^^^ unknown field
   |
help: one of the expressions' fields has a field of the same name
   |
13 |         fs::read_to_string(config.unwrap().file_path).expect("Should have been able to read the file");
   |                                   +++++++++

For more information about this error, try `rustc --explain E0609`.
error: could not compile `minigrep` (bin "minigrep") due to 3 previous errors
```

- `Config::build` returns `Result<Config, &'static str>`: a `Config`, or a string literal, which lives for the whole program.
- `Err("not enough arguments")` replaces the panic, and `Ok(Config { … })` wraps the value that was returned before.
- `main` uses the `Result` as if it were the `Config`: `error[E0609]: no field query on type Result<Config, &str>`. A `Result` has no fields; the `Config` is inside it.
- The `help` suggests `config.unwrap().query`, which compiles, and panics as before. The next step handles the `Err`.

## Handling the error in main

Listing 12-10:

```console runnable
$ cat src/main.rs
use std::env;
use std::fs;
use std::process;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        println!("Problem parsing arguments: {err}");
        process::exit(1);
    });

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    let contents =
        fs::read_to_string(config.file_path).expect("Should have been able to read the file");

    println!("With text:\n{contents}");
}

struct Config {
    query: String,
    file_path: String,
}

impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        Ok(Config { query, file_path })
    }
}
$ cargo run -q; echo "exit status $?"
Problem parsing arguments: not enough arguments
exit status 1
$ cargo run -q -- frog; echo "exit status $?"
Problem parsing arguments: not enough arguments
exit status 1
$ cargo run -q -- the poem.txt | head -n 3
Searching for the
In file poem.txt
With text:
```

- `unwrap_or_else` returns the `Config` inside an `Ok`. For an `Err`, it calls the closure, `|err| { … }`, with the error: an anonymous function, written in place, whose parameter goes between the bars. Chapter 13 covers closures, and so does the *Closures* module.
- The closure prints the error and calls `process::exit(1)`. The std documentation: "This function will never return and will immediately terminate the current process. The exit code is passed through to the underlying OS and will be available for consumption by another process." It returns `!`, so the closure's type checks: it never returns at all.
- `use std::process;` brings in the module, as for `env` and `fs`.
- No arguments, or one: `Problem parsing arguments: not enough arguments`, and `exit status 1`. Nothing else: no thread, no source line. The Book: "A nonzero exit status is a convention to signal to the process that called our program that the program exited with an error state."
- With two arguments, the program does what it did.

`process::exit` has a cost the documentation spells out: "no destructors on the current stack or any other thread's stack will be run." minigrep has nothing to clean up when it exits here.

## A run function

Listing 12-11 moves the rest of `main` into `run(config: Config)`. Listing 12-12 makes it return a `Result`, and uses `?` instead of `expect`:

```console runnable
$ cat src/main.rs
use std::env;
use std::error::Error;
use std::fs;
use std::process;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        println!("Problem parsing arguments: {err}");
        process::exit(1);
    });

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    run(config);
}

fn run(config: Config) -> Result<(), Box<dyn Error>> {
    let contents = fs::read_to_string(config.file_path)?;

    println!("With text:\n{contents}");

    Ok(())
}

struct Config {
    query: String,
    file_path: String,
}

impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        Ok(Config { query, file_path })
    }
}
$ cargo build
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
warning: unused `Result` that must be used
  --> src/main.rs:17:5
   |
17 |     run(config);
   |     ^^^^^^^^^^^
   |
   = note: this `Result` may be an `Err` variant, which should be handled
   = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
   |
17 |     let _ = run(config);
   |     +++++++

warning: `minigrep` (bin "minigrep") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
$ cargo run -q -- the nothere.txt; echo "exit status $?"
warning: unused `Result` that must be used
  --> src/main.rs:17:5
   |
17 |     run(config);
   |     ^^^^^^^^^^^
   |
   = note: this `Result` may be an `Err` variant, which should be handled
   = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
   |
17 |     let _ = run(config);
   |     +++++++

Searching for the
In file nothere.txt
exit status 0
```

- `Result<(), Box<dyn Error>>`: `()` when it worked, since `run` is called for what it does, and any error type that implements `Error` when it didn't. The Book: "Box<dyn Error> means the function will return a type that implements the Error trait, but we don't have to specify what particular type the return value will be." `use std::error::Error;` brings in the trait.
- `?` returns the `io::Error` from `run`, turned into a `Box<dyn Error>`: `?` calls `From`, and std has a `From` for any error type into `Box<dyn Error>`.
- `Ok(())` is the success, with the unit value inside.
- `warning: unused Result that must be used`: `main` calls `run` and drops what it returns. `Result` is marked `#[must_use]`, and `unused_must_use` is a warning on by default.

The warning is right. `nothere.txt` doesn't exist, `run` returned the `Err`, `main` dropped it, and the program ended normally: `Searching for the`, `In file nothere.txt`, nothing about the file, and `exit status 0`. A script that runs minigrep would think it worked. The warnings came back with `cargo run -q`: `-q` hides Cargo's lines, not the compiler's.

## Handling run's error

`run` returns nothing to unwrap, only an error to check, so the Book uses `if let`:

```console runnable
$ sed -n '/^fn main/,/^}/p' src/main.rs
fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        println!("Problem parsing arguments: {err}");
        process::exit(1);
    });

    println!("Searching for {}", config.query);
    println!("In file {}", config.file_path);

    if let Err(e) = run(config) {
        println!("Application error: {e}");
        process::exit(1);
    }
}
$ cargo run -q -- the nothere.txt; echo "exit status $?"
Searching for the
In file nothere.txt
Application error: No such file or directory (os error 2)
exit status 1
$ cargo run -q -- the src; echo "exit status $?"
Searching for the
In file src
Application error: Is a directory (os error 21)
exit status 1
$ cargo run -q -- the poem.txt | head -n 3
Searching for the
In file poem.txt
With text:
```

- `if let Err(e) = run(config)` runs the block only when `run` returned an `Err`, with the error in `e`. `unwrap_or_else` would return the `()` of the `Ok`, which nobody needs.
- The block is the same as the closure's: print, then `process::exit(1)`.
- `Application error: No such file or directory (os error 2)` is the `io::Error` printed with `{e}`, its `Display`: the system's message and its number. The last lesson's panic printed it with `{:?}`, `Os { code: 2, kind: NotFound, … }`.
- A directory gives `Is a directory (os error 21)`: each error has its own message now, which was the third problem.

## A library crate

The Book splits the package: `src/lib.rs` gets the searching, and `src/main.rs` keeps the rest. Listing 12-13 is `search` with no body yet, and Listing 12-14 calls it from `run`:

```console runnable
$ cat src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    unimplemented!();
}
$ cat src/main.rs
use std::env;
use std::error::Error;
use std::fs;
use std::process;

use minigrep::search;

fn main() {
    let args: Vec<String> = env::args().collect();

    let config = Config::build(&args).unwrap_or_else(|err| {
        println!("Problem parsing arguments: {err}");
        process::exit(1);
    });

    if let Err(e) = run(config) {
        println!("Application error: {e}");
        process::exit(1);
    }
}

struct Config {
    query: String,
    file_path: String,
}

impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        Ok(Config { query, file_path })
    }
}

fn run(config: Config) -> Result<(), Box<dyn Error>> {
    let contents = fs::read_to_string(config.file_path)?;

    for line in search(&config.query, &contents) {
        println!("{line}");
    }

    Ok(())
}
$ cargo build
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
warning: unused variable: `query`
 --> src/lib.rs:1:19
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                   ^^^^^ help: if this is intentional, prefix it with an underscore: `_query`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `contents`
 --> src/lib.rs:1:32
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                                ^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_contents`

warning: `minigrep` (lib) generated 2 warnings (run `cargo fix --lib -p minigrep` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
$ ls target/debug
build
deps
examples
incremental
libminigrep.d
libminigrep.rlib
minigrep
minigrep.d
$ cargo run -q -- frog poem.txt; echo "exit status $?"
warning: unused variable: `query`
 --> src/lib.rs:1:19
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                   ^^^^^ help: if this is intentional, prefix it with an underscore: `_query`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `contents`
 --> src/lib.rs:1:32
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                                ^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_contents`


thread 'main' (275408) panicked at src/lib.rs:2:5:
not implemented
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

- `src/lib.rs` makes the package a library crate as well as a binary one. Cargo builds both: `libminigrep.rlib` is the library, and `minigrep` the program, which links it.
- `pub` makes `search` part of the library's public API. The binary is another crate, and uses only what's public.
- `use minigrep::search;`: the library crate is named after the package. From `main.rs`, it's an outside crate, like `rand` was.
- `search` takes the query and the contents, and returns the lines that match, as `&str`s into `contents`: the `'a` on `contents` and on the result says so. The next lesson writes the body and explains the signature.
- `run` prints each line `search` returns, and nothing else: the Book removes the `Searching for` and `In file` lines from `main` "so that our program only prints the search results (if no errors occur)."
- `unimplemented!()` panics with `not implemented` when it runs: `panicked at src/lib.rs:2:5`. It lets the signature compile before the body exists.
- `unused variable: query` and `contents`: the body uses neither yet. Lesson 3's test makes them used.

The Book moves `search` alone; `Config` and `run` stay in `main.rs`. Lesson 3's tests go in `src/lib.rs`, next to the function they test.

Without `pub`:

```console runnable
$ head -n 1 src/lib.rs
fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
$ cargo build -q
warning: unused variable: `query`
 --> src/lib.rs:1:15
  |
1 | fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |               ^^^^^ help: if this is intentional, prefix it with an underscore: `_query`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `contents`
 --> src/lib.rs:1:28
  |
1 | fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                            ^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_contents`

warning: function `search` is never used
 --> src/lib.rs:1:4
  |
1 | fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |    ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

error[E0603]: function `search` is private
 --> src/main.rs:6:15
  |
6 | use minigrep::search;
  |               ^^^^^^ private function
  |
note: the function `search` is defined here
 --> src/lib.rs:1:1
  |
1 | fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `error[E0603]: function search is private`: the library compiled, and `main.rs` can't import what it doesn't export.
- `function search is never used`: inside the library nothing calls it, and nothing outside can.

The refactoring, finished, in one picture:

```diagram main-and-library
What stays in main.rs, what moved to the library where tests can reach it, and the four problems it answers.
```

## Check yourself

```quiz
id: why-move-out
question: "`main` should keep which jobs, in the Book's plan?"
options:
  - text: "Parsing the arguments by calling the parsing code, setting up, calling `run`, and handling `run`'s error"
    correct: true
  - text: "All of the program, so it can be read in one place"
    why: "That's the starting point. \"Because you can't test the main function directly\", the logic moves out."
  - text: "Only `run`; argument parsing goes to the library"
    why: "Parsing the arguments starts from `main`; it can move into a function or a type when it gets complicated."
explain: "\"main.rs handles running the program and lib.rs handles all the logic of the task at hand.\""
```

```quiz
id: e0508
question: "`let query = args[1];` with `args: &[String]` fails with E0508. Why?"
options:
  - text: "It would move a `String` out of a borrowed slice, leaving a hole in the vector that owns it"
    correct: true
  - text: "Slices can't be indexed"
    why: "`&args[1]` and `args[1].clone()` index the same slice and compile."
  - text: "`String` must be declared `Copy` first"
    why: "`String` can't be `Copy`: it owns heap memory. Borrow it or clone it."
explain: "The help offered both: `&args[1]`, and `args[1].clone()`, which Listing 12-6 uses."
```

```quiz
id: why-clone
question: "Why does the Book clone the two arguments into `Config`?"
options:
  - text: "The fields own their strings, so `Config` needs no lifetime, and the copies are small and made once"
    correct: true
  - text: "References into `args` can't be stored in a struct"
    why: "They can, with a lifetime parameter on `Config`. The Book chose not to manage one."
  - text: "`clone` is free for `String`s"
    why: "It copies the bytes: \"which takes more time and memory than storing a reference to the string data.\""
explain: "\"It's better to have a working program that's a bit inefficient than to try to hyperoptimize code on your first pass.\""
```

```quiz
id: new-vs-build
question: "Why is the function renamed from `new` to `build` when it starts returning a `Result`?"
options:
  - text: "Programmers expect `new` never to fail"
    correct: true
  - text: "A function named `new` can't return a `Result`"
    why: "Nothing in the language stops it. The name is a convention."
  - text: "`build` is a keyword for constructors"
    why: "It's an ordinary name. Rust has no constructor keyword."
explain: "The return type says it can fail, and the name agrees."
```

```quiz
id: e0609
question: "`let config = Config::build(&args);` then `config.query` fails with E0609. Why?"
options:
  - text: "`config` is a `Result<Config, &str>`, and a `Result` has no field `query`"
    correct: true
  - text: "`query` is private"
    why: "`main` is in the same module as `Config`, so private fields are visible to it."
  - text: "`build` needs `mut args`"
    why: "It only reads the slice."
explain: "The `Config` is inside the `Ok`: `unwrap_or_else` takes it out, or handles the `Err`."
```

```quiz
id: unwrap-or-else
question: "What does `Config::build(&args).unwrap_or_else(|err| { … })` do with an `Err`?"
options:
  - text: "Calls the closure with the error; here it prints it and calls `process::exit(1)`"
    correct: true
  - text: "Panics with the error, like `unwrap`"
    why: "That's what it replaces. It runs your code instead of panicking."
  - text: "Returns a default `Config`"
    why: "That would be `unwrap_or_default`, and `Config` has no `Default`."
explain: "For an `Ok`, it returns the value inside, like `unwrap`."
```

```quiz
id: exit-type
question: "The closure must return a `Config`, and its last line is `process::exit(1);`. Why does it compile?"
options:
  - text: "`process::exit` returns `!`: it never returns, so any type is fine"
    correct: true
  - text: "`unwrap_or_else` ignores what the closure returns"
    why: "It returns it, in place of the `Ok` value: it must be a `Config`."
  - text: "`exit` returns a `Config`"
    why: "Its signature is `pub fn exit(code: i32) -> !`."
explain: "The never type, `!`, coerces to any type, as `panic!` does."
```

```quiz
id: ignored-result
question: "`run(config);` drops the `Result`, and `nothere.txt` is missing. What does the program do?"
options:
  - text: "Prints the first two lines, nothing about the file, and exits with status 0"
    correct: true
  - text: "Panics, as `expect` did"
    why: "`?` returned the error instead of panicking. `main` dropped it."
  - text: "Doesn't compile: an unused `Result` is an error"
    why: "It's a warning, `unused_must_use`, and the program builds."
explain: "The error was lost, and a script reading the status would think it worked. That's what the warning was about."
```

```quiz
id: box-dyn-error
question: "What does `Box<dyn Error>` in `run`'s return type allow?"
options:
  - text: "Any error type that implements `Error`, so `?` can return an `io::Error` and, later, other kinds"
    correct: true
  - text: "Only `io::Error`, boxed"
    why: "`dyn Error` is any type that implements the trait; nothing names `io::Error`."
  - text: "Errors that are strings"
    why: "A string can become one, through `From`, but so can any `Error` type."
explain: "`?` converts the error with `From`, and std converts any `Error` type into a `Box<dyn Error>`."
```

```quiz
id: crate-name
question: "`src/main.rs` imports the library's `search` with which path?"
options:
  - text: "`use minigrep::search;`"
    correct: true
  - text: "`use crate::search;`"
    why: "`crate` is the binary crate itself, which has no `search`. The library is another crate."
  - text: "`mod lib; use lib::search;`"
    why: "That would compile `lib.rs` a second time, as a module of the binary. The library is used by its name."
explain: "The library crate takes the package's name, and must make `search` `pub`."
```

```command
id: run-no-args
question: "Run minigrep with no arguments, quietly, and print its exit status after it."
accept: ['cargo run -q; echo $?']
pattern: '^cargo run -q; echo "?(exit status )?\$\?"?$'
placeholder: cargo run -q; …
```

```command
id: build-lib-only
question: "Build only the package's library crate."
accept: [cargo build --lib]
pattern: '^cargo build( -q)? --lib$'
placeholder: cargo build …
```

## Practice

Each task is a step of the refactoring, in `~/lab/minigrep`. If you skipped the last lesson, a task's setup makes the project as the step before leaves it.

```task
id: config-build
title: Config::build
goal: |
  In `~/lab/minigrep`, put the arguments in a `Config` with the fields `query` and `file_path`, made by `Config::build(&args)`, which returns `Result<Config, &'static str>`: `Err("not enough arguments")` when there are fewer than two arguments. `main` prints `Problem parsing arguments: ` and the error, and exits with status 1, as in Listing 12-10. With two arguments, minigrep does what it did.
hints:
  - "`args.len()` counts the program's path too: two arguments make 3."
  - "`args[1].clone()` gives `Config` a `String` of its own."
  - "`unwrap_or_else(|err| { …; process::exit(1); })` gets the `Config` out, or ends the program."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 2
checks:
  - name: With no arguments, minigrep explains and exits with 1
    run: |
      @include shared/mg.sh
      mg 2>&1; echo "exit status $?"
    expect: |
      Problem parsing arguments: not enough arguments
      exit status 1
  - name: With one argument too
    run: |
      @include shared/mg.sh
      mg frog 2>&1; echo "exit status $?"
    expect: |
      Problem parsing arguments: not enough arguments
      exit status 1
  - name: With two, it prints the poem as before
    run: |
      @include shared/mg.sh
      mg the poem.txt 2>&1 | head -n 4
    expect: |
      Searching for the
      In file poem.txt
      With text:
      I'm nobody! Who are you?
  - name: "`Config::build` returns the Config, or the error"
    run: |
      @include shared/mg.sh
      mgunit <<'RS'
      #[cfg(test)]
      mod zz_grade {
          use super::*;

          #[test]
          fn builds() {
              let args: Vec<String> = ["minigrep", "frog", "poem.txt"].map(String::from).to_vec();
              let built: Result<Config, &'static str> = Config::build(&args);
              let config = built.expect("Config::build returned an Err for two arguments");
              assert_eq!(config.query, "frog");
              assert_eq!(config.file_path, "poem.txt");
              assert_eq!(Config::build(&args[..2]).err(), Some("not enough arguments"));
              assert_eq!(Config::build(&args[..1]).err(), Some("not enough arguments"));
          }
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::process;

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          println!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      println!("Searching for {}", config.query);
      println!("In file {}", config.file_path);

      let contents =
          fs::read_to_string(config.file_path).expect("Should have been able to read the file");

      println!("With text:\n{contents}");
  }

  struct Config {
      query: String,
      file_path: String,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          Ok(Config { query, file_path })
      }
  }
  RS
  cargo run -q; echo "exit status $?"
```

```task
id: run-returns-result
title: run returns a Result
goal: |
  In `~/lab/minigrep`, move the reading and printing of the file into `fn run(config: Config) -> Result<(), Box<dyn Error>>`, with `?` instead of `expect`. `main` keeps the two `println!`s and calls `run`; when it returns an error, `main` prints `Application error: ` and the error, and exits with status 1, as the Book does with `if let`.
hints:
  - "`use std::error::Error;` brings in the trait for `Box<dyn Error>`."
  - "`Ok(())` at the end of `run` is its success."
  - "An `Err` `main` doesn't look at leaves the exit status 0: try a file that doesn't exist."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 3
checks:
  - name: A missing file is an application error, with status 1
    run: |
      @include shared/mg.sh
      mg the nothere.txt 2>&1; echo "exit status $?"
    expect: |
      Searching for the
      In file nothere.txt
      Application error: No such file or directory (os error 2)
      exit status 1
  - name: A directory is one too
    run: |
      @include shared/mg.sh
      mg the src 2>&1; echo "exit status $?"
    expect: |
      Searching for the
      In file src
      Application error: Is a directory (os error 21)
      exit status 1
  - name: "`run` returns the error, and Ok for a file that's there"
    run: |
      @include shared/mg.sh
      mgunit <<'RS'
      #[cfg(test)]
      mod zz_grade {
          use super::*;

          fn config(file: &str) -> Config {
              let args: Vec<String> = ["minigrep", "the", file].map(String::from).to_vec();
              Config::build(&args).unwrap()
          }

          #[test]
          fn returns_errors() {
              let result: Result<(), Box<dyn std::error::Error>> = run(config("nothere.txt"));
              let error = result.expect_err("run returned Ok for a file that doesn't exist");
              assert_eq!(error.to_string(), "No such file or directory (os error 2)");
              assert!(run(config("poem.txt")).is_ok(), "run returned an Err for poem.txt");
          }
      }
      RS
    expect: ok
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

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          println!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      println!("Searching for {}", config.query);
      println!("In file {}", config.file_path);

      if let Err(e) = run(config) {
          println!("Application error: {e}");
          process::exit(1);
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      println!("With text:\n{contents}");

      Ok(())
  }

  struct Config {
      query: String,
      file_path: String,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          Ok(Config { query, file_path })
      }
  }
  RS
  cargo run -q -- the nothere.txt; echo "exit status $?"
```

```task
id: library-crate
title: A library crate
goal: |
  In `~/lab/minigrep`, add `src/lib.rs` with Listing 12-13's `search`, public, with `unimplemented!()` for a body. Make `run` print each line `search(&config.query, &contents)` returns, with `use minigrep::search;` in `main.rs`, and remove the two `println!`s from `main`, as in Listing 12-14.
hints:
  - "The signature is `pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str>`."
  - "`for line in search(…) { println!(\"{line}\"); }` prints the lines."
  - "Two `unused variable` warnings are expected: the body comes in the next lesson. Running it panics with `not implemented`."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 4
checks:
  - name: The library has `search`, with the Book's signature
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::search;

      #[test]
      fn signature() {
          let f: for<'a> fn(&str, &'a str) -> Vec<&'a str> = search;
          let _ = f;
      }
      RS
    expect: ok
  - name: Running it prints nothing, and panics in the library's search
    run: |
      @include shared/mg.sh
      mg frog poem.txt 2>&1 >/dev/null | grep -o 'panicked at src/lib.rs' | head -n 1
      mg frog poem.txt 2>/dev/null; echo "exit status $?"
    expect: |
      panicked at src/lib.rs
      exit status 101
  - name: Arguments are still checked
    run: |
      @include shared/mg.sh
      mg 2>&1; echo "exit status $?"
    expect: |
      Problem parsing arguments: not enough arguments
      exit status 1
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      unimplemented!();
  }
  RS
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::search;

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          println!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          println!("Application error: {e}");
          process::exit(1);
      }
  }

  struct Config {
      query: String,
      file_path: String,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          Ok(Config { query, file_path })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      for line in search(&config.query, &contents) {
          println!("{line}");
      }

      Ok(())
  }
  RS
  cargo run -q -- frog poem.txt
```
