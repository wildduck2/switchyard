---
id: running-tests
title: "Running tests"
summary: "`cargo test` builds a test program and runs it, and the program takes options of its own, after `--`. This lesson times tests running on threads, and on one, breaks three tests that share a file and fixes them two ways, and shows what tests print, with `--show-output` and `--no-capture`. It picks tests by name, by part of a name, by module, with `--exact` and `--skip`, and lists them without running them. It ignores slow tests, with a reason, and runs them on request. And it reads the exit status when a test target fails, and runs the rest anyway with `--no-fail-fast`."
minutes: 45
objectives:
  - "Pass options to Cargo before `--` and to the test program after it"
  - "Run tests on one thread, and give tests that share a file a file each instead"
  - "Show what tests print with `--show-output` and `--no-capture`"
  - "Choose tests by name, module, `--exact` and `--skip`, list them, and ignore slow ones with a reason"
  - "Run every test target with `--no-fail-fast`, and read `cargo test`'s exit status"
sources:
  - title: The Rust Programming Language, 11.2 Controlling How Tests Are Run
    url: https://doc.rust-lang.org/book/ch11-02-running-tests.html
  - title: The rustc book, Tests
    url: https://doc.rust-lang.org/rustc/tests/index.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
  - title: The Rust Reference, Testing attributes
    url: https://doc.rust-lang.org/reference/attributes/testing.html
resources:
  - title: The rustc book, Tests, CLI arguments
    url: https://doc.rust-lang.org/rustc/tests/index.html#cli-arguments
    kind: reference
    note: "Every option the test program takes, after `--`: filters, `--exact`, `--skip`, `--list`, `--ignored`, `--include-ignored`, `--test-threads`, `--no-capture`, `--show-output`, and the ones that need nightly Rust."
---

## Two sets of options

The Book: "cargo test compiles your code in test mode and runs the resultant test binary." Some options are for Cargo, and some for that program: "you list the arguments that go to cargo test followed by the separator -- and then the ones that go to the test binary." Each has its own help, here in a new library, `options`:

```console runnable
$ cargo test --help | sed -n '1,4p'
Execute all unit and integration tests and build examples of a local package

Usage: cargo test [OPTIONS] [TESTNAME] [-- [ARGS]...]

$ cargo test -q --lib -- --help | sed -n '1,6p'
Usage: /home/learner/lab/options/target/debug/deps/options-6f20b7a94f7f42c9 [OPTIONS] [FILTERS...]

Options:
        --include-ignored 
                        Run ignored and not ignored tests
        --ignored       Run only ignored tests
```

- `cargo test --help` is Cargo's: what to build, and which tests to run. `Usage: cargo test [OPTIONS] [TESTNAME] [-- [ARGS]...]`: Cargo's options, one name to filter the tests by, then `--` and anything for the test program.
- `cargo test -q --lib -- --help` builds the library's tests and runs the program with `--help`. Its usage line names it: `target/debug/deps/options-6f20b7a94f7f42c9`, the program Cargo built. `[FILTERS...]` takes any number of names, more than Cargo's one `TESTNAME`.
- `--include-ignored` and `--ignored` are the first of its options: ignored tests are later in this lesson. The rustc book lists them all.

## Tests run on threads

The Book: "When you run multiple tests, by default they run in parallel using threads". A new library, `threads`, with three tests that each sleep for a second:

```console runnable
$ cat src/lib.rs
#[cfg(test)]
mod tests {
    use std::thread;
    use std::time::Duration;

    #[test]
    fn first() {
        thread::sleep(Duration::from_secs(1));
    }

    #[test]
    fn second() {
        thread::sleep(Duration::from_secs(1));
    }

    #[test]
    fn third() {
        thread::sleep(Duration::from_secs(1));
    }
}
$ cargo test -q --lib

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.01s

$ nproc
4
$ cat /sys/fs/cgroup/cpu.max
200000 100000
$ cargo test -q --lib -- --test-threads=1

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.01s
```

- The three tests took `2.01s`, not 3 and not 1: two ran at once, then the third.
- The rustc book: the number of threads is by default "the amount of concurrency available on the hardware as indicated by available_parallelism". `nproc` says the machine has 4 CPUs. `cpu.max` is the limit on the sandbox's group of processes: `200000 100000` is 200,000 microseconds of CPU time in each 100,000, the time of 2 CPUs. `available_parallelism` counts that limit, and the test program ran 2 threads.
- `-- --test-threads=1` runs one test at a time, and they took `3.01s`. The Book: "Running the tests using one thread will take longer than running them in parallel, but the tests won't interfere with each other if they share state."

## Tests that share a file

The Book: "you must make sure your tests don't depend on each other or on any shared state, including a shared environment, such as the current working directory or environment variables." Three tests that each write a file, then read it back:

```console runnable
$ cat src/lib.rs
use std::fs;
use std::io;

/// Writes `text` to the file at `path`, then reads the file back.
pub fn save_and_load(path: &str, text: &str) -> io::Result<String> {
    fs::write(path, text)?;
    std::thread::sleep(std::time::Duration::from_millis(100));
    fs::read_to_string(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_a_word() {
        assert_eq!(save_and_load("test-output.txt", "word").unwrap(), "word");
    }

    #[test]
    fn saves_a_line() {
        assert_eq!(
            save_and_load("test-output.txt", "a line\n").unwrap(),
            "a line\n"
        );
    }

    #[test]
    fn saves_nothing() {
        assert_eq!(save_and_load("test-output.txt", "").unwrap(), "");
    }
}
$ cargo test -q --lib

running 3 tests
. 1/3
tests::saves_a_line --- FAILED
.
failures:

---- tests::saves_a_line stdout ----

thread 'tests::saves_a_line' (139155) panicked at src/lib.rs:22:9:
assertion `left == right` failed
  left: "word"
 right: "a line\n"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::saves_a_line

test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.22s

error: test failed, to rerun pass `--lib`
$ cargo test -q --lib -- --test-threads=1

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.31s

$ cat test-output.txt
```

- `save_and_load` writes `text` to `path`, sleeps for a tenth of a second, and reads the file. The sleep stands in for slower work between the write and the read, and makes that window wide enough for the tests below to fail on every run.
- Each test saves something different to the same file, `test-output.txt`, and checks it gets it back.
- `saves_a_line` failed: `left: "word"`. It wrote `"a line\n"`, and before it read the file back, `saves_a_word`, on the other thread, wrote `"word"`. `saves_a_word` read its own `"word"` and passed. The Book: the test fails "not because the code is incorrect but because the tests have interfered with each other while running in parallel."
- With `--test-threads=1`, the three pass, one after another.
- `cat test-output.txt` prints nothing: the last test to run, `saves_nothing`, wrote an empty file. The tests run in name order: the rustc book calls it "the default alphabetical order".

The Cargo Book: "The working directory when running each unit and integration test is set to the root directory of the package the test belongs to". `test-output.txt` was in the package's folder, `~/lab/threads`. The Book's other way: "make sure each test writes to a different file". A file each:

```console runnable
$ sed -n '15,28p' src/lib.rs
    #[test]
    fn saves_a_word() {
        assert_eq!(save_and_load("word.txt", "word").unwrap(), "word");
    }

    #[test]
    fn saves_a_line() {
        assert_eq!(
            save_and_load("line.txt", "a line\n").unwrap(),
            "a line\n"
        );
    }

    #[test]
$ cargo test -q --lib

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.22s

$ ls
Cargo.lock
Cargo.toml
empty.txt
line.txt
src
target
word.txt
```

- `saves_a_word` writes `word.txt` and `saves_a_line` writes `line.txt`, and `saves_nothing` writes `empty.txt`.
- The three pass on two threads, with nothing shared.
- `ls`: the three files are left in the package's folder, next to `Cargo.toml`. A later lesson in this module gives each test a temporary directory of its own, removed when the test ends.

`--test-threads=1` makes the tests pass, and makes every run slower. A file each fixes the tests themselves.

## What tests print

The Book: "By default, if a test passes, Rust's test library captures anything printed to standard output." The Book's function that prints, and a test that passes and one that fails:

```console runnable
$ cat src/lib.rs
fn prints_and_returns_10(a: i32) -> i32 {
    println!("I got the value {a}");
    10
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn this_test_will_pass() {
        let value = prints_and_returns_10(4);
        assert_eq!(value, 10);
    }

    #[test]
    fn this_test_will_fail() {
        let value = prints_and_returns_10(8);
        assert_eq!(value, 5);
    }
}
$ cargo test -q --lib

running 2 tests
. 1/2
tests::this_test_will_fail --- FAILED

failures:

---- tests::this_test_will_fail stdout ----
I got the value 8

thread 'tests::this_test_will_fail' (139301) panicked at src/lib.rs:19:9:
assertion `left == right` failed
  left: 10
 right: 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::this_test_will_fail

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- Both tests call `prints_and_returns_10`, which prints `I got the value` and its argument.
- `---- tests::this_test_will_fail stdout ----` has `I got the value 8`: what the failing test printed, then its panic message.
- `I got the value 4` isn't anywhere. The Book: "That output has been captured." A passing test's output is thrown away.

`--show-output` shows it:

```console runnable
$ cargo test -q --lib -- --show-output

running 2 tests
. 1/2
tests::this_test_will_fail --- FAILED

successes:

---- tests::this_test_will_pass stdout ----
I got the value 4


successes:
    tests::this_test_will_pass

failures:

---- tests::this_test_will_fail stdout ----
I got the value 8

thread 'tests::this_test_will_fail' (139310) panicked at src/lib.rs:19:9:
assertion `left == right` failed
  left: 10
 right: 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::this_test_will_fail

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `successes:` comes first, with a part for each passing test: `---- tests::this_test_will_pass stdout ----` and `I got the value 4`. Then the names of the passing tests, and the failures as before.
- The rustc book: `--show-output` "Displays the stdout and stderr of successful tests after all tests have run." Output that a test prints to stderr, with `eprintln!`, is captured and shown the same way.

`--no-capture` doesn't capture at all. The tests print straight to the terminal, as they run:

```console runnable
$ cargo test --lib -- --no-capture --test-threads=1
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/printing-bc924441522f094f)

running 2 tests
test tests::this_test_will_fail ... I got the value 8

thread 'tests::this_test_will_fail' (139319) panicked at src/lib.rs:19:9:
assertion `left == right` failed
  left: 10
 right: 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
FAILED
test tests::this_test_will_pass ... I got the value 4
ok

failures:

failures:
    tests::this_test_will_fail

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `test tests::this_test_will_fail ... I got the value 8`: the line for the test started, then the test printed, then its panic message, then `FAILED`. Everything is in the order it happened.
- The first `failures:` is empty: nothing was captured, so there's nothing to show again. The second lists the names, as always.
- `--test-threads=1` keeps one test's lines together. The rustc book: `--no-capture` "allows tests to print while they are running, which can cause interleaved output if there are multiple tests running in parallel". `--show-output` waits until all tests have run, so its parts are never mixed.
- `--nocapture`, without the dash, is the older spelling: "--nocapture is a deprecated alias for --no-capture."

## Running tests by name

The Book: "You can choose which tests to run by passing cargo test the name or names of the test(s) you want to run as an argument." A new library, `filters`, with the Book's three tests:

```console runnable
$ cat src/lib.rs
pub fn add_two(a: u64) -> u64 {
    a + 2
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn add_two_and_two() {
        let result = add_two(2);
        assert_eq!(result, 4);
    }

    #[test]
    fn add_three_and_two() {
        let result = add_two(3);
        assert_eq!(result, 5);
    }

    #[test]
    fn one_hundred() {
        let result = add_two(100);
        assert_eq!(result, 102);
    }
}
$ cargo test --lib
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/filters-2150fdb2997f941c)

running 3 tests
test tests::add_three_and_two ... ok
test tests::add_two_and_two ... ok
test tests::one_hundred ... ok

test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- Three tests, all run: `0 filtered out`.

A name runs that test:

```console runnable
$ cargo test --lib one_hundred
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/filters-2150fdb2997f941c)

running 1 test
test tests::one_hundred ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s
```

- `running 1 test`, and `2 filtered out`: two tests were left out by the name.

Two names, before `--`:

```console runnable
$ cargo test --lib one_hundred add_two
error: unexpected argument 'add_two' found

Usage: cargo test [OPTIONS] [TESTNAME] [-- [ARGS]...]

For more information, try '--help'.
```

- `error: unexpected argument 'add_two' found`. Cargo takes one `TESTNAME`, as its usage line says. The Book: "We can't specify the names of multiple tests in this way".

A filter matches any part of a name, and after `--`, the test program takes several:

```console runnable
$ cargo test --lib add
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/filters-2150fdb2997f941c)

running 2 tests
test tests::add_three_and_two ... ok
test tests::add_two_and_two ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

$ cargo test --lib -- one_hundred add_two_and
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/filters-2150fdb2997f941c)

running 2 tests
test tests::one_hundred ... ok
test tests::add_two_and_two ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s
```

- `cargo test --lib add` ran the two tests with `add` in their names, and left out `one_hundred`. The Book: "any test whose name matches that value will be run."
- `cargo test --lib -- one_hundred add_two_and` gave the program two filters, and it ran the tests that match either: `one_hundred` and `add_two_and_two`. The rustc book: a filter is "any substring found in the full path of the test function".
- The Cargo Book: "The test filtering argument TESTNAME and all the arguments following the two dashes (--) are passed to the test binaries". `cargo test add` is `cargo test -- add`.

A test's name is its full path, module and all:

```console runnable
$ cargo test -q --lib tests::

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q --lib -- --skip add

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s

$ cargo test -q --lib one_hundred -- --exact

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s

$ cargo test -q --lib tests::one_hundred -- --exact

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s
```

- `tests::` matches every test in `mod tests`, all three here. The Book: "the module in which a test appears becomes part of the test's name, so we can run all the tests in a module by filtering on the module's name."
- `--skip add` leaves out the tests with `add` in their names, and ran `one_hundred`. The rustc book: "This flag may be passed multiple times."
- `--exact` makes a filter match the whole name. `one_hundred -- --exact` ran nothing, `0 passed` and `3 filtered out`, because the test's name is `tests::one_hundred`. With the full name, it ran.

`--list` prints the tests instead of running them:

```console runnable
$ cargo test -q --lib -- --list
tests::add_three_and_two: test
tests::add_two_and_two: test
tests::one_hundred: test
$ cargo test -q --lib add -- --list
tests::add_three_and_two: test
tests::add_two_and_two: test
```

- One line for each test: its name, then `: test`. The rustc book: it "Prints a list of all tests and benchmarks. Does not run any of the tests."
- With a filter, `add`, it lists only the tests the filter matches: what a run with that filter would run.

## Ignoring tests

The Book: "Sometimes a few specific tests can be very time-consuming to execute, so you might want to exclude them during most runs of cargo test." `#[ignore]` marks them. A new library, `ignoring`, with the Book's `expensive_test`, and one that needs a server:

```console runnable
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

    #[test]
    #[ignore]
    fn expensive_test() {
        // code that takes an hour to run
    }

    #[test]
    #[ignore = "needs the database server"]
    fn saves_to_the_database() {
        // code that needs a server running
    }
}
$ cargo test --lib
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/ignoring-178c7fb5352a26b9)

running 3 tests
test tests::expensive_test ... ignored
test tests::saves_to_the_database ... ignored, needs the database server
test tests::it_works ... ok

test result: ok. 1 passed; 0 failed; 2 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `#[ignore]` goes with `#[test]`. The Reference: it "can be used with the test attribute to tell the test harness to not execute that function as a test." The test is compiled all the same.
- `test tests::expensive_test ... ignored`: listed, not run.
- `#[ignore = "needs the database server"]` gives a reason, and the line shows it: `ignored, needs the database server`. The reason tells whoever reads the report why the test didn't run, and what it would need.
- The summary counts them: `1 passed; 0 failed; 2 ignored`. `cargo test` passes with tests ignored.

`--ignored` runs only the ignored tests, and `--include-ignored` runs them with the rest:

```console runnable
$ cargo test -q --lib -- --ignored

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

$ cargo test -q --lib -- --include-ignored

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q --lib -- --list --ignored
tests::expensive_test: test
tests::saves_to_the_database: test
```

- `--ignored` ran the two: `2 passed`. `it_works` counts as `1 filtered out`.
- `--include-ignored` ran all three, and nothing counts as ignored: `0 ignored`.
- `--list --ignored` lists the ignored tests, without running them.

The Book: "When you're at a point where it makes sense to check the results of the ignored tests and you have time to wait for the results, you can run cargo test -- --ignored instead."

## When a target fails

A package has a test program for each test target: the library's unit tests, each file in `tests/`, and the doc tests. The Cargo Book: "each target compiles to a special executable as aforementioned, and then is run serially." A new library, `targets`, with a unit test that fails, and an integration test in `tests/api.rs` that passes:

```console runnable
$ cat src/lib.rs tests/api.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds() {
        assert_eq!(add(2, 2), 5);
    }
}
#[test]
fn adds_from_outside() {
    assert_eq!(targets::add(1, 2), 3);
}
$ cargo test; echo "exit status: $?"
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/targets-b305e74dd2fe1c34)

running 1 test
test tests::adds ... FAILED

failures:

---- tests::adds stdout ----

thread 'tests::adds' (139667) panicked at src/lib.rs:11:9:
assertion `left == right` failed
  left: 4
 right: 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::adds

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
exit status: 101
```

- `tests/api.rs` is an integration test: a test target of its own, which uses the library from outside, as `targets::add`. The lesson on organizing tests writes them.
- The unit test `adds` failed, `left: 4` and `right: 5`, and that's the last thing `cargo test` did. `tests/api.rs` never ran, and neither did the doc tests: there's no `Running tests/api.rs` and no `Doc-tests`.
- `exit status: 101`. The Cargo Book's exit statuses: "0: Cargo succeeded." and "101: Cargo failed to complete."

`--no-fail-fast` runs every target, though one fails:

```console runnable
$ cargo test --no-fail-fast; echo "exit status: $?"
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/targets-b305e74dd2fe1c34)

running 1 test
test tests::adds ... FAILED

failures:

---- tests::adds stdout ----

thread 'tests::adds' (139675) panicked at src/lib.rs:11:9:
assertion `left == right` failed
  left: 4
 right: 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::adds

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
     Running tests/api.rs (target/debug/deps/api-70ad747cb8e7a7b1)

running 1 test
test adds_from_outside ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests targets

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: 1 target failed:
    `--lib`
exit status: 101
```

- After the library's failure, `Running tests/api.rs` ran `adds_from_outside`, and it passed. Then `Doc-tests targets`, with none to run.
- `error: 1 target failed:` and `--lib`: the targets that failed, as the option to pass to run each again.
- `exit status: 101` again: one target failed, so `cargo test` failed. `--no-fail-fast` changes how much runs, not the result.
- The Cargo Book: "Without this flag, Cargo will exit after the first executable fails. The Rust test harness will run all tests within the executable to completion, this flag only applies to the executable as a whole." Inside one program, every test runs either way: the failing test didn't stop the others in `saves_a_line`'s run.

A CI job usually wants `--no-fail-fast`: one run that reports every failure, rather than one target's at a time.

## Check yourself

```quiz
id: separator
question: "In `cargo test add -- --test-threads=1`, which program gets `--test-threads=1`?"
options:
  - text: "The test program Cargo built, which runs the tests"
    correct: true
  - text: "Cargo, which passes it on as a build option"
    why: "Cargo's options go before `--`. `--test-threads` isn't one of them: it's in `cargo test -- --help`, the program's help."
  - text: "Both: Cargo builds on one thread, and the program runs on one"
    why: "Everything after `--` goes to the test program. Cargo's build has its own `--jobs`."
explain: "\"you list the arguments that go to cargo test followed by the separator -- and then the ones that go to the test binary.\" `add` before `--` is passed to the program too, as a filter."
```

```quiz
id: why-one-thread
question: "Tests pass with `--test-threads=1`, and some fail without it. What's most likely?"
options:
  - text: "The tests share something, such as a file, and change it under each other"
    correct: true
  - text: "The test program has a bug when it runs tests on several threads"
    why: "It runs them on threads every time. What fails is tests that depend on each other: `saves_a_line` failed because `saves_a_word` wrote the same file."
  - text: "The machine has too few CPUs for the tests"
    why: "Fewer CPUs means fewer threads, and slower, not wrong. `saves_a_line` failed on two threads because of what the tests shared."
explain: "\"One solution is to make sure each test writes to a different file; another solution is to run the tests one at a time.\" The first fixes the tests; the second slows every run."
```

```quiz
id: captured
question: "A passing test calls `println!(\"total: {total}\")`. Where does `cargo test` print it?"
options:
  - text: "Nowhere, unless you pass `--show-output` or `--no-capture`"
    correct: true
  - text: "Under `---- name stdout ----` in the failures"
    why: "That part is only for failing tests. `I got the value 4`, from the test that passed, wasn't anywhere."
  - text: "On the terminal, as the test runs"
    why: "That's `--no-capture`. By default, \"Rust's test library captures anything printed to standard output.\""
explain: "A failing test's output is shown with its failure. A passing test's is thrown away, unless `--show-output` shows it after all the tests run."
```

```quiz
id: show-or-no-capture
question: "Tests run on several threads and print a lot. Which keeps each test's output together?"
options:
  - text: "`--show-output`"
    correct: true
  - text: "`--no-capture`"
    why: "It prints as the tests run, so threads' lines mix: it \"can cause interleaved output if there are multiple tests running in parallel\"."
  - text: "Neither: output is always mixed on several threads"
    why: "`--show-output` prints each test's output in a part of its own, after all the tests have run."
explain: "`--show-output` \"ensures the output is contiguous, but requires waiting for all tests to finish.\""
```

```quiz
id: filter-substring
question: "Tests `tests::add_two_and_two`, `tests::add_three_and_two` and `tests::one_hundred`. What does `cargo test two` run?"
options:
  - text: "`add_two_and_two` and `add_three_and_two`"
    correct: true
  - text: "Nothing: no test is named `two`"
    why: "A filter matches \"any substring found in the full path of the test function\", not the whole name. That's `--exact`."
  - text: "Only `add_two_and_two`"
    why: "`add_three_and_two` has `two` in it too, at the end."
explain: "`one_hundred` would be `1 filtered out`."
```

```quiz
id: exact-path
question: "`cargo test one_hundred -- --exact` ran 0 tests, though `one_hundred` is a test. Why?"
options:
  - text: "The test's full name is `tests::one_hundred`, and `--exact` matches whole names"
    correct: true
  - text: "`--exact` must come before the filter"
    why: "The order isn't the problem: the filter and `--exact` both reached the program. `tests::one_hundred -- --exact` ran 1 test."
  - text: "`--exact` is an option for Cargo, so the program didn't get it"
    why: "It's after `--`, so the program got it. It's a libtest option, in `cargo test -- --help`."
explain: "A test's name includes its modules. `--list` shows the full names."
```

```quiz
id: ignored-vs-include
question: "What's the difference between `-- --ignored` and `-- --include-ignored`?"
options:
  - text: "`--ignored` runs only the ignored tests; `--include-ignored` runs them and the rest"
    correct: true
  - text: "None: both run the ignored tests"
    why: "`--ignored` ran 2 tests and left `it_works` as `1 filtered out`. `--include-ignored` ran all 3."
  - text: "`--ignored` lists the ignored tests without running them"
    why: "That's `--list --ignored`."
explain: "\"If you want to run all tests whether they're ignored or not, you can run cargo test -- --include-ignored.\""
```

```quiz
id: ignore-reason
question: "What does `#[ignore = \"needs the database server\"]` do that `#[ignore]` doesn't?"
options:
  - text: "Prints the reason in the report: `ignored, needs the database server`"
    correct: true
  - text: "Runs the test when a database server is running"
    why: "The text is a message, and nothing checks it. The test runs with `--ignored` or `--include-ignored`, as any ignored test does."
  - text: "Makes `cargo test` warn about the ignored test"
    why: "The test is reported, `ignored`, either way, and `cargo test` still passes."
explain: "The Reference: the reason form \"provides a way to specify a reason why the test is ignored.\""
```

```quiz
id: fail-fast
question: "The unit tests fail. Without `--no-fail-fast`, what happens to the tests in `tests/`?"
options:
  - text: "They don't run: Cargo stops after the first test program that fails"
    correct: true
  - text: "They run, and only the doc tests are skipped"
    why: "There was no `Running tests/api.rs` and no `Doc-tests`: `cargo test` stopped after `--lib`."
  - text: "They run, because each test runs on its own thread"
    why: "Threads are inside one test program. Each target is a program of its own, \"run serially\", and Cargo stops at the first that fails."
explain: "\"Without this flag, Cargo will exit after the first executable fails.\" Inside one program, every test runs either way."
```

```quiz
id: exit-status
question: "With `--no-fail-fast`, one target fails and the rest pass. What's `cargo test`'s exit status?"
options:
  - text: "101"
    correct: true
  - text: "0, because `--no-fail-fast` ran everything"
    why: "It changes how much runs, not the result: `error: 1 target failed:`, and `exit status: 101`."
  - text: "1, the number of targets that failed"
    why: "Cargo's statuses are 0, \"Cargo succeeded\", and 101, \"Cargo failed to complete\"."
explain: "A CI job, or a script, reads the status: anything but 0 is a failure."
```

```command
id: list-ignored
question: "List the ignored tests, without running anything."
accept: ["cargo test -- --list --ignored", "cargo test -- --ignored --list"]
pattern: '^cargo test( -q| --lib)* -- (--list --ignored|--ignored --list)$'
placeholder: cargo test …
```

```command
id: one-thread-shown
question: "Run the tests one at a time, and show what the passing ones print."
accept: ["cargo test -- --test-threads=1 --show-output", "cargo test -- --show-output --test-threads=1"]
pattern: '^cargo test( -q)? -- (--test-threads[= ]1 --show-output|--show-output --test-threads[= ]1)$'
placeholder: cargo test …
```

## Practice

```task
id: ignore-slow
title: Ignore the slow tests
goal: |
  `~/lab/crates/primes` finds primes by trial division. Three of its five tests take no time, and two take seconds in a debug build: `primes_below_ten_million` and `a_prime_above_a_quintillion`. Don't change the code or the tests' names. Mark the two slow tests so that:

  - `cargo test` runs the three quick tests, and lists the two as ignored
  - each ignored test says why in the report, `ignored, …`
  - `cargo test -- --ignored` runs the two, and they pass
hints:
  - "`cargo test -- --list --ignored` lists the tests that are ignored, without running anything."
  - "`#[ignore]` goes under `#[test]`. `#[ignore = \"…\"]` gives a reason, which `cargo test` prints after `ignored, `."
folder: /home/learner/lab/crates/primes
setup: |
  @include shared/running-tests.sh
checks:
  - name: the two slow tests are ignored, and no others
    run: |
      cd /home/learner/lab/crates/primes || exit 1
      got=$(cargo test --offline -q --lib -- --list --ignored 2>/dev/null | LC_ALL=C sort | paste -s -d ' ')
      if [ "$got" = "tests::a_prime_above_a_quintillion: test tests::primes_below_ten_million: test" ]; then echo ok; else echo "Ignored now: ${got:-none}"; fi
    expect: ok
  - name: each ignored test gives a reason
    run: cd /home/learner/lab/crates/primes && cargo test --offline --lib 2>/dev/null | grep -c -E ' \.\.\. ignored, .'
    expect: "2"
  - name: cargo test runs the quick tests
    run: cd /home/learner/lab/crates/primes && cargo test --offline -q --lib 2>&1 | grep -E '^(error|test result)' | sed 's/; finished in .*//'
    expect: "test result: ok. 3 passed; 0 failed; 2 ignored; 0 measured; 0 filtered out"
  - name: the ignored tests pass
    run: |
      cd /home/learner/lab/crates/primes || exit 1
      cargo test --offline -q --lib -- --ignored 2>&1 | grep -E '^(error|test result)|panicked at' | sed 's/; finished in .*//'
    expect: "test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/primes
    expect: ok
solution: |
  cd /home/learner/lab/crates/primes
  cat > src/lib.rs <<'RS'
  //! Prime numbers, found by trial division.

  /// Whether `n` is prime: no number from 2 to its square root divides it.
  pub fn is_prime(n: u64) -> bool {
      if n < 2 {
          return false;
      }
      let mut divisor = 2;
      while divisor * divisor <= n {
          if n.is_multiple_of(divisor) {
              return false;
          }
          divisor += 1;
      }
      true
  }

  /// How many primes there are below `limit`.
  pub fn count_below(limit: u64) -> usize {
      (0..limit).filter(|&n| is_prime(n)).count()
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn small_primes() {
          for n in [2, 3, 5, 7, 11, 97] {
              assert!(is_prime(n), "{n} is prime");
          }
      }

      #[test]
      fn not_primes() {
          for n in [0, 1, 4, 9, 91, 100] {
              assert!(!is_prime(n), "{n} isn't prime");
          }
      }

      #[test]
      fn primes_below_a_hundred() {
          assert_eq!(count_below(100), 25);
      }

      #[test]
      #[ignore = "slow: tests ten million numbers"]
      fn primes_below_ten_million() {
          assert_eq!(count_below(10_000_000), 664_579);
      }

      #[test]
      #[ignore = "slow: a billion divisions"]
      fn a_prime_above_a_quintillion() {
          assert!(is_prime(1_000_000_000_000_000_003));
      }
  }
  RS
  cargo test -q
  cargo test -q -- --ignored
```

```task
id: group-tests
title: Tests you can run by module
goal: |
  `~/lab/crates/duration` reads and writes durations like `1h30m`, with `parse` and `format`. Its eight tests are all in `mod tests`, so there's no filter that runs the tests of one function and nothing else. Don't change the code above the tests. Move each test, name unchanged, into a module inside `tests` named after the function it tests: `tests::parse` or `tests::format`. Then:

  - `cargo test tests::parse` runs the five tests of `parse`, and fails if any of these bugs were in `parse`: the number before a unit is read from the start of the text, not from after the last unit; text left over after the last unit is ignored; the empty text is read as 0 seconds
  - `cargo test tests::format` runs the three tests of `format`, and fails if any of these bugs were in `format`: 0 is written as nothing; units that are 0 are written too, as in `1h0m5s`; each unit's count isn't taken out of the seconds left, so 5400 is `1h90m5400s`
hints:
  - "`cargo test -- --list` prints each test's full name. A test in `mod parse` inside `mod tests` is `tests::parse::hours_and_minutes`."
  - "In `mod parse`, `super` is `tests`, and `parse` is in the crate root: `use crate::parse;`."
  - "A filter matches any part of the name. `cargo test tests::parse` runs a test whose name contains `tests::parse`, and nothing else."
folder: /home/learner/lab/crates/duration
setup: |
  @include shared/running-tests.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/duration || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
  - name: the tests are in tests::parse and tests::format
    run: |
      cd /home/learner/lab/crates/duration || exit 1
      got=$(cargo test --offline -q --lib -- --list 2>/dev/null | LC_ALL=C sort | paste -s -d ' ')
      if [ "$got" = "tests::format::leaves_out_zero_units: test tests::format::writes_hours_and_minutes: test tests::format::writes_zero: test tests::parse::a_number_without_a_unit: test tests::parse::hours_and_minutes: test tests::parse::nothing_at_all: test tests::parse::seconds_only: test tests::parse::units_out_of_order: test" ]; then echo ok; else echo "The tests are: ${got:-none}"; fi
    expect: ok
  - name: cargo test tests::parse catches each bug in parse
    run: |
      cd /home/learner/lab/crates/duration || exit 1
      w=/var/cache/sy-grade/testing-duration
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib tests::parse >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "cargo test tests::parse passes when $bug"; missed=1; fi
      done <<'BUGS'
      the number is read from the start of the text
      s/let number: u64 = rest\[..at\]/let number: u64 = text[..at]/
      text after the last unit is ignored
      s/rest.is_empty().then_some(total)/Some(total)/
      the empty text is 0 seconds
      /if text.is_empty() {/,/^    }$/d
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: cargo test tests::format catches each bug in format
    run: |
      cd /home/learner/lab/crates/duration || exit 1
      w=/var/cache/sy-grade/testing-duration
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib tests::format >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "cargo test tests::format passes when $bug"; missed=1; fi
      done <<'BUGS'
      0 is written as nothing
      /if seconds == 0 {/,/^    }$/d
      units that are 0 are written too
      s/if count > 0 {/if count > 0 || !text.is_empty() {/
      the count isn't taken out of the seconds left
      /left %= size;/d
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/duration
    expect: ok
solution: |
  cd /home/learner/lab/crates/duration
  cat > src/lib.rs <<'RS'
  //! Durations written in hours, minutes and seconds: `1h30m`, `45s`.

  use std::fmt::Write;

  /// The units, largest first, with their sizes in seconds.
  const UNITS: [(char, u64); 3] = [('h', 3600), ('m', 60), ('s', 1)];

  /// The seconds in `text`: numbers each followed by a unit, `h`, `m` or `s`, in that order and each
  /// at most once, as in `1h30m` or `90s`. `None` for anything else.
  pub fn parse(text: &str) -> Option<u64> {
      if text.is_empty() {
          return None;
      }
      let mut total = 0;
      let mut rest = text;
      for (unit, size) in UNITS {
          if let Some(at) = rest.find(unit) {
              let number: u64 = rest[..at].parse().ok()?;
              total += number * size;
              rest = &rest[at + 1..];
          }
      }
      rest.is_empty().then_some(total)
  }

  /// `seconds` written the way `parse` reads it, largest unit first, without the units that are 0:
  /// `1h30m`, and `0s` for 0.
  pub fn format(seconds: u64) -> String {
      if seconds == 0 {
          return "0s".to_string();
      }
      let mut text = String::new();
      let mut left = seconds;
      for (unit, size) in UNITS {
          let count = left / size;
          if count > 0 {
              write!(text, "{count}{unit}").unwrap();
          }
          left %= size;
      }
      text
  }

  #[cfg(test)]
  mod tests {
      mod parse {
          use crate::parse;

          #[test]
          fn hours_and_minutes() {
              assert_eq!(parse("1h30m"), Some(5400));
          }

          #[test]
          fn seconds_only() {
              assert_eq!(parse("45s"), Some(45));
          }

          #[test]
          fn units_out_of_order() {
              assert_eq!(parse("30m1h"), None);
          }

          #[test]
          fn a_number_without_a_unit() {
              assert_eq!(parse("90"), None);
          }

          #[test]
          fn nothing_at_all() {
              assert_eq!(parse(""), None);
          }
      }

      mod format {
          use crate::format;

          #[test]
          fn writes_hours_and_minutes() {
              assert_eq!(format(5400), "1h30m");
          }

          #[test]
          fn writes_zero() {
              assert_eq!(format(0), "0s");
          }

          #[test]
          fn leaves_out_zero_units() {
              assert_eq!(format(3605), "1h5s");
          }
      }
  }
  RS
  cargo test -q tests::parse
  cargo test -q tests::format
```

```task
id: ci-script
title: The test script of a CI job
goal: |
  A CI job runs `~/lab/ci/test.sh FOLDER` to test the package in `FOLDER`. For now it runs `cargo test`. Change it so that it:

  - runs every test of every target, the ignored ones too, and goes on to the next target when one fails
  - runs the tests one at a time
  - shows what passing tests print
  - prints `PASS` or `FAIL` as its last line, and exits with `cargo test`'s exit status

  Three packages in `~/lab/ci` are there to try it on, and the checks run `bash test.sh` on each. `passes` passes when it's run this way, though one of its tests checks for one thread. `ignored-fails` has an ignored test that fails. In `lib-fails`, a unit test fails, and an integration test in `tests/api.rs` passes.
hints:
  - "Cargo's options go before `--`, and the test program's after: `cargo test --no-fail-fast -- --test-threads=1`."
  - "`$?` right after `cargo test` is its exit status. Save it in a variable before `echo` or `[` changes it."
  - "`bash test.sh lib-fails` should print `Running tests/api.rs` though the unit test failed."
folder: /home/learner/lab/ci
setup: |
  @include shared/running-tests-ci.sh
checks:
  - name: passes passes
    run: |
      cd /home/learner/lab/ci || exit 1
      out=$(bash test.sh /home/learner/lab/ci/passes 2>&1); s=$?
      last=$(printf '%s\n' "$out" | tail -n 1)
      if [ "$s" = 0 ] && [ "$last" = PASS ]; then echo ok; else echo "exit status $s, last line: $last"; printf '%s\n' "$out" | grep -E -A1 '^(error|---- )|panicked at' | head -12; fi
    expect: ok
    timeout: 60
  - name: what passing tests print is shown
    run: |
      cd /home/learner/lab/ci || exit 1
      bash test.sh /home/learner/lab/ci/passes 2>&1 | grep -c 'printed by a passing test$'
    expect: "1"
  - name: ignored tests run too
    run: |
      cd /home/learner/lab/ci || exit 1
      out=$(bash test.sh /home/learner/lab/ci/ignored-fails 2>&1); s=$?
      echo "exit status $s, last line: $(printf '%s\n' "$out" | tail -n 1)"
    expect: "exit status 101, last line: FAIL"
    timeout: 60
  - name: a failing target doesn't stop the others
    run: |
      cd /home/learner/lab/ci || exit 1
      out=$(bash test.sh /home/learner/lab/ci/lib-fails 2>&1); s=$?
      echo "exit status $s, last line: $(printf '%s\n' "$out" | tail -n 1)"
      printf '%s\n' "$out" | grep -o -E 'Running tests/api.rs|Doc-tests lib_fails'
    expect: |
      exit status 101, last line: FAIL
      Running tests/api.rs
      Doc-tests lib_fails
    timeout: 60
solution: |
  cd /home/learner/lab/ci
  cat > test.sh <<'SH'
  #!/bin/sh
  # test.sh FOLDER: runs every test of the package in FOLDER, the ignored ones too, one at a time,
  # and every target though one fails, shows what passing tests print, and prints PASS or FAIL last
  cd "$1" || exit 1
  cargo test --no-fail-fast -- --include-ignored --test-threads=1 --show-output
  status=$?
  if [ "$status" = 0 ]; then echo PASS; else echo FAIL; fi
  exit "$status"
  SH
  bash test.sh passes | tail -n 3
```
