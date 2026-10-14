---
id: test-organization
title: "Test organization"
summary: "Unit tests live next to the code, in a `#[cfg(test)]` module that `cargo build` never compiles, and they can call private functions. Integration tests live in `tests/`, where each file is a crate of its own that sees only the library's public items. This lesson writes both, runs one integration test file with `--test`, and sees what an integration test can't reach: a private function, and an item that exists only under `cfg(test)`. It shares helpers through `tests/common/mod.rs`, not `tests/common.rs`, and meets the warning a helper gets in a file that doesn't use it. It joins several files into one test program, and moves a binary's logic into a library so that tests can call it."
minutes: 45
objectives:
  - "Put unit tests in a `#[cfg(test)]` module, and test private functions from it"
  - "Write integration tests in `tests/`, and run one file with `--test`"
  - "Say what an integration test can use: the library's public items, built without `cfg(test)`"
  - "Share helpers between test files through `tests/common/mod.rs`"
  - "Move a binary's logic into `src/lib.rs` so that integration tests can call it"
sources:
  - title: The Rust Programming Language, 11.3 Test Organization
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
  - title: The Cargo Book, Cargo Targets
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
  - title: Rust error codes, E0603
    url: https://doc.rust-lang.org/error_codes/E0603.html
resources:
  - title: The Cargo Book, Cargo Targets, Integration tests
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html#integration-tests
    kind: reference
    note: "How Cargo finds integration tests, what they link to, sharing code through `tests/common/mod.rs`, and why many integration tests can be better as one."
---

## Unit tests

The Book: "The Rust community thinks about tests in terms of two main categories: unit tests and integration tests." Unit tests are "small and more focused, testing one module in isolation at a time, and can test private interfaces." They go "in the src directory in each file with the code that they're testing", in a module named `tests`. The Book's library, `adder`, with a private function and a unit test of it:

```console runnable
$ cat src/lib.rs
pub fn add_two(a: u64) -> u64 {
    internal_adder(a, 2)
}

fn internal_adder(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn internal() {
        let result = internal_adder(2, 2);
        assert_eq!(result, 4);
    }
}
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `internal_adder` has no `pub`: it's private to the crate.
- `tests::internal` calls it all the same. The Book: "items in child modules can use the items in their ancestor modules." `tests` is a child of the crate root, and `use super::*;` brings in everything there, private items too.
- The first `running 1 test` is the unit test, and the second, `running 0 tests`, the doc tests: there are none.

The Book: "Rust's privacy rules do allow you to test private functions." Whether to is up to you: "If you don't think private functions should be tested, there's nothing in Rust that will compel you to do so."

## What `#[cfg(test)]` leaves out

The Book: `#[cfg(test)]` "tells Rust to compile and run the test code only when you run cargo test, not when you run cargo build." A test that doesn't compile shows it:

```console runnable
$ sed -n '20,23p' src/lib.rs
    fn not_a_number() {
        let two: u64 = "two";
        assert_eq!(add_two(two), 4);
    }
$ cargo build
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cargo test -q
error[E0308]: mismatched types
  --> src/lib.rs:21:24
   |
21 |         let two: u64 = "two";
   |                  ---   ^^^^^ expected `u64`, found `&str`
   |                  |
   |                  expected due to this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `adder` (lib test) due to 1 previous error
```

- `not_a_number` gives a `&str` to a `u64`: an error.
- `cargo build` finished without a word about it. It compiled the library without `cfg(test)`, so `mod tests` wasn't compiled at all.
- `cargo test` stopped at E0308, `expected `u64`, found `&str``, in `(lib test)`: the library built for its tests, with `cfg(test)`.

The Book: this "saves compile time when you only want to build the library and saves space in the resultant compiled artifact because the tests are not included." The helpers in `mod tests` are left out too.

## Integration tests

The Book: "integration tests are entirely external to your library. They use your library in the same way any other code would, which means they can only call functions that are part of your library's public API." They go in a folder named `tests`, next to `src`:

```console runnable
$ cat tests/integration_test.rs
use adder::add_two;

#[test]
fn it_adds_two() {
    let result = add_two(2);
    assert_eq!(result, 4);
}
$ find . -path ./target -prune -o -path ./.git -prune -o -type f -print | sort
./.gitignore
./Cargo.lock
./Cargo.toml
./src/lib.rs
./tests/integration_test.rs
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 1 test
test tests::internal ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/integration_test.rs (target/debug/deps/integration_test-6359b8d9e7f7bc0a)

running 1 test
test it_adds_two ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests adder

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `tests/integration_test.rs` starts with `use adder::add_two;`. The Book: "Each file in the tests directory is a separate crate, so we need to bring our library into each test crate's scope." The library is the crate `adder`, as it would be to any user.
- No `#[cfg(test)]`: "Cargo treats the tests directory specially and compiles files in this directory only when we run cargo test."
- `find` lists the package's files, without `target` and `.git`: `tests/integration_test.rs` is next to `src/lib.rs`.
- `cargo test` ran three programs, one after another: `Running unittests src/lib.rs`, the unit tests; `Running tests/integration_test.rs`, the integration test, a program of its own, `target/debug/deps/integration_test-…`; and `Doc-tests adder`.
- The integration test is named `it_adds_two`, with no module in front: it's in the root of its crate.

The Book: "Each integration test file has its own section, so if we add more files in the tests directory, there will be more integration test sections." `--test` and a file's name, without `.rs`, runs that file's tests and nothing else:

```console runnable
$ cargo test --test integration_test
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running tests/integration_test.rs (target/debug/deps/integration_test-6359b8d9e7f7bc0a)

running 1 test
test it_adds_two ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- Only `Running tests/integration_test.rs`: no unit tests and no doc tests.

```diagram test-targets
What cargo test builds for a package, in the order it runs them, and what each program's tests can use.
```

## What an integration test can't use

`internal_adder`, from an integration test:

```console runnable
$ cat tests/private.rs
#[test]
fn internal_from_outside() {
    assert_eq!(adder::internal_adder(2, 2), 4);
}
$ cargo test -q --test private
error[E0603]: function `internal_adder` is private
 --> tests/private.rs:3:23
  |
3 |     assert_eq!(adder::internal_adder(2, 2), 4);
  |                       ^^^^^^^^^^^^^^ private function
  |
note: the function `internal_adder` is defined here
 --> src/lib.rs:5:1
  |
5 | fn internal_adder(left: u64, right: u64) -> u64 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `adder` (test "private") due to 1 previous error
```

- E0603, `function `internal_adder` is private`. The `note:` points at where it's defined, in `src/lib.rs`. To `tests/private.rs`, `adder` is a crate like any other, and private items stay private.

An item under `#[cfg(test)]` in the library is missing too. A helper function, `sample`, that only tests should see:

```console runnable
$ tail -n 4 src/lib.rs
#[cfg(test)]
pub fn sample() -> u64 {
    40
}
$ cat tests/sample.rs
#[test]
fn adds_two_to_the_sample() {
    assert_eq!(adder::add_two(adder::sample()), 42);
}
$ cargo test -q --test sample
error[E0425]: cannot find function `sample` in crate `adder`
  --> tests/sample.rs:3:38
   |
 3 |     assert_eq!(adder::add_two(adder::sample()), 42);
   |                                      ^^^^^^ not found in `adder`
   |
note: found an item that was configured out
  --> src/lib.rs:21:8
   |
20 | #[cfg(test)]
   |       ---- the item is gated here
21 | pub fn sample() -> u64 {
   |        ^^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `adder` (test "sample") due to 1 previous error
```

- `sample` is `pub`, and under `#[cfg(test)]`.
- E0425, `cannot find function `sample` in crate `adder``. The `note:` says why: `found an item that was configured out`, and `the item is gated here`, on `test`.
- `cfg(test)` is on when a crate is compiled with its own tests. An integration test links to the library compiled as it is, without them, the same library a user gets. Helpers for integration tests go in `tests/`.

## Helpers in `tests/common`

The Book: "As you add more integration tests, you might want to make more files in the tests directory to help organize them". Code they share goes in a module. The Book's first try, `tests/common.rs`:

```console runnable
$ cat tests/common.rs
pub fn setup() {
    // setup code specific to your library's tests would go here
}
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.16s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 1 test
test tests::internal ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/common.rs (target/debug/deps/common-b18da358aff70f0a)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/integration_test.rs (target/debug/deps/integration_test-6359b8d9e7f7bc0a)

running 1 test
test it_adds_two ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests adder

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `tests/common.rs` has `setup`, and no tests.
- `Running tests/common.rs` and `running 0 tests`: it's a file in `tests/`, so Cargo made it a test program of its own. The Book: "Having common appear in the test results with running 0 tests displayed for it is not what we wanted."

`tests/common/mod.rs` instead, and `mod common;` in the file that uses it:

```console runnable
$ cat tests/integration_test.rs
use adder::add_two;

mod common;

#[test]
fn it_adds_two() {
    common::setup();
    let result = add_two(2);
    assert_eq!(result, 4);
}
$ find . -path ./target -prune -o -path ./.git -prune -o -type f -print | sort
./.gitignore
./Cargo.lock
./Cargo.toml
./src/lib.rs
./tests/common/mod.rs
./tests/integration_test.rs
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 1 test
test tests::internal ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/integration_test.rs (target/debug/deps/integration_test-6359b8d9e7f7bc0a)

running 1 test
test it_adds_two ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests adder

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `mod common;` declares the module, and Rust finds its code in `tests/common/mod.rs`, the older naming of [[modules-and-crates]]. The Book: "Files in subdirectories of the tests directory don't get compiled as separate crates or have sections in the test output."
- `common::setup()` calls the helper. It's `pub`, or `it_adds_two` couldn't call it.
- `cargo test` runs the unit tests, `tests/integration_test.rs` and the doc tests: no `common`.

Each file that says `mod common;` gets its own copy of the module, compiled into its crate. A second file that doesn't call `setup`:

```console runnable
$ cat tests/hundred.rs
mod common;

#[test]
fn one_hundred() {
    assert_eq!(adder::add_two(100), 102);
}
$ cargo test -q --test hundred
warning: function `setup` is never used
 --> tests/common/mod.rs:1:8
  |
1 | pub fn setup() {
  |        ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `warning: function `setup` is never used`: in the crate `tests/hundred.rs`, nothing calls it. That `tests/integration_test.rs` does is in another crate, which this one doesn't see.
- The warning is `dead_code`. A crate's helpers that only some files use get it, in the files that don't.

`#![allow(dead_code)]` at the top of `tests/common/mod.rs` allows it for the module:

```console runnable
$ cat tests/common/mod.rs
#![allow(dead_code)]

pub fn setup() {
    // setup code specific to your library's tests would go here
}
$ cargo test -q --test hundred

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `#![...]`, with `!`, is an inner attribute: it applies to the module it's in, `common`, from inside its file.
- No warning, though `hundred.rs` still doesn't call `setup`.

## One test program of several files

The Cargo Book: "Each integration test results in a separate executable binary, and cargo test will run them serially. In some cases this can be inefficient, as it can take longer to compile, and may not make full use of multiple CPUs when running the tests." It suggests "creating a single integration test, and split the tests into multiple modules." A folder in `tests/` with a `main.rs` is one integration test, and its other files are modules:

```console runnable
$ find . -path ./target -prune -o -path ./.git -prune -o -type f -print | sort
./.gitignore
./Cargo.lock
./Cargo.toml
./src/lib.rs
./tests/api/adding.rs
./tests/api/common/mod.rs
./tests/api/hundred.rs
./tests/api/main.rs
$ cat tests/api/main.rs tests/api/adding.rs
mod adding;
mod common;
mod hundred;
use adder::add_two;

use crate::common;

#[test]
fn it_adds_two() {
    common::setup();
    let result = add_two(2);
    assert_eq!(result, 4);
}
$ cargo test
   Compiling adder v0.1.0 (/home/learner/lab/adder)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running unittests src/lib.rs (target/debug/deps/adder-ca03b62340c5bdce)

running 1 test
test tests::internal ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/api/main.rs (target/debug/deps/api-e0a777abced57924)

running 2 tests
test hundred::one_hundred ... ok
test adding::it_adds_two ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests adder

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `tests/api/main.rs` is the crate root of a test named `api`, and declares three modules: `adding`, `common` and `hundred`, in files next to it.
- `adding.rs` imports the helpers with `use crate::common;`: `common` is a module of this crate, declared once, in `main.rs`.
- One program, `Running tests/api/main.rs`, with both tests: `adding::it_adds_two` and `hundred::one_hundred`. A test's name has its module, so `cargo test adding::` runs one file's tests.
- `common/mod.rs` has no `allow` now: the crate is compiled once, and `adding` calls `setup`.

## A binary's logic in a library

The Book: "If our project is a binary crate that only contains a src/main.rs file and doesn't have a src/lib.rs file, we can't create integration tests in the tests directory and bring functions defined in the src/main.rs file into scope with a use statement." A program, `greeter`, with its logic in `main.rs`:

```console runnable
$ cat src/main.rs
use std::env;

fn greeting(name: &str) -> String {
    if name.is_empty() {
        "Hello!".to_string()
    } else {
        format!("Hello, {name}!")
    }
}

fn main() {
    let name = env::args().nth(1).unwrap_or_default();
    println!("{}", greeting(&name));
}
$ cat tests/greeting.rs
use greeter::greeting;

#[test]
fn greets_by_name() {
    assert_eq!(greeting("Ferris"), "Hello, Ferris!");
}
$ cargo test -q --test greeting
error[E0432]: unresolved import `greeter`
 --> tests/greeting.rs:1:5
  |
1 | use greeter::greeting;
  |     ^^^^^^^ use of unresolved module or unlinked crate `greeter`
  |
  = help: if you wanted to use a crate named `greeter`, use `cargo add greeter` to add it to your `Cargo.toml`

For more information about this error, try `rustc --explain E0432`.
error: could not compile `greeter` (test "greeting") due to 1 previous error
```

- `greeting` builds the text, and `main` prints it for the first argument.
- E0432, `unresolved import `greeter``, `use of unresolved module or unlinked crate `greeter``. There's no library named `greeter` to link to: a binary isn't one. The Book: "Only library crates expose functions that other crates can use".

The Book: "This is one of the reasons Rust projects that provide a binary have a straightforward src/main.rs file that calls logic that lives in the src/lib.rs file." `greeting` moved to `src/lib.rs`, as `pub`:

```console runnable
$ cat src/lib.rs
pub fn greeting(name: &str) -> String {
    if name.is_empty() {
        "Hello!".to_string()
    } else {
        format!("Hello, {name}!")
    }
}
$ cat src/main.rs
use std::env;

fn main() {
    let name = env::args().nth(1).unwrap_or_default();
    println!("{}", greeter::greeting(&name));
}
$ cargo test
   Compiling greeter v0.1.0 (/home/learner/lab/greeter)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.21s
     Running unittests src/lib.rs (target/debug/deps/greeter-9df31970412bec7d)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/greeter-471aec882df5a085)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/greeting.rs (target/debug/deps/greeting-284d0b211f756def)

running 1 test
test greets_by_name ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests greeter

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo run -q -- Ferris
Hello, Ferris!
```

- `src/lib.rs` makes the package a library too, also named `greeter`. `main.rs` calls `greeter::greeting`, as the integration test does.
- `cargo test` builds four programs now: `unittests src/lib.rs`, `unittests src/main.rs`, `tests/greeting.rs` and `Doc-tests greeter`. The Cargo Book's list of what `cargo test` builds has both: "lib as a unit test" and "bins as unit tests".
- `cargo run -q -- Ferris` prints `Hello, Ferris!`, as before.
- The Book: "If the important functionality works, the small amount of code in the src/main.rs file will work as well, and that small amount of code doesn't need to be tested."

## Check yourself

```quiz
id: private-unit
question: "`parse_header` is private in `src/lib.rs`. Where can a test call it?"
options:
  - text: "In a `#[cfg(test)] mod tests` in `src/lib.rs`, with `use super::*;`"
    correct: true
  - text: "In `tests/parsing.rs`, with `use mycrate::parse_header;`"
    why: "A file in `tests/` is another crate, and gets E0603, `function … is private`, as `tests/private.rs` did."
  - text: "Nowhere: Rust doesn't let tests call private functions"
    why: "\"Rust's privacy rules do allow you to test private functions.\" A child module sees its ancestors' private items."
explain: "Unit tests go \"in the src directory in each file with the code that they're testing\", inside the module tree, where private items are in reach."
```

```quiz
id: cfg-test-build
question: "A test in `mod tests` doesn't compile. Does `cargo build` fail?"
options:
  - text: "No: without `cfg(test)`, `mod tests` isn't compiled at all"
    correct: true
  - text: "Yes: every module of the crate is compiled"
    why: "`#[cfg(test)]` leaves the module out of every build that isn't for the tests. `cargo build` finished, and `cargo test` hit E0308."
  - text: "Yes, but only with a warning"
    why: "There was no warning: `cargo build` never saw the code."
explain: "`#[cfg(test)]` tells Rust \"to compile and run the test code only when you run cargo test, not when you run cargo build.\""
```

```quiz
id: separate-crate
question: "Why does `tests/api.rs` need `use adder::add_two;`, when unit tests use `use super::*;`?"
options:
  - text: "Each file in `tests/` is a crate of its own, and `adder` is a library it links to"
    correct: true
  - text: "Integration tests can't use `super`, which is only for unit tests"
    why: "`super` works in any module. At the root of the crate `tests/api.rs`, there's no parent to go to."
  - text: "So that Cargo knows which library the test is for"
    why: "Cargo builds every file in `tests/` against the package's library anyway. The `use` is for names, as in any crate."
explain: "\"Each file in the tests directory is a separate crate, so we need to bring our library into each test crate's scope.\""
```

```quiz
id: cfg-test-item
question: "`#[cfg(test)] pub fn sample()` in `src/lib.rs`. Can `tests/api.rs` call `adder::sample()`?"
options:
  - text: "No: the library an integration test links to is built without `cfg(test)`"
    correct: true
  - text: "Yes: it's `pub`, and integration tests are tests"
    why: "E0425, `cannot find function`, with `found an item that was configured out`. `cfg(test)` is on only in the build of a crate with its own tests."
  - text: "Only if it's run with `cargo test --test api`"
    why: "Which tests run doesn't change how the library is built. Put helpers for integration tests in `tests/`."
explain: "Integration tests use the library \"in the same way any other code would\": as a user gets it."
```

```quiz
id: common-target
question: "You put shared helpers in `tests/common.rs`. What does `cargo test` show?"
options:
  - text: "`Running tests/common.rs` with `running 0 tests`: it's a test program of its own"
    correct: true
  - text: "Nothing new: a file without tests is ignored"
    why: "Every `.rs` file in `tests/` is an integration test. `common.rs` had no tests, so it ran 0."
  - text: "An error: `tests/common.rs` must have at least one test"
    why: "A test program with no tests is fine: `test result: ok. 0 passed`."
explain: "`tests/common/mod.rs` isn't one: \"Files in subdirectories of the tests directory don't get compiled as separate crates\"."
```

```quiz
id: common-dead-code
question: "`tests/a.rs` calls `common::setup()`, and `tests/b.rs` says `mod common;` and doesn't. Which gets `function `setup` is never used`?"
options:
  - text: "`tests/b.rs`: each file compiles its own copy of `common`, and nothing in `b` calls it"
    correct: true
  - text: "Neither: `a.rs` uses it"
    why: "`a.rs` and `b.rs` are separate crates, and a crate doesn't see another's calls."
  - text: "`tests/common/mod.rs`, once, as a crate of its own"
    why: "`common/mod.rs` isn't a crate. It's a module of each crate that declares it."
explain: "`#![allow(dead_code)]` in `common/mod.rs`, or one test program for all the files, makes the warning go."
```

```quiz
id: test-flag-name
question: "How do you run only the tests in `tests/parsing.rs`?"
options:
  - text: "`cargo test --test parsing`"
    correct: true
  - text: "`cargo test parsing`"
    why: "That's a filter on test names, run against every test program. Tests in `tests/parsing.rs` don't have `parsing` in their names: they're at the root of their crate."
  - text: "`cargo test -- --test parsing`"
    why: "After `--`, `--test` goes to the test program, which takes it as its default mode. Cargo's `--test` picks a target, so it goes before `--`."
explain: "\"To run all the tests in a particular integration test file, use the --test argument of cargo test followed by the name of the file\"."
```

```quiz
id: binary-tests
question: "A package has only `src/main.rs`. Why can't `tests/cli.rs` call its functions?"
options:
  - text: "A binary isn't a library, so there's no crate to link to or `use`"
    correct: true
  - text: "Its functions are private, and `pub` would fix it"
    why: "`pub` in a binary changes nothing for other crates: there was no crate at all, E0432, `unresolved import`."
  - text: "Integration tests can't run binaries"
    why: "They can run them as programs. They can't call their functions: \"Only library crates expose functions that other crates can use\"."
explain: "Move the logic into `src/lib.rs`, and make `src/main.rs` a few lines that call it."
```

```command
id: one-file
question: "Run only the integration tests in `tests/integration_test.rs`."
accept: [cargo test --test integration_test]
pattern: '^cargo test( -q)? --test integration_test$'
placeholder: cargo test …
```

```command
id: explain-e0603
question: "Print rustc's long explanation of the error for using a private function from another crate."
accept: [rustc --explain E0603]
pattern: '^rustc --explain E0603( \| (head|less).*)?$'
placeholder: rustc …
```
## Practice

```task
id: slug-tests
title: Unit tests and integration tests
goal: |
  `~/lab/crates/slug` turns titles into slugs, `Hello, World!` into `hello-world`, with `slugify`, which is public, and `clean_word`, which isn't. It has no tests. Don't change the code. Write:

  - unit tests of `clean_word` in `src/lib.rs`, which `cargo test --lib` runs, and which fail if any of these bugs were in `clean_word`: uppercase letters are kept, `Rust` stays `Rust`; punctuation is kept, `isn't` stays `isn't`; a word with nothing left is `Some("")`, not `None`; digits are dropped, `2024` is `None`
  - integration tests of `slugify` in `tests/slugify.rs`, which `cargo test --test slugify` runs, and which fail if any of these bugs were in `slugify`: words are joined with `_`; a slug of exactly `MAX_LEN` bytes is cut short; the dashes aren't counted, so a slug can be longer than `MAX_LEN`; the words after the first that doesn't fit are added when they fit
hints:
  - "The unit tests go in a `#[cfg(test)] mod tests` at the end of `src/lib.rs`. With `use super::*;`, they can call `clean_word`, though it's private."
  - "`tests/slugify.rs` is a crate of its own: `use slug::{MAX_LEN, slugify};`. It can't call `clean_word`."
  - "For the limit, count bytes: `aaaaaaaaa bbbbbbbbb cccccccccc` is 9, 9 and 10 letters, 30 bytes with the two dashes. Words of 10, 10 and 9 letters are 29 bytes without the dashes, and 31 with them."
folder: /home/learner/lab/crates/slug
setup: |
  @include shared/test-organization.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/slug || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: cargo test --lib catches each bug in clean_word
    run: |
      cd /home/learner/lab/crates/slug || exit 1
      w=/var/cache/sy-grade/testing-slug
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1; }
      t || { echo "The unit tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "cargo test --lib passes when $bug"; missed=1; fi
      done <<'BUGS'
      uppercase letters are kept
      /to_ascii_lowercase/d
      punctuation is kept
      s/.filter(char::is_ascii_alphanumeric)/.filter(|c| !c.is_whitespace())/
      a word with nothing left is Some("")
      s/(!clean.is_empty()).then_some(clean)/Some(clean)/
      digits are dropped
      s/char::is_ascii_alphanumeric/char::is_ascii_alphabetic/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: cargo test --test slugify catches each bug in slugify
    run: |
      cd /home/learner/lab/crates/slug || exit 1
      [ -f tests/slugify.rs ] || { echo "There's no tests/slugify.rs"; exit 1; }
      w=/var/cache/sy-grade/testing-slug
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --test slugify >/dev/null 2>&1; }
      t || { echo "The tests in tests/slugify.rs fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "cargo test --test slugify passes when $bug"; missed=1; fi
      done <<'BUGS'
      words are joined with _
      s/slug.push('-');/slug.push('_');/
      a slug of exactly MAX_LEN bytes is cut short
      s/if slug.len() + extra > MAX_LEN {/if slug.len() + extra >= MAX_LEN {/
      the dashes aren't counted
      s/word.len() + 1/word.len()/
      the words after the first that doesn't fit are added
      s/break;/continue;/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/slug
    expect: ok
solution: |
  cd /home/learner/lab/crates/slug
  cat > src/lib.rs <<'RS'
  //! Slugs: titles made into the last part of a URL, `Hello, World!` into `hello-world`.

  /// The longest slug `slugify` makes, in bytes.
  pub const MAX_LEN: usize = 30;

  /// `title` as a slug: its words, cleaned by `clean_word`, joined with `-`. The words that would
  /// make it longer than `MAX_LEN` are left out, from the first that doesn't fit.
  pub fn slugify(title: &str) -> String {
      let mut slug = String::new();
      for word in title.split_whitespace().filter_map(clean_word) {
          let extra = if slug.is_empty() {
              word.len()
          } else {
              word.len() + 1
          };
          if slug.len() + extra > MAX_LEN {
              break;
          }
          if !slug.is_empty() {
              slug.push('-');
          }
          slug.push_str(&word);
      }
      slug
  }

  /// `word` in lowercase, with only its ASCII letters and digits. `None` if it has none.
  fn clean_word(word: &str) -> Option<String> {
      let clean: String = word
          .chars()
          .filter(char::is_ascii_alphanumeric)
          .map(|c| c.to_ascii_lowercase())
          .collect();
      (!clean.is_empty()).then_some(clean)
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn lowercases() {
          assert_eq!(clean_word("Rust"), Some("rust".to_string()));
      }

      #[test]
      fn keeps_digits() {
          assert_eq!(clean_word("2024"), Some("2024".to_string()));
      }

      #[test]
      fn drops_punctuation() {
          assert_eq!(clean_word("isn't!"), Some("isnt".to_string()));
      }

      #[test]
      fn nothing_left() {
          assert_eq!(clean_word("!?"), None);
      }
  }
  RS
  mkdir -p tests
  cat > tests/slugify.rs <<'RS'
  use slug::{MAX_LEN, slugify};

  #[test]
  fn joins_words_with_dashes() {
      assert_eq!(slugify("Hello, World!"), "hello-world");
  }

  #[test]
  fn leaves_out_words_with_nothing_left() {
      assert_eq!(slugify("Rust — in 2024"), "rust-in-2024");
  }

  #[test]
  fn fills_up_to_the_limit() {
      let slug = slugify("aaaaaaaaa bbbbbbbbb cccccccccc");
      assert_eq!(slug, "aaaaaaaaa-bbbbbbbbb-cccccccccc");
      assert_eq!(slug.len(), MAX_LEN);
  }

  #[test]
  fn counts_the_dashes() {
      // 10 + 10 + 9 letters fit in 30, but not with the two dashes
      assert_eq!(
          slugify("aaaaaaaaaa bbbbbbbbbb ccccccccc"),
          "aaaaaaaaaa-bbbbbbbbbb"
      );
  }

  #[test]
  fn stops_at_the_first_word_that_does_not_fit() {
      let long = "x".repeat(MAX_LEN);
      assert_eq!(slugify(&format!("a {long} b")), "a");
  }
  RS
  cargo test -q
```

```task
id: thin-main
title: A binary's logic in a library
goal: |
  `~/lab/crates/tally` is a program that reads a text on standard input and prints each word with its count, the most frequent first: `printf 'b a B c' | cargo run` prints `2 b`, `1 a` and `1 c`. All of it is in `src/main.rs`, so there's nothing a test in `tests/` can call. Without changing what the program prints:

  - move `count_words` into `src/lib.rs`, as `pub fn count_words`, so that `src/main.rs` has only `main`, which calls `tally::count_words`
  - write integration tests of `count_words` in `tests/`, which fail if any of these bugs were in it: words aren't lowercased, so `Rust` and `rust` are counted apart; ties are in reverse alphabetical order; the least frequent words come first; words are split at spaces only, so a newline doesn't end a word
hints:
  - "A package with `src/lib.rs` and `src/main.rs` is a library and a binary, both named `tally`. `main.rs` uses the library as any other crate would: `tally::count_words`."
  - "`count_words` returns `Vec<(String, usize)>`. `assert_eq!` compares it with another `Vec<(String, usize)>`, so a helper that makes one from `&[(&str, usize)]` keeps the tests short."
  - "`cargo test --test '*'` runs every integration test, and nothing else."
folder: /home/learner/lab/crates/tally
setup: |
  @include shared/test-organization.sh
checks:
  - name: tally prints what it did
    run: cd /home/learner/lab/crates/tally && printf 'b a B c a b\nthe end\n' | cargo run --offline -q 2>/dev/null
    expect: |
      3 b
      2 a
      1 c
      1 end
      1 the
  - name: src/main.rs has only main, and src/lib.rs has count_words
    run: |
      cd /home/learner/lab/crates/tally || exit 1
      n=$(grep -c -E '^\s*(pub(\([a-z]+\))? )?fn ' src/main.rs)
      if [ "$n" != 1 ]; then echo "src/main.rs has $n functions"
      elif ! grep -q -E '^pub fn count_words\(' src/lib.rs 2>/dev/null; then echo "src/lib.rs has no pub fn count_words"
      else echo ok; fi
    expect: ok
  - name: the integration tests catch each bug
    run: |
      cd /home/learner/lab/crates/tally || exit 1
      ls tests/*.rs >/dev/null 2>&1 || { echo "There are no tests in tests/"; exit 1; }
      [ -f src/lib.rs ] || { echo "There's no src/lib.rs"; exit 1; }
      w=/var/cache/sy-grade/testing-tally
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --test '*' >/dev/null 2>&1; }
      t || { echo "The integration tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "count_words has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The integration tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      words aren't lowercased
      s/word.to_lowercase()/word.to_string()/
      ties are in reverse alphabetical order
      s/a.0.cmp(&b.0)/b.0.cmp(\&a.0)/
      the least frequent words come first
      s/b.1.cmp(&a.1)/a.1.cmp(\&b.1)/
      words are split at spaces only
      s/text.split_whitespace()/text.split(' ')/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tally
    expect: ok
solution: |
  cd /home/learner/lab/crates/tally
  cat > src/lib.rs <<'RS'
  //! Counts the words of a text.

  use std::collections::HashMap;

  /// Each word of `text`, in lowercase, with the number of times it's in `text`: the most frequent
  /// first, and words as frequent in alphabetical order.
  pub fn count_words(text: &str) -> Vec<(String, usize)> {
      let mut counts: HashMap<String, usize> = HashMap::new();
      for word in text.split_whitespace() {
          *counts.entry(word.to_lowercase()).or_insert(0) += 1;
      }
      let mut counts: Vec<(String, usize)> = counts.into_iter().collect();
      counts.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
      counts
  }
  RS
  cat > src/main.rs <<'RS'
  use std::io::{self, Read};

  fn main() {
      let mut text = String::new();
      io::stdin()
          .read_to_string(&mut text)
          .expect("can't read stdin");
      for (word, count) in tally::count_words(&text) {
          println!("{count} {word}");
      }
  }
  RS
  mkdir -p tests
  cat > tests/count_words.rs <<'RS'
  use tally::count_words;

  fn counts(list: &[(&str, usize)]) -> Vec<(String, usize)> {
      list.iter().map(|&(w, n)| (w.to_string(), n)).collect()
  }

  #[test]
  fn most_frequent_first() {
      assert_eq!(
          count_words("b a b c b a"),
          counts(&[("b", 3), ("a", 2), ("c", 1)])
      );
  }

  #[test]
  fn ties_in_alphabetical_order() {
      assert_eq!(
          count_words("pear fig apple"),
          counts(&[("apple", 1), ("fig", 1), ("pear", 1)])
      );
  }

  #[test]
  fn case_does_not_matter() {
      assert_eq!(count_words("Rust rust RUST"), counts(&[("rust", 3)]));
  }

  #[test]
  fn words_on_several_lines() {
      assert_eq!(
          count_words("one\ntwo  one\n"),
          counts(&[("one", 2), ("two", 1)])
      );
  }
  RS
  cargo test -q
  printf 'b a B c' | cargo run -q
```

```task
id: shared-helpers
title: Helpers the test files share
goal: |
  `~/lab/crates/bank` has two integration tests, `tests/deposit.rs` and `tests/withdraw.rs`, and each has its own copy of the helper `account_with`. `deposit.rs` has `assert_balance` too. Move both helpers into `tests/common/mod.rs`, and use them from there in both files, so that:

  - each helper is written once, in `tests/common/mod.rs`, and `common` isn't a test target of its own
  - the same five tests run, and pass
  - `cargo test` builds without warnings, and `sy-lint` is clean
hints:
  - "Each file in `tests/` says `mod common;`, then calls `common::account_with` or imports it with `use common::account_with;`. The helpers must be `pub` for that."
  - "`withdraw.rs` doesn't call `assert_balance`. Its own copy of `common` is compiled into it all the same, and the copy's `assert_balance` is code that crate never uses."
  - "`#![allow(dead_code)]` at the top of `tests/common/mod.rs` allows it for the whole module."
folder: /home/learner/lab/crates/bank
setup: |
  @include shared/test-organization.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/bank || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: the same five tests run
    run: |
      cd /home/learner/lab/crates/bank || exit 1
      got=$(cargo test --offline -q -- --list 2>/dev/null | LC_ALL=C sort | paste -s -d ' ')
      if [ "$got" = "adds_to_the_balance: test can_empty_the_account: test depositing_nothing_changes_nothing: test refuses_more_than_the_balance: test takes_from_the_balance: test" ]; then echo ok; else echo "The tests are: ${got:-none}"; fi
    expect: ok
  - name: the helpers are written once, in tests/common/mod.rs
    run: |
      cd /home/learner/lab/crates/bank || exit 1
      left=$(grep -l -E 'fn (account_with|assert_balance)\b' tests/*.rs 2>/dev/null | paste -s -d ' ')
      n=$(grep -c -E 'fn (account_with|assert_balance)\b' tests/common/mod.rs 2>/dev/null)
      if [ -e tests/common.rs ]; then echo "tests/common.rs is a test target of its own"
      elif [ -n "$left" ]; then echo "Helpers are still in $left"
      elif [ "$n" != 2 ]; then echo "tests/common/mod.rs has ${n:-no} helpers, not 2"
      else echo ok; fi
    expect: ok
  - name: cargo test builds without warnings
    run: |
      cd /home/learner/lab/crates/bank || exit 1
      w=$(cargo test --offline --no-run 2>&1 | grep -E -A3 '^warning')
      if [ -z "$w" ]; then echo ok; else printf '%s\n' "$w" | head -12; fi
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/bank
    expect: ok
solution: |
  cd /home/learner/lab/crates/bank
  mkdir -p tests/common
  cat > tests/common/mod.rs <<'RS'
  //! Helpers for the integration tests, a module of each test crate that says `mod common;`.

  #![allow(dead_code)]

  use bank::Account;

  pub fn account_with(balance: u64) -> Account {
      let mut account = Account::new();
      account.deposit(balance);
      account
  }

  pub fn assert_balance(account: &Account, expected: u64) {
      assert_eq!(account.balance(), expected, "the balance");
  }
  RS
  mkdir -p tests
  cat > tests/deposit.rs <<'RS'
  mod common;

  use common::{account_with, assert_balance};

  #[test]
  fn adds_to_the_balance() {
      let mut account = account_with(100);
      account.deposit(50);
      assert_balance(&account, 150);
  }

  #[test]
  fn depositing_nothing_changes_nothing() {
      let mut account = account_with(100);
      account.deposit(0);
      assert_balance(&account, 100);
  }
  RS
  cat > tests/withdraw.rs <<'RS'
  mod common;

  use bank::BankError;
  use common::account_with;

  #[test]
  fn takes_from_the_balance() {
      let mut account = account_with(100);
      account.withdraw(30).unwrap();
      assert_eq!(account.balance(), 70);
  }

  #[test]
  fn can_empty_the_account() {
      let mut account = account_with(100);
      account.withdraw(100).unwrap();
      assert_eq!(account.balance(), 0);
  }

  #[test]
  fn refuses_more_than_the_balance() {
      let mut account = account_with(100);
      assert_eq!(
          account.withdraw(101),
          Err(BankError::Insufficient {
              balance: 100,
              amount: 101
          })
      );
      assert_eq!(account.balance(), 100);
  }
  RS
  cargo test -q
```
