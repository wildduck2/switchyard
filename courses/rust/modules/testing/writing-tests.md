---
id: writing-tests
title: "Writing tests"
summary: "A test is a function marked `#[test]` that fails by panicking. This lesson reads every line `cargo test` prints for a new library, then makes tests fail on purpose: with `panic!`, with `assert!`, which only says it got `false`, and with `assert_eq!` and `assert_ne!`, which print both values, and need `PartialEq` and `Debug` to do it. It adds messages to assertions, tests that a function panics with `#[should_panic]`, sees one pass for the wrong panic until `expected` names the message, and writes tests that return `Result`, so `?` works in them. And it finds a test that never runs, because it lost its `#[test]`."
minutes: 50
objectives:
  - "Write `#[test]` functions in a `#[cfg(test)]` module and read `cargo test`'s report of passes and failures"
  - "Check values with `assert!`, `assert_eq!` and `assert_ne!`, and add a message that says what went wrong"
  - "Test that code panics with `#[should_panic(expected = …)]`, and say why `expected` matters"
  - "Write tests that return `Result`, and test for an `Err` without `?`"
sources:
  - title: The Rust Programming Language, 11.1 How to Write Tests
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html
  - title: The Rust Reference, Testing attributes
    url: https://doc.rust-lang.org/reference/attributes/testing.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
  - title: The standard library, assert_eq
    url: https://doc.rust-lang.org/std/macro.assert_eq.html
  - title: The standard library, matches
    url: https://doc.rust-lang.org/std/macro.matches.html
  - title: Rust error codes, E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
resources:
  - title: The rustc book, Tests
    url: https://doc.rust-lang.org/rustc/tests/index.html
    kind: guide
    note: "What `rustc --test` builds: a program whose `main` is the libtest harness, which finds every `#[test]` function, runs them on threads, and prints the report. With every option the harness takes."
---

## A test is a function

The Book: "Tests are Rust functions that verify that the non-test code is functioning in the expected manner." `cargo new --lib` makes a library with one test in it:

```console runnable
$ cargo new adder --lib
    Creating library `adder` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_works() {
        let result = add(2, 2);
        assert_eq!(result, 4);
    }
}
```

- `--lib` makes `src/lib.rs` instead of `src/main.rs`: a library, as in [[modules-and-crates]].
- `add` is the library's code. Below it, `mod tests` is the tests module, and `#[cfg(test)]` on it means it's compiled only when testing: `cargo build` leaves it out.
- `use super::*;` brings everything in the parent module into `tests`, so `add` can be called by its name. The Book: "The tests module is a regular module that follows the usual visibility rules".
- `#[test]` makes `it_works` a test. The Book: "This attribute indicates this is a test function, so the test runner knows to treat this function as a test." A module of tests can hold helper functions too, which is why each test needs the attribute.
- `it_works` does what most tests do: "Set up any needed data or state", "Run the code you want to test", "Assert that the results are what you expect". `assert_eq!(result, 4)` is the assertion.

`cargo test` builds and runs it:

```console runnable
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 1 test
test tests::it_works ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests adder

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `Compiling adder` and `Finished `test` profile [unoptimized + debuginfo]`: Cargo builds with the `test` profile, which takes its settings from `dev`: no optimization, and debug information.
- `Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)`: the program Cargo built from `src/lib.rs` and ran. The Cargo Book: "Tests are built with the --test option to rustc which creates a special executable by linking your code with libtest." libtest's `main` finds the `#[test]` functions and runs them. The number after `adder-` is a hash Cargo adds to the file's name.
- `running 1 test`, then a line for each test: `test tests::it_works ... ok`. A test's name is its path in the crate, `tests::it_works`.
- The summary, `test result: ok.`, counts the tests: `1 passed; 0 failed`. `0 ignored` counts tests marked to be skipped, and `0 filtered out` those left out by a name filter, both in the next lesson. "The 0 measured statistic is for benchmark tests that measure performance", which only nightly Rust has. `finished in 0.00s` is how long the tests ran.
- `Doc-tests adder` runs the examples in the library's documentation comments, compiled and run as tests. There are none yet: `running 0 tests`. The doc tests lesson writes them.

## A test that fails

The Book: "Tests fail when something in the test function panics. Each test is run in a new thread, and when the main thread sees that a test thread has died, the test is marked as failed." `it_works` renamed to `exploration`, and a second test that panics:

```console runnable
$ cat src/lib.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exploration() {
        let result = add(2, 2);
        assert_eq!(result, 4);
    }

    #[test]
    fn another() {
        panic!("Make this test fail");
    }
}
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 2 tests
test tests::another ... FAILED
test tests::exploration ... ok

failures:

---- tests::another stdout ----

thread 'tests::another' (92611) panicked at src/lib.rs:17:9:
Make this test fail
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::another

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
$ cargo test > /dev/null 2>&1; echo $?
101
```

- `test tests::another ... FAILED`. The two tests ran on two threads, and `another` finished first here.
- `failures:` opens the details, one part for each failing test, headed `---- tests::another stdout ----`: what the test printed, and its panic message.
- `thread 'tests::another' (90911) panicked at src/lib.rs:17:9:`: each test runs on a thread named after the test. `90911` is the operating system's ID for the thread, different on each run, and `src/lib.rs:17:9` is the line and column of the `panic!`. Then the message, `Make this test fail`.
- `note: run with `RUST_BACKTRACE=1`` is the note every panic gets, as in [[error-handling]]. It's printed once in a run.
- The second `failures:` lists only the names. The Book: it's "useful when there are lots of tests and lots of detailed failing test output."
- `test result: FAILED. 1 passed; 1 failed`.
- `error: test failed, to rerun pass `--lib``: Cargo's message. The failing test program is the library's tests, which `cargo test --lib` runs on their own.
- `echo $?` prints the exit status of `cargo test`: 101, the status Cargo exits with when it fails. A script or a CI job reads it: anything but 0 is a failure.

## `assert!`

`assert!` takes a `bool`. The Book: "If the value is true, nothing happens and the test passes. If the value is false, the assert! macro calls panic! to cause the test to fail." The `Rectangle` and `can_hold` of [[structs-and-methods]], in a new library, `shapes`, with a test each way:

```console runnable
$ cat src/lib.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn can_hold(&self, other: &Rectangle) -> bool {
        self.width > other.width && self.height > other.height
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn larger_can_hold_smaller() {
        let larger = Rectangle {
            width: 8,
            height: 7,
        };
        let smaller = Rectangle {
            width: 5,
            height: 1,
        };

        assert!(larger.can_hold(&smaller));
    }

    #[test]
    fn smaller_cannot_hold_larger() {
        let larger = Rectangle {
            width: 8,
            height: 7,
        };
        let smaller = Rectangle {
            width: 5,
            height: 1,
        };

        assert!(!smaller.can_hold(&larger));
    }
}
$ cargo test
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
warning: struct `Rectangle` is never constructed
 --> src/lib.rs:2:8
  |
2 | struct Rectangle {
  |        ^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: method `can_hold` is never used
 --> src/lib.rs:8:8
  |
7 | impl Rectangle {
  | -------------- method in this implementation
8 |     fn can_hold(&self, other: &Rectangle) -> bool {
  |        ^^^^^^^^

warning: `shapes` (lib) generated 2 warnings
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running unittests src/lib.rs (target/debug/deps/shapes-727c437322804111)

running 2 tests
test tests::smaller_cannot_hold_larger ... ok
test tests::larger_can_hold_smaller ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests shapes

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `larger_can_hold_smaller` asserts `larger.can_hold(&smaller)`, and `smaller_cannot_hold_larger` asserts the `!` of the other way round. Both pass.
- `Rectangle` isn't `pub`, and the tests call it all the same: `tests` is a child module of the one that has it, and a child module sees its parent's private items.
- The two warnings say `Rectangle` is never constructed and `can_hold` is never used, though the tests use both. `warning: `shapes` (lib) generated 2 warnings` says which build they came from: `(lib)`, the library as it is, without its tests. `cargo test` builds the library twice: once with `--test`, tests and all, to run them, and once as it is, for the doc tests to link to. In that second build nothing uses a private struct.

A bug, `<` for `>` in the widths:

```console runnable
$ sed -n '8,10p' src/lib.rs
    fn can_hold(&self, other: &Rectangle) -> bool {
        self.width < other.width && self.height > other.height
    }
$ cargo test -q
warning: struct `Rectangle` is never constructed
 --> src/lib.rs:2:8
  |
2 | struct Rectangle {
  |        ^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: method `can_hold` is never used
 --> src/lib.rs:8:8
  |
7 | impl Rectangle {
  | -------------- method in this implementation
8 |     fn can_hold(&self, other: &Rectangle) -> bool {
  |        ^^^^^^^^


running 2 tests
. 1/2
tests::larger_can_hold_smaller --- FAILED

failures:

---- tests::larger_can_hold_smaller stdout ----

thread 'tests::larger_can_hold_smaller' (92743) panicked at src/lib.rs:28:9:
assertion failed: larger.can_hold(&smaller)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::larger_can_hold_smaller

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `cargo test -q` is quiet: Cargo prints no `Compiling` and `Running` lines, and it passes `--quiet` on to the test program, which then prints one character for each test instead of a line. The warnings are still printed.
- `. 1/2` is one test passed of two, and `tests::larger_can_hold_smaller --- FAILED` the other. In quiet mode, a failure gets its own line.
- The panic message is `assertion failed: larger.can_hold(&smaller)`: the expression that was `false`, as written in the test. It doesn't say what the widths were.

## `assert_eq!` and `assert_ne!`

`assert_eq!(left, right)` passes if the two are equal, and `assert_ne!` if they aren't. The Book: "They'll also print the two values if the assertion fails, which makes it easier to see why the test failed". Back in `adder`, a function that adds two, and a test of each kind:

```console runnable
$ cat src/lib.rs
pub fn add_two(a: u64) -> u64 {
    a + 2
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_adds_two() {
        let result = add_two(2);
        assert_eq!(result, 4);
    }

    #[test]
    fn it_does_not_add_three() {
        assert_ne!(add_two(2), 5);
    }
}
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `it_adds_two` asserts that `add_two(2)` is 4.
- `it_does_not_add_three` asserts that it isn't 5. The Book: `assert_ne!` "is most useful for cases when we're not sure what a value will be, but we know what the value definitely shouldn't be."

A bug, `a + 3`:

```console runnable
$ sed -n '1,3p' src/lib.rs
pub fn add_two(a: u64) -> u64 {
    a + 3
}
$ cargo test -q

running 2 tests
tests::it_does_not_add_three --- FAILED
tests::it_adds_two --- FAILED

failures:

---- tests::it_does_not_add_three stdout ----

thread 'tests::it_does_not_add_three' (92851) panicked at src/lib.rs:17:9:
assertion `left != right` failed
  left: 5
 right: 5

---- tests::it_adds_two stdout ----

thread 'tests::it_adds_two' (92850) panicked at src/lib.rs:12:9:
assertion `left == right` failed
  left: 5
 right: 4
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::it_adds_two
    tests::it_does_not_add_three

test result: FAILED. 0 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- Both tests fail. `assertion `left == right` failed`, then `left: 5` and `right: 4`, the two values. `left` is the first argument, `add_two(2)`, and `right` the second, the 4.
- The Book: "in Rust, they're called left and right, and the order in which we specify the value we expect and the value the code produces doesn't matter." `assert_eq!(4, result)` would print the same message, with the values the other way round.
- `assertion `left != right` failed` is `assert_ne!`'s: both are 5.
- No `RUST_BACKTRACE` note under the second: it's printed once per run.

The two macros compare with `==` and print with `{:?}`. A struct that has neither:

```console runnable
$ sed -n '1,4p' src/lib.rs
struct Rectangle {
    width: u32,
    height: u32,
}
$ sed -n '19,28p' src/lib.rs
    #[test]
    fn a_square_is_as_wide_as_it_is_high() {
        assert_eq!(
            Rectangle::square(3),
            Rectangle {
                width: 3,
                height: 3
            }
        );
    }
$ cargo test -q
warning: struct `Rectangle` is never constructed
 --> src/lib.rs:1:8
  |
1 | struct Rectangle {
  |        ^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: associated function `square` is never used
 --> src/lib.rs:7:8
  |
6 | impl Rectangle {
  | -------------- associated function in this implementation
7 |     fn square(size: u32) -> Rectangle {
  |        ^^^^^^

error[E0369]: binary operation `==` cannot be applied to type `Rectangle`
  --> src/lib.rs:21:9
   |
21 | /         assert_eq!(
22 | |             Rectangle::square(3),
23 | |             Rectangle {
24 | |                 width: 3,
...  |
27 | |         );
   | |         ^
   | |         |
   | |_________Rectangle
   |           Rectangle
   |
note: an implementation of `PartialEq` might be missing for `Rectangle`
  --> src/lib.rs:1:1
   |
 1 | struct Rectangle {
   | ^^^^^^^^^^^^^^^^ must implement `PartialEq`
help: consider annotating `Rectangle` with `#[derive(PartialEq)]`
   |
 1 + #[derive(PartialEq)]
 2 | struct Rectangle {
   |

error[E0277]: `Rectangle` doesn't implement `Debug`
  --> src/lib.rs:21:9
   |
21 | /         assert_eq!(
22 | |             Rectangle::square(3),
23 | |             Rectangle {
24 | |                 width: 3,
...  |
27 | |         );
   | |_________^ the trait `Debug` is not implemented for `Rectangle`
   |
help: consider annotating `Rectangle` with `#[derive(Debug)]`
   |
 1 + #[derive(Debug)]
 2 | struct Rectangle {
   |

Some errors have detailed explanations: E0277, E0369.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `shapes` (lib test) due to 3 previous errors
```

- `Rectangle` derives nothing here, and the test compares two with `assert_eq!`.
- E0369, `binary operation `==` cannot be applied to type `Rectangle``: there's no `PartialEq`. The `help:` adds `#[derive(PartialEq)]`.
- E0277, ``Rectangle` doesn't implement `Debug``: `assert_eq!` prints both values when they differ, with `{:?}`. The `help:` adds `#[derive(Debug)]`.
- The Book: "the values being compared must implement the PartialEq and Debug traits." The last line says `(lib test)`: the errors are in the build with the tests.

With both derived:

```console runnable
$ sed -n '1,5p' src/lib.rs
#[derive(Debug, PartialEq)]
struct Rectangle {
    width: u32,
    height: u32,
}
$ cargo test -q
warning: struct `Rectangle` is never constructed
 --> src/lib.rs:2:8
  |
2 | struct Rectangle {
  |        ^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: associated function `square` is never used
 --> src/lib.rs:8:8
  |
7 | impl Rectangle {
  | -------------- associated function in this implementation
8 |     fn square(size: u32) -> Rectangle {
  |        ^^^^^^


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `#[derive(Debug, PartialEq)]` derives both traits, and the test passes. `PartialEq`, derived, compares field by field.

## Messages of your own

Each of the three macros takes a message after its required arguments, as `format!` does. A `greeting` with a bug, the name left out:

```console runnable
$ cat src/lib.rs
pub fn greeting(name: &str) -> String {
    String::from("Hello!")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn greeting_contains_name() {
        let result = greeting("Carol");
        assert!(result.contains("Carol"));
    }
}
$ cargo test -q
warning: unused variable: `name`
 --> src/lib.rs:1:17
  |
1 | pub fn greeting(name: &str) -> String {
  |                 ^^^^ help: if this is intentional, prefix it with an underscore: `_name`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default


running 1 test
tests::greeting_contains_name --- FAILED

failures:

---- tests::greeting_contains_name stdout ----

thread 'tests::greeting_contains_name' (93035) panicked at src/lib.rs:12:9:
assertion failed: result.contains("Carol")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::greeting_contains_name

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- The `unused variable: `name`` warning is the bug, seen by the compiler: `greeting` never uses its parameter.
- `assertion failed: result.contains("Carol")` says the check failed, not what `result` was.

With a message:

```console runnable
$ sed -n '9,16p' src/lib.rs
    #[test]
    fn greeting_contains_name() {
        let result = greeting("Carol");
        assert!(
            result.contains("Carol"),
            "Greeting did not contain name, value was `{result}`"
        );
    }
$ cargo test -q
warning: unused variable: `name`
 --> src/lib.rs:1:17
  |
1 | pub fn greeting(name: &str) -> String {
  |                 ^^^^ help: if this is intentional, prefix it with an underscore: `_name`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default


running 1 test
tests::greeting_contains_name --- FAILED

failures:

---- tests::greeting_contains_name stdout ----

thread 'tests::greeting_contains_name' (93124) panicked at src/lib.rs:12:9:
Greeting did not contain name, value was `Hello!`
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::greeting_contains_name

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- The message is the second argument of `assert!`, with `{result}` in it. When the assertion fails, it's the panic message: `Greeting did not contain name, value was `Hello!``.
- The Book: "Custom messages are useful for documenting what an assertion means; when a test fails, you'll have a better idea of what the problem is with the code."

`assert_eq!` prints the values already, and a message adds what was being tested:

```console runnable
$ sed -n '19,22p' src/lib.rs
    fn greeting_is_exact() {
        let name = "Carol";
        assert_eq!(greeting(name), "Hello, Carol!", "greeting({name:?})");
    }
$ cargo test -q
warning: unused variable: `name`
 --> src/lib.rs:1:17
  |
1 | pub fn greeting(name: &str) -> String {
  |                 ^^^^ help: if this is intentional, prefix it with an underscore: `_name`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default


running 2 tests
tests::greeting_contains_name --- FAILED
tests::greeting_is_exact --- FAILED

failures:

---- tests::greeting_contains_name stdout ----

thread 'tests::greeting_contains_name' (93215) panicked at src/lib.rs:12:9:
Greeting did not contain name, value was `Hello!`
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

---- tests::greeting_is_exact stdout ----

thread 'tests::greeting_is_exact' (93216) panicked at src/lib.rs:21:9:
assertion `left == right` failed: greeting("Carol")
  left: "Hello!"
 right: "Hello, Carol!"


failures:
    tests::greeting_contains_name
    tests::greeting_is_exact

test result: FAILED. 0 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `assert_eq!(greeting(name), "Hello, Carol!", "greeting({name:?})")` gives the message `greeting("Carol")`, the call that was made.
- The panic message puts it after the first line: `assertion `left == right` failed: greeting("Carol")`, then `left: "Hello!"` and `right: "Hello, Carol!"`. The strings are printed with `{:?}`, in quotes.
- The two tests ran at once, and `greeting_is_exact` failed first this time. Under the second `failures:` the names are in order.

## Tests that should panic

`Guess::new` from [[error-handling]] panics for a value outside 1 to 100. A test of that panic:

```console runnable
$ cat src/lib.rs
pub struct Guess {
    value: i32,
}

impl Guess {
    pub fn new(value: i32) -> Guess {
        if value < 1 || value > 100 {
            panic!("Guess value must be between 1 and 100, got {value}.");
        }

        Guess { value }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[should_panic]
    fn greater_than_100() {
        Guess::new(200);
    }
}
$ cargo test -q
warning: field `value` is never read
 --> src/lib.rs:2:5
  |
1 | pub struct Guess {
  |            ----- field in this struct
2 |     value: i32,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `#[should_panic]`, after `#[test]`: the Book: "The test passes if the code inside the function panics; the test fails if the code inside the function doesn't panic."
- `Guess::new(200)` panics, so the test passes.
- The `field `value` is never read` warning is from the library's own build: nothing reads it there.

A bug, the check for over 100 gone:

```console runnable
$ sed -n '6,9p' src/lib.rs
    pub fn new(value: i32) -> Guess {
        if value < 1 {
            panic!("Guess value must be between 1 and 100, got {value}.");
        }
$ cargo test -q
warning: field `value` is never read
 --> src/lib.rs:2:5
  |
1 | pub struct Guess {
  |            ----- field in this struct
2 |     value: i32,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default


running 1 test
tests::greater_than_100 --- FAILED

failures:

---- tests::greater_than_100 stdout ----
note: test did not panic as expected at src/lib.rs:21:8

failures:
    tests::greater_than_100

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `note: test did not panic as expected at src/lib.rs:21:8`: the test returned without a panic, so it failed. `21:8` points at the test's name.

A `should_panic` passes for any panic. The Book: "A should_panic test would pass even if the test panics for a different reason from the one we were expecting." `Guess::new` with a message for each way a value can be wrong, and a test with `expected`:

```console runnable
$ sed -n '6,12p' src/lib.rs
    pub fn new(value: i32) -> Guess {
        if value < 1 {
            panic!("Guess value must be greater than or equal to 1, got {value}.");
        } else if value > 100 {
            panic!("Guess value must be less than or equal to 100, got {value}.");
        }

$ sed -n '21,25p' src/lib.rs
    #[test]
    #[should_panic(expected = "less than or equal to 100")]
    fn greater_than_100() {
        Guess::new(200);
    }
$ cargo test -q
warning: field `value` is never read
 --> src/lib.rs:2:5
  |
1 | pub struct Guess {
  |            ----- field in this struct
2 |     value: i32,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `#[should_panic(expected = "less than or equal to 100")]`. The Reference: "the given string must appear somewhere within the panic message for the test to pass." It's a part of the message, not all of it, and passes here.
- The Book: "What you choose to specify depends on how much of the panic message is unique or dynamic and how precise you want your test to be."

A bug that swaps the two conditions, so 200 panics with the wrong message:

```console runnable
$ sed -n '6,12p' src/lib.rs
    pub fn new(value: i32) -> Guess {
        if value > 100 {
            panic!("Guess value must be greater than or equal to 1, got {value}.");
        } else if value < 1 {
            panic!("Guess value must be less than or equal to 100, got {value}.");
        }

$ cargo test -q
warning: field `value` is never read
 --> src/lib.rs:2:5
  |
1 | pub struct Guess {
  |            ----- field in this struct
2 |     value: i32,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default


running 1 test
tests::greater_than_100 --- FAILED

failures:

---- tests::greater_than_100 stdout ----

thread 'tests::greater_than_100' (93460) panicked at src/lib.rs:8:13:
Guess value must be greater than or equal to 1, got 200.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: panic did not contain expected string
      panic message: "Guess value must be greater than or equal to 1, got 200."
 expected substring: "less than or equal to 100"

failures:
    tests::greater_than_100

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `Guess::new(200)` still panics, which a bare `#[should_panic]` would pass. The message is `greater than or equal to 1`, so this test fails.
- `note: panic did not contain expected string`, then the `panic message:` it got and the `expected substring:` it wanted.

A `should_panic` test can pass for a panic that isn't the code's at all:

```console runnable
$ sed -n '23,28p' src/lib.rs
    #[test]
    #[should_panic]
    fn second_guess_too_high() {
        let guesses = vec![Guess::new(50)];
        let _ = guesses[1].value();
    }
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ sed -n '23,24p' src/lib.rs
    #[test]
    #[should_panic(expected = "between 1 and 100")]
$ cargo test -q

running 1 test
tests::second_guess_too_high --- FAILED

failures:

---- tests::second_guess_too_high stdout ----

thread 'tests::second_guess_too_high' (93590) panicked at src/lib.rs:27:24:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: panic did not contain expected string
      panic message: "index out of bounds: the len is 1 but the index is 1"
 expected substring: "between 1 and 100"

failures:
    tests::second_guess_too_high

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `second_guess_too_high` means to test a guess over 100, but it indexes `guesses[1]` in a vector of one. That panics, and `#[should_panic]` is satisfied: `1 passed`.
- With `expected = "between 1 and 100"`, it fails, and shows what panicked: `index out of bounds: the len is 1 but the index is 1`. The test was testing nothing.

## Tests that return `Result`

A test can return `Result<(), E>`. The Reference: "Tests that return a Result<(), E> pass as long as they return Ok(())." `Err` fails the test:

```console runnable
$ cat src/lib.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_works() -> Result<(), String> {
        let result = add(2, 2);

        if result == 4 {
            Ok(())
        } else {
            Err(String::from("two plus two does not equal four"))
        }
    }
}
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `it_works` returns `Ok(())` if the sum is 4, and an `Err` with a message if not. It passes.

`add(2, 3)` instead:

```console runnable
$ sed -n '10,11p' src/lib.rs
    fn it_works() -> Result<(), String> {
        let result = add(2, 3);
$ cargo test -q

running 1 test
tests::it_works --- FAILED

failures:

---- tests::it_works stdout ----
Error: "two plus two does not equal four"


failures:
    tests::it_works

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- The test returned `Err`, and its stdout holds `Error: "two plus two does not equal four"`: the harness prints the error with `{:?}`, so a `String` is in quotes. The Reference's requirement is `E: Debug`.
- There's no `panicked at` line and no line number: nothing panicked. The test returned.

The reason to return `Result` is `?`. The Book: "Writing tests so that they return a Result<T, E> enables you to use the question mark operator in the body of tests". A function that sums numbers written with `+`, and three tests:

```console runnable
$ cat src/lib.rs
use std::num::ParseIntError;

pub fn parse_sum(text: &str) -> Result<i64, ParseIntError> {
    let mut sum = 0;
    for part in text.split('+') {
        sum += part.trim().parse::<i64>()?;
    }
    Ok(sum)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sums_two_numbers() -> Result<(), ParseIntError> {
        assert_eq!(parse_sum("2 + 40")?, 42);
        Ok(())
    }

    #[test]
    fn sums_a_negative_number() -> Result<(), ParseIntError> {
        assert_eq!(parse_sum("-2+ 4 + 10")?, 12);
        Ok(())
    }

    #[test]
    fn sums_a_letter() -> Result<(), ParseIntError> {
        assert_eq!(parse_sum("2 + x")?, 2);
        Ok(())
    }
}
$ cargo test -q

running 3 tests
. 1/3
tests::sums_a_letter --- FAILED
.
failures:

---- tests::sums_a_letter stdout ----
Error: ParseIntError { kind: InvalidDigit }


failures:
    tests::sums_a_letter

test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `parse_sum` splits at `+`, trims each part and parses it, and `?` returns the first `ParseIntError`.
- Each test returns `Result<(), ParseIntError>`, so `parse_sum("2 + 40")?` is the `i64`, compared with `assert_eq!`.
- `sums_a_letter` is a test written wrong on purpose: `"2 + x"` doesn't parse, so `?` returns the error and the test fails. `Error: ParseIntError { kind: InvalidDigit }` is the error, printed with `{:?}`.

To test that something is an error, the Book: "don't use the question mark operator on the Result<T, E> value. Instead, use assert!(value.is_err())." Three ways, from the least to the most precise:

```console runnable
$ sed -n '11,40p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use std::num::IntErrorKind;

    #[test]
    fn sums_two_numbers() -> Result<(), ParseIntError> {
        assert_eq!(parse_sum("2 + 40")?, 42);
        Ok(())
    }

    #[test]
    fn a_letter_is_an_error() {
        assert!(parse_sum("2 + x").is_err());
    }

    #[test]
    fn an_empty_part_is_an_error() {
        let err = parse_sum("2 +").unwrap_err();
        assert_eq!(err.kind(), &IntErrorKind::Empty);
    }

    #[test]
    fn an_empty_part_matches() {
        assert!(matches!(parse_sum("+ 2"), Err(e) if *e.kind() == IntErrorKind::Empty));
    }
}
$ cargo test -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `a_letter_is_an_error`: `is_err()` is `true` for any error.
- `an_empty_part_is_an_error`: `unwrap_err()` takes the error out, and panics if there's none, which fails the test. `kind()` gives `&IntErrorKind`, compared with `&IntErrorKind::Empty`: `"2 +"` has an empty part after the `+`. `IntErrorKind` is imported in `tests`, where it's used, so the library's own build doesn't warn about an unused import.
- `an_empty_part_matches`: `matches!(value, pattern)` is `true` if the value matches the pattern, guard and all: `Err(e) if *e.kind() == IntErrorKind::Empty`. It tests a kind of error without taking it out.
- An `Err` with `PartialEq` can be compared whole too: `assert_eq!(parse("ff8800"), Err(ColorError::NoHash))`. `ParseIntError` has `PartialEq`, but no way to make one with a given kind, so these tests read `kind()`.

`#[should_panic]` and `Result` don't go together:

```console runnable
$ sed -n '15,20p' src/lib.rs
    #[test]
    #[should_panic]
    fn a_letter_fails() -> Result<(), ParseIntError> {
        parse_sum("2 + x")?;
        Ok(())
    }
$ cargo test -q
error: functions using `#[should_panic]` must return `()`
  --> src/lib.rs:17:5
   |
17 | /     fn a_letter_fails() -> Result<(), ParseIntError> {
18 | |         parse_sum("2 + x")?;
19 | |         Ok(())
20 | |     }
   | |_____^

error: could not compile `results` (lib test) due to 1 previous error
```

- `error: functions using `#[should_panic]` must return `()``. The Reference, on `should_panic`: "The return type of the test function must be ()." A test that returns has passed or failed by what it returned, not by a panic.

## A test that never runs

A test is whatever has `#[test]`. Without it, a function in `mod tests` is a helper, and nothing calls it:

```console runnable
$ sed -n '15,23p' src/lib.rs
    #[test]
    fn sums_two_numbers() {
        assert_eq!(parse_sum("2 + 40"), Ok(42));
    }

    fn sums_three_numbers() {
        assert_eq!(parse_sum("1 + 2 + 3"), Ok(7));
    }
}
$ cargo test
   Compiling results v0.1.0 (/home/learner/lab/results)
warning: function `sums_three_numbers` is never used
  --> src/lib.rs:20:8
   |
20 |     fn sums_three_numbers() {
   |        ^^^^^^^^^^^^^^^^^^
   |
   = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `results` (lib test) generated 1 warning
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running unittests src/lib.rs (target/debug/deps/results-f703975d7c6cffb4)

running 1 test
test tests::sums_two_numbers ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests results

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `sums_three_numbers` asserts `1 + 2 + 3` is 7. It's wrong, and `cargo test` passes: `running 1 test`.
- The warning is the only sign: `function `sums_three_numbers` is never used`. This one comes from `(lib test)`, the build with the tests, which counted the test functions as used and this one as not.
- Count the tests in `running N tests` against the ones in the file when a number looks low.

## Check yourself

```quiz
id: attribute
question: "What makes a function a test?"
options:
  - text: "The `#[test]` attribute on it"
    correct: true
  - text: "Being in a module named `tests`"
    why: "`sums_three_numbers` was in `mod tests` without `#[test]`, and `cargo test` ran 1 test, not 2. A module of tests can hold helpers that aren't tests."
  - text: "A name that starts with `test_`"
    why: "Names don't matter to the harness. `it_works` and `exploration` were tests because of the attribute."
explain: "\"To change a function into a test function, add #[test] on the line before fn.\""
```

```quiz
id: how-tests-fail
question: "When does a test that returns `()` fail?"
options:
  - text: "When something in it panics"
    correct: true
  - text: "When it prints to stderr"
    why: "What a test prints doesn't decide anything. A panic does: \"Tests fail when something in the test function panics.\""
  - text: "When an `assert!` returns `false`"
    why: "`assert!` doesn't return `false`: it calls `panic!` when its condition is `false`, and the panic fails the test."
explain: "Each test runs on a thread of its own, and the harness marks it failed when the thread panics. `#[should_panic]` turns that round."
```

```quiz
id: cfg-test
question: "What does `#[cfg(test)]` on `mod tests` do?"
options:
  - text: "Compiles the module only when building tests, so `cargo build` leaves it out"
    correct: true
  - text: "Marks every function in the module as a test"
    why: "Each test still needs `#[test]`. `cfg(test)` decides whether the module is compiled at all."
  - text: "Makes the module's functions run in one thread"
    why: "It's conditional compilation, nothing to do with threads. The harness runs tests on several threads either way."
explain: "The Reference: compiling in test mode \"also enables the test conditional compilation option\". The lesson on organizing tests shows what it changes."
```

```quiz
id: assert-message
question: "`assert!(total == 12)` fails. What does the failure say?"
options:
  - text: "`assertion failed: total == 12`, without the value of `total`"
    correct: true
  - text: "The value of `total` and 12"
    why: "That's `assert_eq!(total, 12)`: `left` and `right`. `assert!` only sees a `bool`."
  - text: "Only `test failed`"
    why: "It prints the expression as written in the test, `assertion failed: total == 12`."
explain: "`assert!` \"only indicates that it got a false value for the == expression, without printing the values that led to the false value.\""
```

```quiz
id: left-right
question: "`assert_eq!(4, add_two(2))` fails because `add_two(2)` is 5. What does it print?"
options:
  - text: "`left: 4` and `right: 5`"
    correct: true
  - text: "`expected: 4` and `actual: 5`"
    why: "Rust's names are `left` and `right`, the order of the arguments, and neither is called expected."
  - text: "`left: 5` and `right: 4`"
    why: "`left` is the first argument as written, here the 4."
explain: "\"the order in which we specify the value we expect and the value the code produces doesn't matter\": both orders fail the same way, with the values on the other sides."
```

```quiz
id: derive-for-assert
question: "`assert_eq!` on two values of your struct is E0369 and E0277. What's missing?"
options:
  - text: "`#[derive(PartialEq, Debug)]` on the struct"
    correct: true
  - text: "`#[derive(Clone)]`, because `assert_eq!` moves its arguments"
    why: "It takes references to them. The errors named `==` and `Debug`: E0369 is the `==`, and E0277 the printing."
  - text: "`use super::*;` in the tests module"
    why: "That's for names. The struct was found: its type was in both messages."
explain: "\"the values being compared must implement the PartialEq and Debug traits.\""
```

```quiz
id: should-panic-any
question: "A `#[should_panic]` test passes. Does that show the code panicked for the reason you meant?"
options:
  - text: "No: any panic passes it, an index out of bounds in the test included"
    correct: true
  - text: "Yes: the harness checks the panic came from the code under test"
    why: "It doesn't know which code is under test. `second_guess_too_high` passed on an `index out of bounds` in its own line."
  - text: "Yes, if the test also returns `Result`"
    why: "A `should_panic` test can't return `Result`: \"functions using `#[should_panic]` must return `()`\"."
explain: "`expected = \"…\"` passes only if the panic message contains the text."
```

```quiz
id: expected-substring
question: "`#[should_panic(expected = \"less than or equal to 100\")]`, and the code panics with `Guess value must be less than or equal to 100, got 200.` Does it pass?"
options:
  - text: "Yes: `expected` is text the message must contain"
    correct: true
  - text: "No: `expected` must be the whole message"
    why: "\"the given string must appear somewhere within the panic message\". The whole message would pass too."
  - text: "No: `got 200` is missing from `expected`"
    why: "What `expected` leaves out isn't checked. That's the choice the Book describes: as much of the message as you want pinned down."
explain: "When it doesn't contain the text, the failure prints both: `panic message:` and `expected substring:`."
```

```quiz
id: result-test-err
question: "A test returns `Result<(), String>` and returns `Err(\"no match\".to_string())`. What does `cargo test` show?"
options:
  - text: "The test fails, and its output has `Error: \"no match\"`"
    correct: true
  - text: "The test passes: it returned without panicking"
    why: "\"Tests that return a Result<(), E> pass as long as they return Ok(()).\" An `Err` fails."
  - text: "A `panicked at` line with the test's line number"
    why: "Nothing panicked. The harness prints the error with `{:?}`, without a place."
explain: "The error is printed with `Debug`, so the test's `E` must implement it."
```

```quiz
id: assert-err
question: "How do you test that `parse(\"\")` returns an `Err`, in a test that returns `Result`?"
options:
  - text: "`assert!(parse(\"\").is_err());`, without `?`"
    correct: true
  - text: "`parse(\"\")?;` with `#[should_panic]`"
    why: "`should_panic` needs a test that returns `()`, and `?` returns the error, failing the test, rather than panicking."
  - text: "`parse(\"\")?;` and nothing else"
    why: "`?` returns the `Err` from the test, so the test fails exactly when the code does what you wanted."
explain: "To test an error, don't use `?` on it. `is_err()`, `matches!`, or `assert_eq!` against the `Err` you expect."
```

```command
id: lib-only
question: "`cargo test` failed and said `error: test failed, to rerun pass `--lib``. Run the library's unit tests again, and nothing else."
accept: [cargo test --lib]
pattern: '^cargo test --lib$'
placeholder: cargo test …
```

```command
id: explain-e0369
question: "Print rustc's long explanation of the error for `==` on a type that has no `PartialEq`."
accept: [rustc --explain E0369]
pattern: '^rustc --explain E0369( \| (head|less).*)?$'
placeholder: rustc …
```

## Practice

Each task gives you code that works, and you write the tests. A check then plants bugs in the code, one at a time, in a copy of your package, and runs your tests against each. Your tests pass the check when they pass on the code as it is and fail on every bug in the task's list.

```task
id: percent-tests
title: Tests for a percentage
goal: |
  `~/lab/crates/percent` has `Percent`, a whole percentage from 0 to 100, and an empty `mod tests`. `Percent::new` panics above 100, `of` takes the percentage of an amount, rounded down, and `Display` writes `42%`. Don't change the code above `mod tests`. In `mod tests`, write tests that pass, and that fail if any of these bugs were in the code:

  - `Percent::new(100)` panics
  - `Percent::new(101)` doesn't panic
  - the panic message leaves out the value, `got 101`
  - `of` rounds up: `Percent::new(25).of(10)` is 3
  - `of` multiplies in a `u32`, which overflows for an amount of 4,000,000,000
  - `Display` leaves out the `%`
hints:
  - "`assert_eq!(Percent::new(100).to_string(), \"100%\")` tests two things at once: that 100 doesn't panic, and how it's written."
  - "`#[should_panic(expected = \"…\")]` passes only if the panic message contains the text. With the whole message, `a percentage is 0 to 100, got 101`, a message without the value fails."
  - "Rounding down shows only when the answer isn't whole: 25% of 10 is 2.5. 50% of 4,000,000,000 is 2,000,000,000, which a `u32` holds, though 4,000,000,000 times 50 isn't."
folder: /home/learner/lab/crates/percent
setup: |
  @include shared/writing-tests.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/percent || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/percent || exit 1
      w=/var/cache/sy-grade/testing-percent
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      `Percent::new(100)` panics
      s/if value > 100 {/if value >= 100 {/
      `Percent::new(101)` doesn't panic
      s/if value > 100 {/if value > 101 {/
      the panic message leaves out the value
      s/, got {value}"/"/
      `of` rounds up
      s|let part = u64::from(amount) \* u64::from(self.0) / 100;|let part = (u64::from(amount) * u64::from(self.0)).div_ceil(100);|
      `of` multiplies in a `u32`
      s|u64::from(amount) \* u64::from(self.0)|u64::from(amount * u32::from(self.0))|
      `Display` leaves out the `%`
      s/"{}%"/"{}"/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/percent
    expect: ok
solution: |
  cd /home/learner/lab/crates/percent
  cat > src/lib.rs <<'RS'
  //! A whole percentage, from 0 to 100.

  use std::fmt;

  /// A whole percentage, from 0 to 100.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Percent(u8);

  impl Percent {
      /// The percentage `value`.
      ///
      /// # Panics
      ///
      /// If `value` is above 100.
      pub fn new(value: u8) -> Percent {
          if value > 100 {
              panic!("a percentage is 0 to 100, got {value}");
          }
          Percent(value)
      }

      /// This percentage of `amount`, rounded down.
      pub fn of(self, amount: u32) -> u32 {
          let part = u64::from(amount) * u64::from(self.0) / 100;
          // at most `amount`, so it fits
          part as u32
      }
  }

  impl fmt::Display for Percent {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{}%", self.0)
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn zero_and_a_hundred_are_percentages() {
          assert_eq!(Percent::new(0).to_string(), "0%");
          assert_eq!(Percent::new(100).to_string(), "100%");
      }

      #[test]
      #[should_panic(expected = "a percentage is 0 to 100, got 101")]
      fn above_a_hundred_panics() {
          Percent::new(101);
      }

      #[test]
      fn of_rounds_down() {
          assert_eq!(Percent::new(25).of(10), 2);
          assert_eq!(Percent::new(50).of(30), 15);
          assert_eq!(Percent::new(100).of(7), 7);
      }

      #[test]
      fn of_a_large_amount() {
          assert_eq!(Percent::new(50).of(4_000_000_000), 2_000_000_000);
      }
  }
  RS
  cargo test -q
```

```task
id: rgb-tests
title: Tests that return Result
goal: |
  `~/lab/crates/rgb` reads colors written as `#rrggbb` with `parse`, which returns an `Rgb` or a `ColorError`: `NoHash`, `Digit` with the first character that isn't a hexadecimal digit, or `Length` with the number of digits when it isn't 6. Don't change the code above `mod tests`. In `mod tests`, write tests that pass, and that fail if any of these bugs were in the code. At least one test returns `Result<(), ColorError>` and reads a color with `?`.

  - uppercase digits are refused: `#FF8800` is a `Digit` error
  - green and blue are swapped
  - a color without the `#` is read as if it had one
  - `Length` counts the `#` too: `#fff` gives `Length(4)`
  - 7 digits are accepted
  - `Digit` names the last bad character, not the first
hints:
  - "A test that returns `Result<(), ColorError>` can write `let orange = parse(\"#ff8800\")?;`. If `parse` gives an `Err`, the test fails and prints it."
  - "`ColorError` derives `PartialEq` and `Debug`, so `assert_eq!(parse(\"ff8800\"), Err(ColorError::NoHash))` compares the whole `Result`, and prints both sides when they differ. `assert!(parse(\"ff8800\").is_err())` only says it's an error, of any kind."
  - "For the last two bugs, the input needs 7 digits, and two different characters that aren't digits."
folder: /home/learner/lab/crates/rgb
setup: |
  @include shared/writing-tests.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/rgb || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^Error|^test result' | head -20; fi
    expect: ok
  - name: a test returns a Result
    run: |
      sed -n '/^#\[cfg(test)\]/,$p' /home/learner/lab/crates/rgb/src/lib.rs | grep -q -E 'fn [a-z0-9_]+\(\) -> Result<\(\), ColorError>' && echo ok
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/rgb || exit 1
      w=/var/cache/sy-grade/testing-rgb
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      uppercase digits are refused
      s/!c.is_ascii_hexdigit()/!matches!(c, '0'..='9' | 'a'..='f')/
      green and blue are swapped
      s/green: channel(2),/green: channel(4),/; s/blue: channel(4),/blue: channel(2),/
      a color without the `#` is read as if it had one
      s/text.strip_prefix('#').ok_or(ColorError::NoHash)?/text.strip_prefix('#').unwrap_or(text)/
      `Length` counts the `#` too
      s/Err(ColorError::Length(digits.len()))/Err(ColorError::Length(text.len()))/
      7 digits are accepted
      s/if digits.len() != 6 {/if digits.len() < 6 {/
      `Digit` names the last bad character
      s/digits.chars().find(/digits.chars().rev().find(/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rgb
    expect: ok
solution: |
  cd /home/learner/lab/crates/rgb
  cat > src/lib.rs <<'RS'
  //! Colors written as `#rrggbb`.

  /// A color's red, green and blue.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Rgb {
      pub red: u8,
      pub green: u8,
      pub blue: u8,
  }

  /// Why a color couldn't be read.
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub enum ColorError {
      /// It doesn't start with `#`.
      NoHash,
      /// A character after the `#` that isn't a hexadecimal digit: the first one.
      Digit(char),
      /// It hasn't 6 digits after the `#`: how many it has.
      Length(usize),
  }

  /// Reads a color written as `#rrggbb`, with digits in either case.
  pub fn parse(text: &str) -> Result<Rgb, ColorError> {
      let digits = text.strip_prefix('#').ok_or(ColorError::NoHash)?;
      if let Some(c) = digits.chars().find(|c| !c.is_ascii_hexdigit()) {
          return Err(ColorError::Digit(c));
      }
      if digits.len() != 6 {
          return Err(ColorError::Length(digits.len()));
      }
      // six hexadecimal digits, so each pair is a u8
      let channel = |at: usize| u8::from_str_radix(&digits[at..at + 2], 16).unwrap();
      Ok(Rgb {
          red: channel(0),
          green: channel(2),
          blue: channel(4),
      })
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn reads_each_channel() -> Result<(), ColorError> {
          let orange = parse("#ff8800")?;
          assert_eq!(
              orange,
              Rgb {
                  red: 255,
                  green: 136,
                  blue: 0
              }
          );
          assert_eq!(parse("#0a0b0c")?.blue, 12);
          Ok(())
      }

      #[test]
      fn reads_either_case() -> Result<(), ColorError> {
          assert_eq!(parse("#FFaa00")?, parse("#ffAA00")?);
          assert_eq!(parse("#ABCDEF")?.red, 0xab);
          Ok(())
      }

      #[test]
      fn needs_a_hash() {
          assert_eq!(parse("ff8800"), Err(ColorError::NoHash));
      }

      #[test]
      fn names_the_first_bad_digit() {
          assert_eq!(parse("#ff88g0"), Err(ColorError::Digit('g')));
          assert_eq!(parse("#x"), Err(ColorError::Digit('x')));
          assert_eq!(parse("#xyz000"), Err(ColorError::Digit('x')));
      }

      #[test]
      fn counts_the_digits() {
          assert_eq!(parse("#fff"), Err(ColorError::Length(3)));
          assert_eq!(parse("#ff88001"), Err(ColorError::Length(7)));
          assert!(matches!(parse("#"), Err(ColorError::Length(0))));
      }
  }
  RS
  cargo test -q
```

```task
id: stock-tests
title: Tests that test nothing
goal: |
  `~/lab/crates/stock` counts a shop's items, and its four tests pass. They would pass with bugs in the code too. Don't change the code above `mod tests`. Fix the tests, so that each one fails if its bug were in the code:

  - `adding_twice_adds_up`: `add` replaces the count instead of adding to it
  - `taking_leaves_the_rest`: `take` takes one fewer than asked
  - `taking_too_many_panics`: `take` doesn't check the count, so taking too many panics with `attempt to subtract with overflow`
  - `total_counts_every_item`: `total` counts the kinds of item, 2, not the items, 5
hints:
  - "`assert!(stock.count(\"pen\") > 0)` holds for any count but 0. `assert_eq!` with the exact count holds for one."
  - "Run `cargo test` and count the tests it runs. One of the four is a function `cargo test` never calls, and the warning says so."
  - "`#[should_panic]` passes for any panic, an overflow too. `expected = \"…\"` with the message `take` panics with, `only 0 pen in stock, can't take 1`, passes for that one only."
folder: /home/learner/lab/crates/stock
setup: |
  @include shared/writing-tests.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/stock || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/stock || exit 1
      w=/var/cache/sy-grade/testing-stock
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      `add` replaces the count
      s/\*self.counts.entry(item.to_string()).or_insert(0) += count;/self.counts.insert(item.to_string(), count);/
      `take` takes one fewer than asked
      s/have - count)/have - count + 1)/
      `take` doesn't check the count
      /if have < count {/,/^        }$/d
      `total` counts the kinds of item
      s/self.counts.values().sum()/self.counts.len() as u32/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/stock
    expect: ok
solution: |
  cd /home/learner/lab/crates/stock
  cat > src/lib.rs <<'RS'
  //! A shop's stock: how many of each item it has.

  use std::collections::HashMap;

  /// How many of each item there are, by name.
  #[derive(Debug, Default)]
  pub struct Stock {
      counts: HashMap<String, u32>,
  }

  impl Stock {
      /// An empty stock.
      pub fn new() -> Stock {
          Stock::default()
      }

      /// Adds `count` of `item` to what's there.
      pub fn add(&mut self, item: &str, count: u32) {
          *self.counts.entry(item.to_string()).or_insert(0) += count;
      }

      /// Takes `count` of `item` out.
      ///
      /// # Panics
      ///
      /// If there are fewer than `count`.
      pub fn take(&mut self, item: &str, count: u32) {
          let have = self.count(item);
          if have < count {
              panic!("only {have} {item} in stock, can't take {count}");
          }
          self.counts.insert(item.to_string(), have - count);
      }

      /// How many of `item` there are.
      pub fn count(&self, item: &str) -> u32 {
          self.counts.get(item).copied().unwrap_or(0)
      }

      /// How many items there are in all.
      pub fn total(&self) -> u32 {
          self.counts.values().sum()
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn adding_twice_adds_up() {
          let mut stock = Stock::new();
          stock.add("pen", 2);
          stock.add("pen", 3);
          assert_eq!(stock.count("pen"), 5);
      }

      #[test]
      fn taking_leaves_the_rest() {
          let mut stock = Stock::new();
          stock.add("pen", 5);
          stock.take("pen", 2);
          assert_eq!(stock.count("pen"), 3);
      }

      #[test]
      #[should_panic(expected = "only 0 pen in stock, can't take 1")]
      fn taking_too_many_panics() {
          let mut stock = Stock::new();
          stock.take("pen", 1);
      }

      #[test]
      fn total_counts_every_item() {
          let mut stock = Stock::new();
          stock.add("pen", 2);
          stock.add("ink", 3);
          assert_eq!(stock.total(), 5);
      }
  }
  RS
  cargo test -q
```
