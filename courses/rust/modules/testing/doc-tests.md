---
id: doc-tests
title: "Doc tests"
summary: "An example in a doc comment is a test: `cargo test` hands it to rustdoc, which compiles it as a program of its own and runs it, so an example that has gone out of date fails. This lesson writes examples, reads a doc test's name and failure, and sees what rustdoc adds before compiling one: `extern crate`, and a `main` around the code. It hides setup lines with `#`, makes `?` work in an example, and marks examples that mustn't compile, must panic, or mustn't run, and blocks that aren't Rust. It runs into the limit of a doc test, the library's public items, and tests a README's examples without putting the README in the documentation."
minutes: 45
objectives:
  - "Write examples in doc comments that `cargo test` runs, and read a doc test's name and failure"
  - "Hide setup lines with `#`, and use `?` in an example"
  - "Mark examples with `compile_fail`, `should_panic` and `no_run`, and blocks that aren't Rust with `text`"
  - "Say what a doc test can call: the library's public items"
  - "Test a README's examples with `include_str!` and `#[cfg(doctest)]`"
sources:
  - title: The rustdoc book, Documentation tests
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
  - title: The Cargo Book, Cargo Targets
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
resources:
  - title: The rustdoc book, Documentation tests, Attributes
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html#attributes
    kind: reference
    note: "Every mark a doc test's fence can have: `ignore`, `should_panic`, `no_run`, `compile_fail`, the editions, `standalone_crate`, the `ignore-` targets and `test_harness`."
---

## Examples that are tests

The rustdoc book: "rustdoc supports executing your documentation examples as tests. This makes sure that examples within your documentation are up to date and working." `cargo test` runs them. The Cargo Book: "Documentation tests are also run by default, which is handled by rustdoc. It extracts code samples from documentation comments of the library target, and then executes them." A library, `my_crate`, with an example:

```console runnable
$ cat src/lib.rs
/// Adds one to the number given.
///
/// # Examples
///
/// ```
/// let arg = 5;
/// let answer = my_crate::add_one(arg);
///
/// assert_eq!(6, answer);
/// ```
pub fn add_one(x: i32) -> i32 {
    x + 1
}
$ cargo test
   Compiling my_crate v0.1.0 (/home/learner/lab/my_crate)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.02s
     Running unittests src/lib.rs (target/debug/deps/my_crate-a5ea3595471a20a9)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests my_crate

running 1 test
test src/lib.rs - add_one (line 5) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.14s; merged doctests compilation took 0.14s
```

- The example is the fenced block in `add_one`'s doc comment, under the heading `# Examples`. The fence has no language, and rustdoc takes it as Rust: "by default, if no language is set for the block code, rustdoc assumes it is Rust code."
- `Running unittests src/lib.rs` ran 0 tests: there's no `#[test]` function. `Doc-tests my_crate` ran one, `src/lib.rs - add_one (line 5)`: the file, the item whose doc comment has the example, and the line of the fence that opens it.
- The example calls `my_crate::add_one`, as any other crate would: it's compiled as a program of its own, linked to the library.
- `all doctests ran in 0.11s; merged doctests compilation took 0.11s`. The package is in the 2024 edition, where "compatible doctests are merged as one before being run. We combine doctests for performance reasons: the slowest part of doctests is to compile them." One program is compiled for all the examples, and "Whether doctests are merged or not, they are run in their own process."

## An example that fails

The rustdoc book: "Like regular unit tests, regular doctests are considered to “pass” if they compile and run without panicking." So an example shows a result with `assert_eq!`, and "if the computation ever returns something different, the code panics and the doctest fails." Line 9 of `src/lib.rs` changed, so the example expects 7:

```console runnable
$ sed -n '9p' src/lib.rs
/// assert_eq!(7, answer);
$ cargo test --doc
   Compiling my_crate v0.1.0 (/home/learner/lab/my_crate)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.01s
   Doc-tests my_crate

running 1 test
test src/lib.rs - add_one (line 5) ... FAILED

failures:

---- src/lib.rs - add_one (line 5) stdout ----
Test executable failed (exit status: 101).

stderr:

thread 'main' (170793) panicked at /tmp/rustdoctestNxzHXt/doctest_bundle_2024.rs:9:1:
assertion `left == right` failed
  left: 7
 right: 6
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace



failures:
    src/lib.rs - add_one (line 5)

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.12s; merged doctests compilation took 0.12s
error: doctest failed, to rerun pass `--doc`
```

- `Test executable failed (exit status: 101).` The example's process exited with 101, the status of a panic. What it printed is under `stderr:`.
- `panicked at /tmp/rustdoctestcrla9F/doctest_bundle_2024.rs:9:1` is a place in the file rustdoc wrote, in a temporary folder, with the merged examples. The test's name says where the example is in your code: `src/lib.rs`, line 5.
- `left: 7` is the first argument of `assert_eq!`, the 7 written in the example, and `right: 6` is what `add_one` returned.
- `error: doctest failed, to rerun pass `--doc``. `cargo test --doc` runs only the doc tests.

## What rustdoc adds to an example

The example has no `main`, and a program needs one. The rustdoc book: "Forcing you to write main for every example, no matter how small, adds friction and clutters the output. So rustdoc processes your examples slightly before running them." Of the steps it lists:

- "Some common allow attributes are inserted, including unused_variables, unused_assignments, unused_mut, unused_attributes, and dead_code. Small examples often trigger these lints."
- "If the example does not contain extern crate, and #![doc(test(no_crate_inject))] was not specified, then extern crate <mycrate>; is inserted". That's how `my_crate::add_one` is found.
- "Finally, if the example does not contain fn main, the remainder of the text is wrapped in fn main() { your_code }."

An error inside the example shows the wrapping, in the section on `?` below.

## Hidden lines

An example can need lines that don't help the reader: a `use`, a variable set up for it. The rustdoc book: "you can add lines that start with # , and they will be hidden from the output, but will be used when compiling your code." `add_one`'s example, with a `use` that the reader doesn't see:

```console runnable
$ cat src/lib.rs
/// Adds one to the number given.
///
/// # Examples
///
/// ```
/// # use my_crate::add_one;
/// let answer = add_one(5);
/// assert_eq!(answer, 6);
/// ```
pub fn add_one(x: i32) -> i32 {
    x + 1
}
$ cargo test -q --doc

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.11s; merged doctests compilation took 0.11s
$ grep -c 'use my_crate::add_one' target/doc/my_crate/fn.add_one.html
0
$ grep -c 'answer = add_one' target/doc/my_crate/fn.add_one.html
1
```

- `/// # use my_crate::add_one;` starts with `#` and a space. The example calls `add_one(5)`, and compiles: `1 passed`.
- After `cargo doc`, the page of `add_one` has no line with `use my_crate::add_one`: `grep -c` counted 0. The line after it, `let answer = add_one(5);`, is on the page: 1.
- "The #-hiding of lines can be prevented by using two consecutive hashes ##." That's for a line whose code starts with `# `, such as a line of a string. `#[derive(Debug)]` starts with `#[`, not `# `, and isn't hidden.

The book uses hidden lines to explain a program a few lines at a time: "By repeating all parts of the example, you can ensure that your example still compiles, while only showing the parts that are relevant to that part of your explanation."

## `?` in an example

A reader writes `?` where an error can happen, so an example should too. The rustdoc book: "The problem is that ? returns a Result<T, E> and test functions don’t return anything". `add_one_to` reads a number from text:

```console runnable
$ cat src/lib.rs
use std::num::ParseIntError;

/// Adds one to the number in `text`.
///
/// # Examples
///
/// ```
/// let answer = my_crate::add_one_to("41")?;
/// assert_eq!(answer, 42);
/// ```
pub fn add_one_to(text: &str) -> Result<i32, ParseIntError> {
    Ok(text.trim().parse::<i32>()? + 1)
}
$ cargo test -q --doc

running 1 test
src/lib.rs - add_one_to (line 7) --- FAILED

failures:

---- src/lib.rs - add_one_to (line 7) stdout ----
error[E0277]: the `?` operator can only be used in a function that returns `Result` or `Option` (or another type that implements `FromResidual`)
  --> src/lib.rs:9:40
   |
 8 | fn main() { #[allow(non_snake_case)] fn _doctest_main_src_lib_rs_7_0() {
   |                                      --------------------------------- this function should return `Result` or `Option` to accept `?`
 9 | let answer = my_crate::add_one_to("41")?;
   |                                        ^ cannot use the `?` operator in a function that returns `()`
   |
help: consider adding return type
   |
 8 ~ fn main() { #[allow(non_snake_case)] fn _doctest_main_src_lib_rs_7_0() -> Result<(), Box<dyn std::error::Error>> {
 9 | let answer = my_crate::add_one_to("41")?;
10 | assert_eq!(answer, 42);
11 +     Ok(())
   |

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0277`.
Couldn't compile the test.

failures:
    src/lib.rs - add_one_to (line 7)

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

all doctests ran in 0.03s; merged doctests compilation took 0.01s
error: doctest failed, to rerun pass `--doc`
```

- E0277, "the `?` operator can only be used in a function that returns `Result` or `Option`".
- Line 8 of the error shows what rustdoc compiled: `fn main() { #[allow(non_snake_case)] fn _doctest_main_src_lib_rs_7_0() {`. The example went into a function named after its file and line, inside `main`, and that function returns `()`.
- The help adds a return type and `Ok(())` to that function. The example can't change the function, but it can end in a value that tells rustdoc to write one.

The rustdoc book: "As of version 1.34.0, one can also omit the fn main(), but you will have to disambiguate the error type". With a hidden last line:

```console runnable
$ sed -n '5,11p' src/lib.rs
/// # Examples
///
/// ```
/// let answer = my_crate::add_one_to("41")?;
/// assert_eq!(answer, 42);
/// # Ok::<(), std::num::ParseIntError>(())
/// ```
$ cargo test -q --doc

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.11s; merged doctests compilation took 0.11s
```

- `# Ok::<(), std::num::ParseIntError>(())` is the hidden line. The reader sees the two lines they'd write in a function that returns a `Result`.
- The type has to be written out: "This is an unfortunate consequence of the ? operator adding an implicit conversion, so type inference fails because the type is not unique." `?` converts the error with `From`, so the error type of the `Result` could be any type that `ParseIntError` converts into.
- "you must write the (()) in one sequence without intermediate whitespace so that rustdoc understands you want an implicit Result-returning function."

The other way is a `main` of your own, hidden: `# fn main() -> Result<(), ParseIntError> {` as the first line, and `# Ok(())` and `# }` as the last two. Rustdoc doesn't wrap an example that has `fn main`.

## Examples that aren't plain programs

Some examples shouldn't run, or should fail. The rustdoc book: "Code blocks can be annotated with attributes that tell rustdoc how to build and interpret the test. They follow the code fence in the opening line." A library with four, one of each:

```console runnable
$ cat src/lib.rs
/// A port number, from 1 to 65535.
///
/// The number is private, so a `Port` is made with `new`:
///
/// ```compile_fail
/// let port = my_crate::Port(0);
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Port(u16);

impl Port {
    /// The port `number`.
    ///
    /// # Panics
    ///
    /// If `number` is 0.
    ///
    /// ```should_panic
    /// my_crate::Port::new(0);
    /// ```
    pub fn new(number: u16) -> Port {
        assert!(number != 0, "port 0 isn't a port");
        Port(number)
    }
}

/// Serves on `port` until the program is stopped.
///
/// ```no_run
/// my_crate::serve(my_crate::Port::new(8080));
/// ```
pub fn serve(port: Port) -> ! {
    let _ = port;
    loop {
        std::thread::park();
    }
}

/// How the configuration file looks:
///
/// ```ignore
/// port = 8080
/// ```
pub fn load_config() {}
$ cargo test --doc
   Compiling my_crate v0.1.0 (/home/learner/lab/my_crate)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.01s
   Doc-tests my_crate

running 3 tests
test src/lib.rs - load_config (line 41) ... ignored
test src/lib.rs - serve (line 29) - compile ... ok
test src/lib.rs - Port::new (line 18) - should panic ... ok

test result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
test src/lib.rs - Port (line 5) - compile fail ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

all doctests ran in 0.12s; merged doctests compilation took 0.11s
$ cargo test -q --doc -- --list
src/lib.rs - Port::new (line 18): test
src/lib.rs - load_config (line 41): test
src/lib.rs - serve (line 29): test
src/lib.rs - Port (line 5): test
```

- `compile_fail`, on `Port(0)`: "compile_fail tells rustdoc that the compilation should fail. If it compiles, then the test will fail." The number in `Port` is private, so another crate can't make a `Port` without `new`. The test's name ends in `- compile fail`.
- `should_panic`, on `Port::new(0)`: "should_panic tells rustdoc that the code should compile correctly but panic during execution. If the code doesn't panic, the test will fail." `- should panic`.
- `no_run`, on `serve`, which never returns: "The no_run attribute will compile your code but not run it." `- compile`: it was compiled, and nothing more.
- `ignore`, on the configuration file: "The ignore attribute tells rustdoc to ignore your code." `ignored`, and not compiled.
- The compile_fail example ran in a group of its own, `running 1 test`. An example that must not compile can't be compiled into the merged program with the others.
- `--list` lists all four as `test`, the ignored one too.

A compile_fail example that compiles:

```console runnable
$ sed -n '3,7p' src/lib.rs
/// The number is private, so a `Port` is made with `new`:
///
/// ```compile_fail
/// let port = my_crate::Port::new(80);
/// ```
$ cargo test -q --doc

running 3 tests
i..
test result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
src/lib.rs - Port (line 5) --- FAILED

failures:

---- src/lib.rs - Port (line 5) stdout ----
Test compiled successfully, but it's marked `compile_fail`.

failures:
    src/lib.rs - Port (line 5)

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.05s

all doctests ran in 0.15s; merged doctests compilation took 0.10s
error: doctest failed, to rerun pass `--doc`
```

- The example makes a `Port` with `new`, which compiles. `Test compiled successfully, but it's marked `compile_fail`.`
- Rustdoc only checks that the example fails to compile, not why. A typo in it would fail too, and pass the test. The rustdoc book has a warning about these: "code failing with the current Rust release may work in a future release, as new features are added!"

Without `no_run`, `serve`'s example runs `serve`:

```console runnable
$ cat src/lib.rs
/// Serves on `port` until the program is stopped.
///
/// ```
/// my_crate::serve(8080);
/// ```
pub fn serve(port: u16) -> ! {
    let _ = port;
    loop {
        std::thread::park();
    }
}
$ timeout 70 cargo test --doc; echo "exit status: $?"
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
   Doc-tests my_crate

running 1 test
test src/lib.rs - serve (line 3) has been running for over 60 seconds
exit status: 124
```

- The test doesn't end: `serve` loops for ever. The test program says so after a minute, `has been running for over 60 seconds`, and goes on waiting.
- `timeout 70` stopped `cargo test` after 70 seconds, and exited with 124, its status for a command it stopped. In a terminal, Ctrl+C stops it.
- The rustdoc book's use for `no_run`: "examples such as “Here’s how to retrieve a web page,” which you would want to ensure compiles, but might be run in a test environment that has no network access."

`ignore` is the bluntest: "Do note that this is almost never what you want as it’s the most generic. Instead, consider annotating it with text if it’s not code or using #s to get a working example that only shows the part you care about." The configuration file isn't Rust, so it gets a language, `text`:

```console runnable
$ cat src/lib.rs
/// How the configuration file looks:
///
/// ```text
/// port = 8080
/// ```
pub fn load_config() {}
$ cargo test -q --doc -- --list
$ cargo test --doc
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
   Doc-tests my_crate

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `--list` printed nothing, and `running 0 tests`: a block that isn't Rust isn't a test at all, and rustdoc shows it as text.
- With `ignore`, the block was a test that's skipped every time, and would have shown as Rust code.

## Doc tests see the public items

An example is compiled as another crate, so it reaches what another crate can. A private function with an example:

```console runnable
$ cat src/lib.rs
/// Adds two to the number given.
///
/// ```
/// assert_eq!(my_crate::add_two(2), 4);
/// ```
pub fn add_two(x: i32) -> i32 {
    add(x, 2)
}

/// Adds two numbers.
///
/// ```
/// assert_eq!(my_crate::add(2, 3), 5);
/// ```
fn add(left: i32, right: i32) -> i32 {
    left + right
}
$ cargo test -q --doc

running 2 tests
src/lib.rs - add (line 12) --- FAILED
.
failures:

---- src/lib.rs - add (line 12) stdout ----
error[E0603]: function `add` is private
  --> src/lib.rs:14:22
   |
14 | assert_eq!(my_crate::add(2, 3), 5);
   |                      ^^^ private function
   |
note: the function `add` is defined here
  --> src/lib.rs:15:1
   |
15 | fn add(left: i32, right: i32) -> i32 {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0603`.
Couldn't compile the test.

failures:
    src/lib.rs - add (line 12)

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.08s

all doctests ran in 0.10s; merged doctests compilation took 0.02s
error: doctest failed, to rerun pass `--doc`
```

- `add_two`'s example passed: the `.` after the failure.
- `add`'s example didn't compile: E0603, `function `add` is private`. Rustdoc collected the example, private item or not, and the example couldn't call it.
- The rustdoc book: "Note that they will still link against only the public items of your crate; if you need to test private items, you need to write a unit test."

## Running the doc tests alone

A library with a unit test and an example:

```console runnable
$ cat src/lib.rs
/// Adds one to the number given.
///
/// ```
/// assert_eq!(my_crate::add_one(5), 6);
/// ```
pub fn add_one(x: i32) -> i32 {
    x + 1
}

#[cfg(test)]
mod tests {
    #[test]
    fn adds_one() {
        assert_eq!(super::add_one(1), 2);
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q --doc

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.11s; merged doctests compilation took 0.11s
$ cargo test -q --doc add_one

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.11s; merged doctests compilation took 0.11s
```

- `cargo test --lib` ran the unit test, and no `Doc-tests`.
- `cargo test --doc` ran the example. The Cargo Book: `--doc` is "Test only the library’s documentation. This cannot be mixed with other target options."
- A filter works on doc tests' names: `add_one` is in `src/lib.rs - add_one (line 3)`.
- Doc tests are the library's: Cargo extracts code samples "from documentation comments of the library target", so an example in `src/main.rs` isn't run. A library can turn them off: "Doc tests for libraries may be disabled by setting doctest = false for the library in the manifest."

## Testing a README

A README has examples too, and nothing tests them. The rustdoc book: "Another possible use of #[cfg(doctest)] is to test doctests that are included in your README file without including it in your main documentation." A README with two blocks:

````console runnable
$ cat src/lib.rs
/// Adds one to the number given.
///
/// ```
/// assert_eq!(my_crate::add_one(5), 6);
/// ```
pub fn add_one(x: i32) -> i32 {
    x + 1
}

#[doc = include_str!("../README.md")]
#[cfg(doctest)]
pub struct ReadmeDoctests;
$ cat README.md
# my_crate

Adds one. Add it to a package:

```
cargo add my_crate
```

Then:

```rust
assert_eq!(my_crate::add_one(41), 42);
```
$ cargo test -q --doc

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
src/../README.md - ReadmeDoctests (line 5) --- FAILED

failures:

---- src/../README.md - ReadmeDoctests (line 5) stdout ----
error: expected one of `!` or `::`, found `add`
 --> src/../README.md:6:7
  |
6 | cargo add my_crate
  |       ^^^ expected one of `!` or `::`

error: aborting due to 1 previous error

Couldn't compile the test.

failures:
    src/../README.md - ReadmeDoctests (line 5)

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.12s; merged doctests compilation took 0.11s
error: doctest failed, to rerun pass `--doc`
````

- `include_str!("../README.md")` is the text of `README.md`, read when the crate is compiled. The path is from `src/lib.rs`, the file it's in.
- `#[doc = …]` makes that text the doc comment of `ReadmeDoctests`, as `///` lines would. Its blocks are examples now.
- `#[cfg(doctest)]` keeps the struct out of everything but the doc tests: "When compiling a crate for use in doctests (with --test option), rustdoc will set #[cfg(doctest)]."
- `src/../README.md - ReadmeDoctests (line 5)`, the block with `cargo add my_crate`, failed to compile: `expected one of `!` or `::`, found `add``. It has no language, so it's Rust to rustdoc.

The command gets a language, `sh`:

````console runnable
$ sed -n '5,7p' README.md
```sh
cargo add my_crate
```
$ cargo test --doc
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
   Doc-tests my_crate

running 2 tests
test src/lib.rs - add_one (line 3) ... ok
test src/../README.md - ReadmeDoctests (line 11) ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.11s; merged doctests compilation took 0.11s
$ ls target/doc/my_crate
all.html
fn.add_one.html
index.html
sidebar-items.js
````

- `README.md - ReadmeDoctests (line 11)` is the Rust example, and passed. The shell block isn't a test any more.
- The Rust example's fence says `rust`, which rustdoc doesn't need. The rustdoc book: "You can of course add rust explicitly (like rust,ignore) if the Markdown is also consumed by other tools (e.g., if it’s contained inside of a README.md that’s included via include_str)." A site that shows the README needs `rust` to highlight it as Rust.
- `cargo doc` wrote no page for `ReadmeDoctests`: there's no `struct.ReadmeDoctests.html`. It builds without `cfg(doctest)`, so the struct isn't there.

## Check yourself

```quiz
id: fence-language
question: "A doc comment has a fenced block with no language after the backticks. What does `cargo test` do with it?"
options:
  - text: "Compiles and runs it as a Rust example"
    correct: true
  - text: "Nothing: only a block marked `rust` is a test"
    why: "\"if no language is set for the block code, rustdoc assumes it is Rust code.\" The README's `cargo add` block was one, and failed to compile."
  - text: "Shows it as plain text in the documentation"
    why: "A block needs a language that isn't Rust, such as `text`, to be plain text."
explain: "Give a block that isn't Rust its language: `text`, `sh`, `toml`."
```

```quiz
id: doc-test-name
question: "A doc test is named `src/lib.rs - Parser::parse (line 42)`. What's at line 42?"
options:
  - text: "The fence that opens the example, in the doc comment of `Parser::parse`"
    correct: true
  - text: "The line of the example that failed"
    why: "The name is the same whether the test passes or fails. A panic's place is in rustdoc's merged file, `doctest_bundle_2024.rs`."
  - text: "The line where `fn parse` starts"
    why: "The example is above it, in the doc comment. `add_one (line 5)` was the fence, and `pub fn add_one` was line 11."
explain: "The file, the item the doc comment belongs to, and the line of the example's opening fence."
```

```quiz
id: hidden-line
question: "What does `/// # use my_crate::Config;` do in an example?"
options:
  - text: "It's compiled with the example, and not shown in the documentation"
    correct: true
  - text: "It's a comment: rustdoc leaves it out of the test"
    why: "Hidden lines \"will be used when compiling your code\". The example called `add_one` through the hidden `use`."
  - text: "It's shown as a heading, like `# Examples`"
    why: "Inside a code block, a line that starts with `# ` is a hidden line, not a heading."
explain: "Use it for lines the example needs and the reader doesn't: a `use`, setup, the `Ok` at the end."
```

```quiz
id: question-ok
question: "Why does an example end in `# Ok::<(), ParseIntError>(())`, and not `# Ok(())`?"
options:
  - text: "`?` converts the error, so the error type of the `Result` can't be inferred"
    correct: true
  - text: "`Ok(())` isn't valid Rust outside a function"
    why: "It's an expression like any other. Rustdoc puts the example in a function, and the last expression is what it returns."
  - text: "Rustdoc only reads the `::<>` form, for no reason in the language"
    why: "The reason is type inference: \"type inference fails because the type is not unique.\""
explain: "\"This is an unfortunate consequence of the ? operator adding an implicit conversion\". With the type written, rustdoc's wrapper returns that `Result`."
```

```quiz
id: no-run-or-ignore
question: "An example starts a server that runs until it's stopped. Which mark keeps it checked, without hanging the tests?"
options:
  - text: "`no_run`: it's compiled, and not run"
    correct: true
  - text: "`ignore`: it's skipped"
    why: "An ignored example isn't compiled, so it can go out of date without a test failing. `no_run` still checks that it compiles."
  - text: "`should_panic`: the test ends when it panics"
    why: "A server that runs for ever doesn't panic. The test would hang, as `serve`'s did: `has been running for over 60 seconds`."
explain: "`- compile ... ok` is a `no_run` test that passed."
```

```quiz
id: compile-fail-compiles
question: "An example marked `compile_fail` compiles. What does `cargo test --doc` say?"
options:
  - text: "The test fails: `Test compiled successfully, but it's marked `compile_fail``"
    correct: true
  - text: "The test passes, with a warning"
    why: "\"If it compiles, then the test will fail.\" It's a failure like any other, and `cargo test` exits with an error."
  - text: "The example runs, as if it had no mark"
    why: "A `compile_fail` example is never run. The test is whether it compiles."
explain: "A `compile_fail` example shows what the library doesn't allow, and fails as soon as the library allows it."
```

```quiz
id: private-doc-test
question: "An example in the doc comment of a private function calls it. What happens?"
options:
  - text: "The test fails to compile: E0603, the function is private"
    correct: true
  - text: "It passes: the example is in the same file as the function"
    why: "The example is compiled as a crate of its own, linked to the library: \"they will still link against only the public items of your crate\"."
  - text: "Rustdoc skips examples of private items"
    why: "It collected `add`'s example, and ran it: `src/lib.rs - add (line 12) --- FAILED`."
explain: "To test a private function, write a unit test in the module."
```

```quiz
id: text-or-ignore
question: "A doc comment shows a configuration file in a fenced block. How should the fence be marked?"
options:
  - text: "With its language, `text`: it isn't a test, and isn't shown as Rust"
    correct: true
  - text: "With `ignore`"
    why: "An ignored block is still a test, skipped every time, and shown as Rust. \"consider annotating it with text if it’s not code\"."
  - text: "With nothing: rustdoc sees it isn't Rust"
    why: "A block with no language is Rust to rustdoc, and fails to compile."
explain: "`--list` printed nothing for the `text` block: it isn't a test."
```

```quiz
id: readme-cfg-doctest
question: "Why is `ReadmeDoctests` under `#[cfg(doctest)]`?"
options:
  - text: "So it exists only when rustdoc collects doc tests, and `cargo doc` leaves it out"
    correct: true
  - text: "So that `include_str!` can find README.md"
    why: "`include_str!` finds the file by its path from `src/lib.rs`, with or without the `cfg`."
  - text: "So that its examples run before the others"
    why: "`cfg(doctest)` doesn't order tests: it decides whether the struct exists."
explain: "\"rustdoc will set #[cfg(doctest)]\" when it compiles the crate for doc tests. Without it, the struct and the README would be in the documentation."
```

```command
id: only-doc-tests
question: "Run only the library's documentation tests."
accept: [cargo test --doc]
pattern: '^cargo test( -q)? --doc$'
placeholder: cargo test …
```

```command
id: list-doc-tests
question: "List the documentation tests without running them."
accept: [cargo test --doc -- --list]
pattern: '^cargo test( -q)? --doc -- --list$'
placeholder: cargo test …
```
## Practice

```task
id: doc-examples
title: Examples that test the code
goal: |
  `~/lab/crates/thermo` converts temperatures between Celsius and Fahrenheit, names them, and reads them from text. Its four public functions are documented, without examples. Don't change the code. Give each of `to_fahrenheit`, `to_celsius`, `describe` and `parse` an `# Examples` section with an example that `cargo test --doc` runs. The examples pass, and fail if any of these bugs were in the code:

  - `to_fahrenheit` leaves out the 32: 100 °C is 180 °F
  - `to_celsius` takes the 32 away last, after multiplying
  - `describe` calls 0 °C `cold`, not `freezing`
  - `describe` calls 25 °C `mild`, not `hot`
  - `parse` doesn't convert Fahrenheit: `parse("212F")` is `Ok(212.0)`
  - `parse` gives `BadNumber` for a text without a unit

  `parse`'s example reads a temperature with `?`, as a reader would write it: the lines that make `?` work are hidden.
hints:
  - "An example is a code block in the doc comment, after a `/// # Examples` heading. It calls the functions as another crate would: `thermo::to_fahrenheit(100.0)`, or after `use thermo::describe;`."
  - "100 °C is 212 °F, and 212 °F is 100 °C: with these numbers, the floating-point answers are exact, so `assert_eq!` can compare them."
  - "`?` needs a function that returns a `Result`. Rustdoc makes one when the example ends in `# Ok::<(), ParseError>(())`, a hidden line."
folder: /home/learner/lab/crates/thermo
setup: |
  @include shared/doc-tests.sh
checks:
  - name: the examples pass
    run: |
      cd /home/learner/lab/crates/thermo || exit 1
      if out=$(cargo test --offline -q --doc 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: each public function has an example
    run: |
      cd /home/learner/lab/crates/thermo || exit 1
      list=$(cargo test --offline -q --doc -- --list 2>/dev/null)
      missing=""
      for f in to_fahrenheit to_celsius describe parse; do
        printf '%s\n' "$list" | grep -q -E "^src/lib\.rs - $f \(line [0-9]+\): test$" || missing="$missing $f"
      done
      if [ -z "$missing" ]; then echo ok; else echo "These functions have no example that cargo test --doc runs:$missing"; fi
    expect: ok
  - name: parse's example uses ?, with the lines that make it work hidden
    run: |
      cd /home/learner/lab/crates/thermo || exit 1
      docs=$(awk '/^ *\/\/\//{d = d $0 "\n"; next} /^pub fn parse\(/{printf "%s", d; exit} {d = ""}' src/lib.rs)
      shown=$(printf '%s\n' "$docs" | grep -v -E '^ *///[[:space:]]*#( |$)')
      if ! printf '%s\n' "$shown" | grep -q ')?'; then echo "No line of parse's example that a reader sees uses ?"
      elif printf '%s\n' "$shown" | grep -q 'fn main'; then echo "A reader sees fn main in parse's example: hide it with # at the start of the line"
      else echo ok; fi
    expect: ok
  - name: the examples catch each bug
    run: |
      cd /home/learner/lab/crates/thermo || exit 1
      w=/var/cache/sy-grade/testing-thermo
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --doc >/dev/null 2>&1; }
      t || { echo "The examples fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "/^ *\/\//!{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The examples pass when $bug"; missed=1; fi
      done <<'BUGS'
      to_fahrenheit leaves out the 32
      s|celsius \* 9.0 / 5.0 + 32.0|celsius * 9.0 / 5.0|
      to_celsius takes the 32 away last
      s|(fahrenheit - 32.0) \* 5.0 / 9.0|fahrenheit * 5.0 / 9.0 - 32.0|
      describe calls 0 °C cold
      s/if celsius <= 0.0 {/if celsius < 0.0 {/
      describe calls 25 °C mild
      s/} else if celsius < 25.0 {/} else if celsius <= 25.0 {/
      parse doesn't convert Fahrenheit
      /\.map(to_celsius)/d
      parse gives BadNumber for a text without a unit
      s/Err(ParseError::NoUnit)/Err(ParseError::BadNumber)/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/thermo
    expect: ok
solution: |
  cd /home/learner/lab/crates/thermo
  cat > src/lib.rs <<'RS'
  //! Temperatures in degrees Celsius and Fahrenheit.

  /// Why a temperature can't be read.
  #[derive(Debug, PartialEq)]
  pub enum ParseError {
      /// The text doesn't end in `C` or `F`.
      NoUnit,
      /// The text before the unit isn't a number.
      BadNumber,
  }

  /// The temperature in degrees Fahrenheit for `celsius` degrees Celsius.
  ///
  /// # Examples
  ///
  /// ```
  /// assert_eq!(thermo::to_fahrenheit(100.0), 212.0);
  /// assert_eq!(thermo::to_fahrenheit(-40.0), -40.0);
  /// ```
  pub fn to_fahrenheit(celsius: f64) -> f64 {
      celsius * 9.0 / 5.0 + 32.0
  }

  /// The temperature in degrees Celsius for `fahrenheit` degrees Fahrenheit.
  ///
  /// # Examples
  ///
  /// ```
  /// assert_eq!(thermo::to_celsius(212.0), 100.0);
  /// ```
  pub fn to_celsius(fahrenheit: f64) -> f64 {
      (fahrenheit - 32.0) * 5.0 / 9.0
  }

  /// A word for `celsius` degrees Celsius: `freezing` at 0 and below, `cold` below 10, `mild` below
  /// 25, and `hot` from 25 up.
  ///
  /// # Examples
  ///
  /// ```
  /// use thermo::describe;
  ///
  /// assert_eq!(describe(0.0), "freezing");
  /// assert_eq!(describe(9.5), "cold");
  /// assert_eq!(describe(24.9), "mild");
  /// assert_eq!(describe(25.0), "hot");
  /// ```
  pub fn describe(celsius: f64) -> &'static str {
      if celsius <= 0.0 {
          "freezing"
      } else if celsius < 10.0 {
          "cold"
      } else if celsius < 25.0 {
          "mild"
      } else {
          "hot"
      }
  }

  /// Reads a temperature written as a number and a unit, `21.5C` or `70F`, and gives it in degrees
  /// Celsius.
  ///
  /// # Errors
  ///
  /// `ParseError::NoUnit` if `text` doesn't end in `C` or `F`, and `ParseError::BadNumber` if the
  /// text before the unit isn't a number.
  ///
  /// # Examples
  ///
  /// ```
  /// use thermo::{ParseError, parse};
  ///
  /// let warm = parse("21.5C")?;
  /// assert_eq!(warm, 21.5);
  /// assert_eq!(parse("212F")?, 100.0);
  /// assert_eq!(parse("21"), Err(ParseError::NoUnit));
  /// # Ok::<(), ParseError>(())
  /// ```
  pub fn parse(text: &str) -> Result<f64, ParseError> {
      let text = text.trim();
      if let Some(number) = text.strip_suffix('C') {
          number.parse().map_err(|_| ParseError::BadNumber)
      } else if let Some(number) = text.strip_suffix('F') {
          number
              .parse()
              .map(to_celsius)
              .map_err(|_| ParseError::BadNumber)
      } else {
          Err(ParseError::NoUnit)
      }
  }
  RS
  cargo test -q --doc
```

```task
id: doc-attributes
title: Examples that aren't plain programs
goal: |
  `~/lab/crates/beacon` prints a beat at an interval until its program is stopped. `cargo test --doc` fails on its four examples, and doesn't finish: none of them is a program that runs and returns. Don't change the code, and don't delete or rewrite an example. Mark each fence so that `cargo test --doc` passes, and each example is still checked for what it shows:

  - `Interval(30)` doesn't compile, because the number is private
  - `Interval::new(0)` panics
  - `run` compiles, and never returns
  - the settings file isn't Rust
hints:
  - "The marks go after the opening fence: `/// ```should_panic`. The lesson's attributes section has each of them."
  - "`cargo test --doc` shows a mark in a test's name: `- compile fail`, `- should panic`, and `- compile` for an example that's compiled but not run."
  - "`ignore` skips an example: it isn't checked at all. A block that isn't Rust gets a language, `text`, and then it isn't a test."
  - "If `cargo test --doc` doesn't finish, press Ctrl+C: `run`'s example is running."
folder: /home/learner/lab/crates/beacon
setup: |
  @include shared/doc-tests.sh
checks:
  - name: the examples pass
    run: |
      cd /home/learner/lab/crates/beacon || exit 1
      out=$(timeout 30 cargo test --offline -q --doc 2>&1); s=$?
      if [ $s = 0 ]; then echo ok
      elif [ $s = 124 ]; then echo "cargo test --doc didn't finish in 30 seconds: an example that never returns is still running"
      else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^Test |^test result' | head -20; fi
    expect: ok
    timeout: 60
  - name: each example is marked for what it shows
    run: |
      cd /home/learner/lab/crates/beacon || exit 1
      out=$(timeout 30 cargo test --offline --doc 2>&1)
      bad=0
      printf '%s\n' "$out" | grep -q -E ' - Interval \(line [0-9]+\) - compile fail \.\.\. ok$' || { echo "Interval's example isn't a compile_fail test that passes"; bad=1; }
      printf '%s\n' "$out" | grep -q -E ' - Interval::new \(line [0-9]+\) - should panic \.\.\. ok$' || { echo "Interval::new's example isn't a should_panic test that passes"; bad=1; }
      printf '%s\n' "$out" | grep -q -E ' - run \(line [0-9]+\) - compile \.\.\. ok$' || { echo "run's example isn't a no_run test that compiles"; bad=1; }
      printf '%s\n' "$out" | grep -q -E ' - Settings \(line [0-9]+\)' && { echo "The settings file is a doc test: it isn't Rust"; bad=1; }
      [ $bad = 0 ] && echo ok
    expect: ok
    timeout: 60
  - name: the examples catch each bug
    run: |
      cd /home/learner/lab/crates/beacon || exit 1
      w=/var/cache/sy-grade/testing-beacon
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target timeout 30 cargo test --offline -q --doc >/dev/null 2>&1; }
      t || { echo "The examples fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "/^ *\/\//!{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The examples pass when $bug"; missed=1; fi
      done <<'BUGS'
      Interval::new takes 0
      s/(1..=3600).contains/(0..=3600).contains/
      the number in Interval is public
      s/pub struct Interval(u64);/pub struct Interval(pub u64);/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/beacon
  cat > src/lib.rs <<'RS'
  //! A beacon: a program that prints a beat at an interval, so that another program can tell it's
  //! running.

  use std::thread;
  use std::time::Duration;

  /// How often a beacon beats: a whole number of seconds from 1 to 3600.
  ///
  /// The number is private, so an `Interval` is made with `Interval::new`, which checks it. This
  /// doesn't compile:
  ///
  /// ```compile_fail
  /// let every = beacon::Interval(30);
  /// ```
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Interval(u64);

  impl Interval {
      /// An interval of `seconds`.
      ///
      /// # Panics
      ///
      /// If `seconds` is 0 or more than 3600:
      ///
      /// ```should_panic
      /// beacon::Interval::new(0);
      /// ```
      pub fn new(seconds: u64) -> Interval {
          assert!(
              (1..=3600).contains(&seconds),
              "an interval is 1 to 3600 seconds, got {seconds}"
          );
          Interval(seconds)
      }
  }

  /// What a beacon reads from its settings file, which looks like this:
  ///
  /// ```text
  /// name = backup
  /// every = 30
  /// ```
  #[derive(Debug)]
  pub struct Settings {
      /// The name printed with each beat.
      pub name: String,
      /// How often to beat.
      pub every: Interval,
  }

  /// Prints `beat` and the name at each interval, and never returns: a beacon runs until its
  /// program is stopped.
  ///
  /// ```no_run
  /// use beacon::{Interval, Settings};
  ///
  /// let settings = Settings {
  ///     name: "backup".to_string(),
  ///     every: Interval::new(30),
  /// };
  /// beacon::run(&settings);
  /// ```
  pub fn run(settings: &Settings) -> ! {
      loop {
          println!("beat {}", settings.name);
          thread::sleep(Duration::from_secs(settings.every.0));
      }
  }
  RS
  cargo test -q --doc
```

```task
id: readme-doctest
title: A README that is tested
goal: |
  `~/lab/crates/shout` has a `README.md` with two Rust examples, and nothing tests them: both are out of date. Make `cargo test --doc` run README.md's examples, without making README.md part of what `cargo doc` writes. Then fix README.md, not the code, until `cargo test --doc` passes. The block with `cargo add` isn't Rust: mark it so that rustdoc doesn't treat it as code.
hints:
  - "`#[doc = include_str!(\"../README.md\")]` makes README.md the doc comment of the item after it. The path is from `src/lib.rs`."
  - "An item under `#[cfg(doctest)]` exists only when rustdoc collects doc tests, so `cargo doc` leaves it out."
  - "A fence with no language is Rust to rustdoc. `sh` makes the `cargo add` block a shell command."
folder: /home/learner/lab/crates/shout
setup: |
  @include shared/doc-tests.sh
checks:
  - name: README.md's two examples are doc tests that pass
    run: |
      cd /home/learner/lab/crates/shout || exit 1
      out=$(cargo test --offline --doc 2>&1); s=$?
      n=$(printf '%s\n' "$out" | grep -c -E '^test .*README\.md - ')
      ok=$(printf '%s\n' "$out" | grep -c -E '^test .*README\.md - .* \.\.\. ok$')
      if [ "$n" = 0 ]; then echo "cargo test --doc runs no example from README.md"
      elif [ "$n" != 2 ]; then echo "README.md has $n doc tests: it has two Rust examples, and the block with cargo add isn't Rust"
      elif [ $s != 0 ] || [ "$ok" != 2 ]; then printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test ' | head -20
      else echo ok; fi
    expect: ok
  - name: README.md isn't in the documentation
    run: |
      cd /home/learner/lab/crates/shout || exit 1
      w=/var/cache/sy-grade/testing-shout
      rm -rf $w/doc && mkdir -p $w/doc
      CARGO_TARGET_DIR=$w/doc cargo doc --offline -q --no-deps 2>/dev/null || { echo "cargo doc fails"; exit 1; }
      if grep -r -q -F 'Makes text loud' $w/doc/doc; then echo "cargo doc writes README.md into the documentation"; else echo ok; fi
    expect: ok
  - name: README.md's examples catch each bug
    run: |
      cd /home/learner/lab/crates/shout || exit 1
      w=/var/cache/sy-grade/testing-shout
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --doc README >/dev/null 2>&1; }
      t || { echo "README.md's examples fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "/^ *\/\//!{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "README.md's examples pass when $bug"; missed=1; fi
      done <<'BUGS'
      shout leaves out the !
      s/format!("{}!", text.to_uppercase())/text.to_uppercase()/
      whisper doesn't lowercase
      s/text.to_lowercase()/text.to_string()/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shout
    expect: ok
solution: |
  cd /home/learner/lab/crates/shout
  cat > src/lib.rs <<'RS'
  //! Loud and quiet text.

  /// `text` in uppercase, with `!` at the end.
  pub fn shout(text: &str) -> String {
      format!("{}!", text.to_uppercase())
  }

  /// `text` in lowercase, with `...` at the end.
  pub fn whisper(text: &str) -> String {
      format!("{}...", text.to_lowercase())
  }

  #[doc = include_str!("../README.md")]
  #[cfg(doctest)]
  pub struct ReadmeDoctests;
  RS
  cat > README.md <<'RS'
  # shout

  Makes text loud, or quiet.

  Add it to a package:

  ```sh
  cargo add shout
  ```

  Shout:

  ```rust
  let loud = shout::shout("hello");
  assert_eq!(loud, "HELLO!");
  ```

  Whisper:

  ```rust
  assert_eq!(shout::whisper("Good Night"), "good night...");
  ```
  RS
  cargo test -q --doc
```
