---
id: property-testing
title: "Property testing"
summary: "A unit test checks the inputs you thought of. A property test states something that holds for every input, and proptest checks it on hundreds of inputs it makes up; when one fails, it shrinks the input to a small one that still fails. This lesson follows the Proptest Book's date parser through three properties: it doesn't crash, it parses every valid date, and it reads back the date it was given. Each finds a bug. It reads a failure's minimal input and its successes, keeps failing cases in `proptest-regressions`, and copies them into unit tests. It sets the number of cases and the seed, makes inputs from ranges, regular expressions, `any`, vectors and `prop_compose!`, and rejects the inputs a property doesn't apply to with `prop_assume!`."
minutes: 50
objectives:
  - "Write a property test with `proptest!`, and read its failure: the minimal failing input and the successes"
  - "Keep failing cases in `proptest-regressions`, and copy them into unit tests"
  - "Test a round trip: generate the result, write it out, and parse it back"
  - "Make inputs with ranges, regular expressions, `any`, `prop::collection::vec` and `prop_compose!`"
  - "Set the number of cases and the seed, and reject inputs with `prop_assume!`"
sources:
  - title: The Proptest Book, Introduction
    url: https://proptest-rs.github.io/proptest/intro.html
  - title: The Proptest Book, Getting started
    url: https://proptest-rs.github.io/proptest/proptest/getting-started.html
  - title: The Proptest Book, Failure persistence
    url: https://proptest-rs.github.io/proptest/proptest/failure-persistence.html
  - title: The Proptest Book, Configuring the number of tests cases required
    url: https://proptest-rs.github.io/proptest/proptest/tutorial/config.html
  - title: The Proptest Book, Shrinking basics
    url: https://proptest-rs.github.io/proptest/proptest/tutorial/shrinking-basics.html
  - title: proptest 1.12.0 on docs.rs
    url: https://docs.rs/proptest/1.12.0/proptest/
resources:
  - title: proptest 1.12.0, Config
    url: https://docs.rs/proptest/1.12.0/proptest/test_runner/struct.Config.html
    kind: reference
    note: "Every setting of a property test, with the environment variable that changes it: `cases`, `max_global_rejects`, `failure_persistence`, `rng_seed` and the others."
---

## Tests that make up their inputs

The Proptest Book: "Property testing is a system of testing code by checking that certain properties of its output or behaviour are fulfilled for all inputs. These inputs are generated automatically, and, critically, when a failing input is found, the input is automatically reduced to a minimal test case." A property is something like: the function doesn't panic, or reading what was written gives back what was written. It doesn't replace the tests you write by hand: "Property testing is best used to complement traditional unit testing (i.e., using specific inputs chosen by hand). Traditional tests can test specific known edge cases, simple inputs, and inputs that were known in the past to reveal bugs, whereas property tests will search for more complicated inputs that cause problems."

proptest is a crate, and the tests are its only user, so it's a dev-dependency. A new library, `dates`:

```console runnable
$ cargo add --dev proptest --offline
      Adding proptest v1.12.0 to dev-dependencies
             Features:
             + bit-set
             + fork
             + regex-syntax
             + rusty-fork
             + std
             + tempfile
             + timeout
             - alloc
             - atomic64bit
             - attr-macro
             - default-code-coverage
             - f16
             - handle-panics
             - hardware-rng
             - no_std
             - proptest-macro
             - unstable
             - x86
     Locking 50 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "dates"
version = "0.1.0"
edition = "2024"

[dependencies]

[dev-dependencies]
proptest = "1.12.0"
```

- `cargo add --dev` wrote it under `[dev-dependencies]`: it's compiled for tests, examples and benchmarks, and not for the library itself.
- `Features:` lists the crate's features, `+` for the ones that are on: proptest's default features, and the ones they turn on. This lesson needs no others.
- `--offline` keeps Cargo off the network: proptest is already downloaded in the sandbox.

## A parser with tests that pass

The Proptest Book's example, a function that reads a date written `YYYY-MM-DD`: "We're not going to worry about validating the date, any triple of integers is fine." It has a unit test, with four strings it should reject and one it should read:

```console runnable
$ cat src/lib.rs
pub fn parse_date(s: &str) -> Option<(u32, u32, u32)> {
    if 10 != s.len() {
        return None;
    }
    if "-" != &s[4..5] || "-" != &s[7..8] {
        return None;
    }

    let year = &s[0..4];
    let month = &s[6..7];
    let day = &s[8..10];

    year.parse::<u32>().ok().and_then(|y| {
        month
            .parse::<u32>()
            .ok()
            .and_then(|m| day.parse::<u32>().ok().map(|d| (y, m, d)))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_date() {
        assert_eq!(None, parse_date("2017-06-1"));
        assert_eq!(None, parse_date("2017-06-170"));
        assert_eq!(None, parse_date("2017006-17"));
        assert_eq!(None, parse_date("2017-06017"));
        assert_eq!(Some((2017, 6, 17)), parse_date("2017-06-17"));
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The test passes. The Book: "Tests pass, deploy to production! But now your application starts crashing, and people are upset that you moved Christmas to February."

## The first property: it doesn't crash

"But before correctness, there's actually an even simpler property to test: The function should not crash." Whatever string it's given, `parse_date` should return, `None` or `Some`, and not panic:

```console runnable
$ sed -n '22,43p' src/lib.rs
mod tests {
    use super::*;
    use proptest::prelude::*;

    #[test]
    fn test_parse_date() {
        assert_eq!(None, parse_date("2017-06-1"));
        assert_eq!(None, parse_date("2017-06-170"));
        assert_eq!(None, parse_date("2017006-17"));
        assert_eq!(None, parse_date("2017-06017"));
        assert_eq!(Some((2017, 6, 17)), parse_date("2017-06-17"));
    }

    proptest! {
        #[test]
        fn doesnt_crash(s in "\\PC*") {
            parse_date(&s);
        }
    }
}
$ cargo test -q --lib

running 2 tests
. 1/2
tests::doesnt_crash --- FAILED

failures:

---- tests::doesnt_crash stdout ----

thread 'tests::doesnt_crash' (188373) panicked at src/lib.rs:5:17:
start byte index 4 is not a char boundary; it is inside '𛰬' (bytes 3..7 of string)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'tests::doesnt_crash' (188373) panicked at src/lib.rs:5:17:
start byte index 4 is not a char boundary; it is inside '𛰬' (bytes 3..7 of string)

…
proptest: Saving this and future failures in /home/learner/lab/dates/proptest-regressions/lib.txt
proptest: If this test was run on a CI system, you may wish to add the following line to your copy of the file. (You may need to create it.)
cc 3852a8444ad0c95a2770ae2a284a0d49326b2ac826f9ff7a010af6e1275e3e05

thread 'tests::doesnt_crash' (188373) panicked at src/lib.rs:35:5:
Test failed: start byte index 4 is not a char boundary; it is inside '𛰀' (bytes 3..7 of string).
minimal failing input: s = "®A𛰀ཉ"
	successes: 21
	local rejects: 0
	global rejects: 0



failures:
    tests::doesnt_crash

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `proptest!` holds one or more test functions. Its documentation: "define one or more functions without return type normally, except instead of putting `: type` after each parameter, write `in strategy`, where `strategy` is an expression evaluating to some `Strategy`." A strategy is what makes the inputs. `s in "\\PC*"` makes strings: a string literal is a regular expression, and `s` is a string it matches. `\PC` is any character that isn't a control character, and `*` any number of them.
- `use proptest::prelude::*;` brings in `proptest!` and the other names this lesson uses.
- The test calls `parse_date` and throws its result away. It fails if `parse_date` panics.

It failed: `start byte index 4 is not a char boundary`. `&s[4..5]` takes the bytes from 4 to 5, and in the string proptest made, byte 4 was inside a character of 4 bytes. A `&str` can only be cut between characters.

- The two `panicked at src/lib.rs:5:17` messages, and the ones that `…` stands for, are proptest trying smaller inputs. Each one that still fails panics again, and Rust prints each panic.
- `proptest: Saving this and future failures in …/proptest-regressions/lib.txt`: the failure was saved, in the next section.
- `minimal failing input: s = "®A𛰀ཉ"` is what shrinking left. The first string that failed had other characters: its panic names `𛰬`. Each step made the string simpler and kept it failing: it has 10 bytes, so it gets past the length check, and a character across byte 4. Shrinking keeps an input inside its strategy: "Note that shrinking never shrinks a value to something outside the range the strategy describes."
- `successes: 21`: 21 inputs passed before one failed. Your run makes other strings, and finds another minimal input, with the same message.
- `local rejects` and `global rejects` count inputs that were thrown away without being tested. None were; `prop_assume!`, below, rejects some.

## The regressions file

"If we look at the top directory after the test fails, we'll see a new proptest-regressions directory, which contains some files corresponding to source files containing failing test cases."

```console runnable
$ ls
Cargo.lock
Cargo.toml
proptest-regressions
src
target
$ cat proptest-regressions/lib.txt
# Seeds for failure cases proptest has generated in the past. It is
# automatically read and these particular cases re-run before any
# novel cases are generated.
#
# It is recommended to check this file in to source control so that
# everyone who runs the test benefits from these saved cases.
cc 3852a8444ad0c95a2770ae2a284a0d49326b2ac826f9ff7a010af6e1275e3e05 # shrinks to s = "®A𛰀ཉ"
$ cargo test -q --lib

running 2 tests
. 1/2
tests::doesnt_crash --- FAILED

failures:

---- tests::doesnt_crash stdout ----

thread 'tests::doesnt_crash' (188387) panicked at src/lib.rs:5:17:
start byte index 4 is not a char boundary; it is inside '𛰬' (bytes 3..7 of string)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'tests::doesnt_crash' (188387) panicked at src/lib.rs:5:17:
start byte index 4 is not a char boundary; it is inside '𛰬' (bytes 3..7 of string)

…

thread 'tests::doesnt_crash' (188387) panicked at src/lib.rs:35:5:
Test failed: start byte index 4 is not a char boundary; it is inside '𛰀' (bytes 3..7 of string).
minimal failing input: s = "®A𛰀ཉ"
	successes: 0
	local rejects: 0
	global rejects: 0



failures:
    tests::doesnt_crash

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `proptest-regressions/lib.txt` is named after `src/lib.rs`, the file the test is in. The Proptest Book: "By default, when Proptest finds a failing test case, it persists that failing case in a file named after the source containing the failing test, but in a separate directory tree rooted at proptest-regressions."
- `cc 3852…` is the saved case, and `# shrinks to s = "®A𛰀ཉ"` is a comment, for you. The `cc` line holds the seed the failing input was made from, not the input: "The other option is to store the seed that was used to produce the failing test case. This approach requires no support from the strategy or the produced value."
- The second run shows `successes: 0`. The header says why: "It is automatically read and these particular cases re-run before any novel cases are generated." The saved seed made the same string as before, with `𛰬` in it, which failed first, and proptest shrank it again to the same minimal input. "This ensures that the test will not fail on one run and then spuriously pass on the next".

The Book: "It is recommended to check these files in to your source control so that other test runners (e.g., collaborators or a CI system) also replay these cases." With Git, that's `git add proptest-regressions`.

## The failing case, as a unit test

"The next thing we should do is copy the failing case to a traditional unit test since it has exposed a bug not similar to what we've tested in the past." A unit test runs that input every time, under a name that says what it's for, whatever happens to the seeds: if the strategy changes, a saved seed makes another input. Then the fix: "In the interest of making the code changes as small as possible, we'll just check that the string is ASCII and reject anything that isn't."

```console runnable
$ sed -n '1,10p' src/lib.rs
pub fn parse_date(s: &str) -> Option<(u32, u32, u32)> {
    if 10 != s.len() {
        return None;
    }
    // NEW: Ignore non-ASCII strings so we don't need to deal with Unicode.
    if !s.is_ascii() {
        return None;
    }
    if "-" != &s[4..5] || "-" != &s[7..8] {
        return None;
$ sed -n '40,43p' src/lib.rs
    fn test_unicode_gibberish() {
        assert_eq!(None, parse_date("aAௗ0㌀0"));
    }

$ cargo test -q --lib

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
```

- `!s.is_ascii()` returns `None` for a string with any character that isn't ASCII. In an ASCII string, each character is one byte, so every byte index is between two characters.
- `test_unicode_gibberish` is the Book's case, `aAௗ0㌀0`: its minimal input, the same bug with other characters.
- 3 passed: the unit test, `test_parse_date`, and `doesnt_crash`, whose saved case passes now and stays in the file as a case to try first.

## Every valid date parses

"Another property we want from our code is that it parses every valid date." The strategy is a regular expression for the format, and the test unwraps what `parse_date` returns:

```console runnable
$ sed -n '51,54p' src/lib.rs
        fn parses_all_valid_dates(s in "[0-9]{4}-[0-9]{2}-[0-9]{2}") {
            parse_date(&s).unwrap();
        }
    }
$ cargo test -q --lib

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
```

`[0-9]{4}-[0-9]{2}-[0-9]{2}` makes strings of four digits, a dash, two digits, a dash, two digits. The Book: "The thing to the right-hand side of in is actually a regular expression, and s is chosen from strings which match it." The test passes: no string of that format returns `None`.

## A round trip

The last property is that dates are read correctly. "Now, we can't do this by generating strings — we'd end up just reimplementing the date parser in the test! Instead, we start from the expected output, generate the string, and check that it gets parsed back." The inputs are the three numbers; the test writes them as a date, parses it, and compares:

```console runnable
$ sed -n '56,61p' src/lib.rs
        fn parses_date_back_to_original(y in 0u32..10000, m in 1u32..13, d in 1u32..32) {
            println!("y = {}, m = {}, d = {}", y, m, d);
            let (y2, m2, d2) = parse_date(&format!("{:04}-{:02}-{:02}", y, m, d)).unwrap();
            prop_assert_eq!((y, m, d), (y2, m2, d2));
        }
    }
$ cargo test -q --lib

running 5 tests
. 1/5
tests::parses_date_back_to_original --- FAILED
...
failures:

---- tests::parses_date_back_to_original stdout ----
y = 1351, m = 10, d = 27
y = 675, m = 10, d = 27
y = 337, m = 10, d = 27
y = 168, m = 10, d = 27
y = 84, m = 10, d = 27
y = 42, m = 10, d = 27
y = 21, m = 10, d = 27
y = 10, m = 10, d = 27
y = 5, m = 10, d = 27
y = 2, m = 10, d = 27
y = 1, m = 10, d = 27
y = 0, m = 10, d = 27
y = 0, m = 5, d = 27
y = 0, m = 8, d = 27
y = 0, m = 9, d = 27
y = 0, m = 10, d = 27
y = 0, m = 10, d = 14
y = 0, m = 10, d = 7
y = 0, m = 10, d = 4
y = 0, m = 10, d = 2
y = 0, m = 10, d = 1

thread 'tests::parses_date_back_to_original' (188740) panicked at src/lib.rs:44:5:
Test failed: assertion failed: `(left == right)` 
  left: `(0, 10, 1)`,
 right: `(0, 0, 1)` at src/lib.rs:59.
minimal failing input: y = 0, m = 10, d = 1
	successes: 0
	local rejects: 0
	global rejects: 0

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::parses_date_back_to_original

test result: FAILED. 4 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s

error: test failed, to rerun pass `--lib`
```

- `y in 0u32..10000` is a strategy too: an integer range makes integers in it. `m in 1u32..13` makes months, 1 to 12, and `d in 1u32..32` days.
- `{:04}` writes `y` with at least 4 digits, padded with zeros, and `{:02}` writes `m` and `d` with 2: 7 is `07`.
- `prop_assert_eq!` is `assert_eq!` for property tests. Its documentation: "Similar to `assert!` from std, but returns a test failure instead of panicking if the condition fails". So there's no panic message for each case it shrinks, unlike `doesnt_crash`'s.
- The `println!` shows every input the test was run with. A test's output is shown when it fails, so here it shows how proptest shrank the input.

`left: (0, 10, 1)` is what the test made, and `right: (0, 0, 1)` what `parse_date` read: the month came back as 0. In the trace:

- The first input, `1351-10-27`, failed. Proptest halved `y` until it was 0, and each one failed.
- Then it tried `m = 5`, which passed, so it went back up: 8 and 9 passed, 10 failed. 10 is the smallest month that fails.
- Then it halved `d` to 1, the smallest the range allows.

The Book reads its own trace: "we can say with reasonable confidence that the year and day parts don't come into the picture since both were reduced to the minimum allowable input. The month input was not, but was reduced to 10. This means we can infer that there's something special about 10 that doesn't hold for 9. In this case, that "special something" is being two digits wide."

## One file for every test

The test failed on its first input, `successes: 0`. Run it on its own, and look at the regressions file:

```console runnable
$ cat proptest-regressions/lib.txt
# Seeds for failure cases proptest has generated in the past. It is
# automatically read and these particular cases re-run before any
# novel cases are generated.
#
# It is recommended to check this file in to source control so that
# everyone who runs the test benefits from these saved cases.
cc 3852a8444ad0c95a2770ae2a284a0d49326b2ac826f9ff7a010af6e1275e3e05 # shrinks to s = "®A𛰀ཉ"
$ cargo test -q --lib parses_date_back

running 1 test
tests::parses_date_back_to_original --- FAILED

failures:

---- tests::parses_date_back_to_original stdout ----
y = 1351, m = 10, d = 27
y = 675, m = 10, d = 27
y = 337, m = 10, d = 27
y = 168, m = 10, d = 27
y = 84, m = 10, d = 27
y = 42, m = 10, d = 27
y = 21, m = 10, d = 27
y = 10, m = 10, d = 27
y = 5, m = 10, d = 27
y = 2, m = 10, d = 27
y = 1, m = 10, d = 27
y = 0, m = 10, d = 27
y = 0, m = 5, d = 27
y = 0, m = 8, d = 27
y = 0, m = 9, d = 27
y = 0, m = 10, d = 27
y = 0, m = 10, d = 14
y = 0, m = 10, d = 7
y = 0, m = 10, d = 4
y = 0, m = 10, d = 2
y = 0, m = 10, d = 1

thread 'tests::parses_date_back_to_original' (188752) panicked at src/lib.rs:44:5:
Test failed: assertion failed: `(left == right)` 
  left: `(0, 10, 1)`,
 right: `(0, 0, 1)` at src/lib.rs:59.
minimal failing input: y = 0, m = 10, d = 1
	successes: 0
	local rejects: 0
	global rejects: 0

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::parses_date_back_to_original

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 4 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- The file still has one line, the seed `doesnt_crash` saved.
- The trace is the same as before, input for input, from `1351-10-27`. New inputs come from a random seed, so they'd change from run to run. These don't: `1351-10-27` was made from the saved seed.

The Proptest Book: "Note that, by default, all tests in the same crate will share that one persistence file." Every test replays every seed in it, before it makes new inputs. A seed made for `doesnt_crash`'s strings gives three numbers in this test: "If the strategy in use differs from the one used to produce failing case that was persisted, the seed may or may not produce the problematic value, but nonetheless produces a valid value." Its month was 10, which fails. The failure was replayed, so nothing new was saved.

## The fix

`&s[6..7]` is one character of the month, the second: for `10`, it's `0`. The month is bytes 5 and 6, `&s[5..7]`. And as the Book says, "this failing case was added to the failure persistence file, and we should add this as its own unit test":

```rust
#[test]
fn test_october_first() {
    assert_eq!(Some((0, 10, 1)), parse_date("0000-10-01"));
}
```

```console runnable
$ sed -n '14,14p' src/lib.rs
    let month = &s[5..7];
$ cargo test --lib
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.01s
     Running unittests src/lib.rs (target/debug/deps/dates-4ca2d94b4e299a6a)

running 6 tests
test tests::parses_all_valid_dates ... ok
test tests::parses_date_back_to_original ... ok
test tests::test_october_first ... ok
test tests::test_parse_date ... ok
test tests::test_unicode_gibberish ... ok
test tests::doesnt_crash ... ok

test result: ok. 6 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
```

The `println!` is gone, and the 6 tests pass: 3 unit tests and 3 properties.

## How many cases

A test with no failure ran how many inputs? A property that prints each one:

```console runnable
$ cat src/lib.rs
#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    proptest! {
        #[test]
        fn counts(x in any::<u8>()) {
            println!("case {x}");
        }
    }
}
$ cargo test -q --lib -- --nocapture | grep -c '^case'
256
$ PROPTEST_CASES=10 cargo test -q --lib -- --nocapture | grep -c '^case'
10
```

- `any::<u8>()` makes any `u8`. More on `any` below.
- `-- --nocapture` shows what passing tests print, and `grep -c '^case'` counts the lines.
- 256 by default, and `PROPTEST_CASES=10` makes it 10. proptest's `Config.cases`: "The number of successful test cases that must execute for the test as a whole to pass. This does not include implicitly-replayed persisted failing cases. The default is 256, which can be overridden by setting the `PROPTEST_CASES` environment variable."

The number can also be written in the code, for every test in a `proptest!` block, with `#![proptest_config(…)]` as its first line:

```console runnable
$ sed -n '5,11p' src/lib.rs
    proptest! {
        #![proptest_config(ProptestConfig::with_cases(1000))]
        #[test]
        fn counts(x in any::<u8>()) {
            println!("case {x}");
        }
    }
$ cargo test -q --lib -- --nocapture | grep -c '^case'
1000
```

`ProptestConfig::with_cases(1000)` "Constructs a `Config` only differing from the `default()` in the number of test cases required to pass the test successfully."

## The seed

Five cases, twice, then with a seed, twice:

```console runnable
$ PROPTEST_CASES=5 cargo test -q --lib -- --nocapture | grep '^case' | paste -s -d ' '
case 65 case 2 case 227 case 139 case 211
$ PROPTEST_CASES=5 cargo test -q --lib -- --nocapture | grep '^case' | paste -s -d ' '
case 78 case 212 case 79 case 237 case 95
$ PROPTEST_CASES=5 PROPTEST_RNG_SEED=42 cargo test -q --lib -- --nocapture | grep '^case' | paste -s -d ' '
case 18 case 67 case 192 case 124 case 75
$ PROPTEST_CASES=5 PROPTEST_RNG_SEED=42 cargo test -q --lib -- --nocapture | grep '^case' | paste -s -d ' '
case 18 case 67 case 192 case 124 case 75
```

- The first two runs made different values. `Config.rng_seed` is "Seed used for the RNG. Set by using the PROPTEST_RNG_SEED environment variable", and "If the environment variable is undefined, a random seed is generated (this is the default option)."
- With `PROPTEST_RNG_SEED=42`, the two runs made the same five values. A fixed seed makes a run repeatable: the checks of this lesson's practice tasks use `PROPTEST_RNG_SEED=1`, so that they give the same answer each time.

## Inputs that rarely come up

A property of division: `x / y * y + x % y` is `x`, for whole numbers. `any::<u32>()` makes any `u32`:

```console runnable
$ cat src/lib.rs
#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    proptest! {
        #[test]
        fn quotient_and_remainder(x in any::<u32>(), y in any::<u32>()) {
            prop_assert_eq!(x / y * y + x % y, x);
        }
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

It passed. And yet `y` can be 0, and dividing by 0 panics. `y` takes one of 4,294,967,296 values, and 256 cases almost never draw 0. `any` makes values spread over the whole type: "Generates a `Strategy` producing `Arbitrary` values of `A`." A strategy decides what the test sees, and a bug that needs a rare value hides from a broad one. With `y` from `0u32..10`:

```console runnable
$ sed -n '7,9p' src/lib.rs
        fn quotient_and_remainder(x in any::<u32>(), y in 0u32..10) {
            prop_assert_eq!(x / y * y + x % y, x);
        }
$ cargo test -q --lib

running 1 test
tests::quotient_and_remainder --- FAILED

failures:

---- tests::quotient_and_remainder stdout ----

thread 'tests::quotient_and_remainder' (190053) panicked at src/lib.rs:8:29:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'tests::quotient_and_remainder' (190053) panicked at src/lib.rs:8:29:
attempt to divide by zero

…
proptest: Saving this and future failures in /home/learner/lab/props/proptest-regressions/lib.txt
proptest: If this test was run on a CI system, you may wish to add the following line to your copy of the file. (You may need to create it.)
cc 9d00b6a182b277d825f1116406c4ab1cf6dd9b95c144287a7deff17772566071

thread 'tests::quotient_and_remainder' (190053) panicked at src/lib.rs:5:5:
Test failed: attempt to divide by zero.
minimal failing input: x = 0, y = 0
	successes: 14
	local rejects: 0
	global rejects: 0



failures:
    tests::quotient_and_remainder

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `attempt to divide by zero` at `src/lib.rs:8:29`, the `x / y`. The panic is printed at each step of shrinking: it's a panic, not a `prop_assert_eq!` failure.
- `minimal failing input: x = 0, y = 0`: `x` doesn't matter, so it shrank to 0, and `y` is the 0.

## Inputs a property doesn't apply to

The property is only true when `y` isn't 0. `prop_assume!` says so: "Rejects the test input if assumptions are not met."

```console runnable
$ sed -n '7,10p' src/lib.rs
        fn quotient_and_remainder(x in any::<u32>(), y in 0u32..10) {
            prop_assume!(y != 0);
            prop_assert_eq!(x / y * y + x % y, x);
        }
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- When `y` is 0, `prop_assume!(y != 0)` returns from the test, and the input is rejected: it doesn't count as a case, passed or failed. proptest makes another.
- Rejected inputs are counted, the `global rejects` of a failure report. `Config.max_global_rejects`: "The maximum number of combined inputs that may be rejected before the test as a whole aborts. The default is 1024". A property that rejects most of its inputs fails for that reason.
- A strategy that only makes valid inputs, `y in 1u32..10`, wastes none. `prop_assume!` is for conditions that a strategy can't express easily.

## Vectors

`prop::collection::vec(element, size)` makes vectors: "Create a strategy to generate `Vec`s containing elements drawn from `element` and with a size range given by `size`." `largest` has a bug, and the property is what "largest" means: it's one of the values, and no value is above it.

```console runnable
$ cat src/lib.rs
/// The largest of `values`, or `None` if there are none.
pub fn largest(values: &[i32]) -> Option<i32> {
    if values.is_empty() {
        return None;
    }
    let mut max = 0;
    for &v in values {
        if v > max {
            max = v;
        }
    }
    Some(max)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    proptest! {
        #[test]
        fn largest_is_one_of_them(values in prop::collection::vec(any::<i32>(), 1..20)) {
            let max = largest(&values).unwrap();
            prop_assert!(values.contains(&max));
            prop_assert!(values.iter().all(|&v| v <= max));
        }
    }
}
$ cargo test -q --lib

running 1 test
tests::largest_is_one_of_them --- FAILED

failures:

---- tests::largest_is_one_of_them stdout ----
proptest: Saving this and future failures in /home/learner/lab/props/proptest-regressions/lib.txt
proptest: If this test was run on a CI system, you may wish to add the following line to your copy of the file.
cc db8245c2a5b539a87cd2d9d8571f956afbbd21d37710f093453adfee62510167

thread 'tests::largest_is_one_of_them' (190264) panicked at src/lib.rs:20:5:
Test failed: assertion failed: values.contains(&max) at src/lib.rs:24.
minimal failing input: values = [
    -1,
]
	successes: 4
	local rejects: 0
	global rejects: 0

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::largest_is_one_of_them

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `vec(any::<i32>(), 1..20)` makes vectors of 1 to 19 `i32`s. `largest` of an empty vector is `None`, which the property doesn't cover.
- `assertion failed: values.contains(&max)`: `largest` returned a value that isn't in the vector.
- `minimal failing input: values = [-1]`. Shrinking made the vector shorter, and the value closer to 0. `max` starts at 0, and a vector of negative numbers has nothing above it: `largest(&[-1])` is `Some(0)`. `[-1]` is the smallest input with that bug, and it says what the bug is.
- No panic for each step of shrinking: `prop_assert!` returns a failure. Its documentation: "the Rust runtime implicitly prints every panic to stderr by default (including a backtrace if enabled), which can make test failures unnecessarily noisy. By using `prop_assert!` instead, the only output on a failing test case is the final panic including the minimal test case."

## Strategies for your own types

A test of a type wants values of it. `prop_compose!` defines a function that returns a strategy: "In the first, you define a function with two argument lists. The first argument list uses the usual syntax and becomes exactly the argument list of the defined function. The second argument list uses the `in strategy` syntax as with `proptest!`, and is used to generate the other inputs for the function." A time of day, with a round trip through `to_string` and `parse_time`:

```console runnable
$ cat src/lib.rs
use std::fmt;

/// A time of day, to the minute.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Time {
    pub hour: u32,
    pub minute: u32,
}

impl fmt::Display for Time {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:02}:{:02}", self.hour, self.minute)
    }
}

/// Reads a time written as `HH:MM`.
pub fn parse_time(text: &str) -> Option<Time> {
    let (hour, minute) = text.split_once(':')?;
    let (hour, minute) = (hour.parse().ok()?, minute.parse().ok()?);
    (hour < 24 && minute < 60).then_some(Time { hour, minute })
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    prop_compose! {
        fn time()(hour in 0..24u32, minute in 0..60u32) -> Time {
            Time { hour, minute }
        }
    }

    proptest! {
        #[test]
        fn reads_what_it_writes(t in time()) {
            prop_assert_eq!(parse_time(&t.to_string()), Some(t));
        }
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `fn time()(hour in 0..24u32, minute in 0..60u32) -> Time`: the first list is empty, and the second draws an hour and a minute. The body makes a `Time` of them. "the final return type of the function is `impl Strategy<Value = $type>`", a strategy for `Time`.
- `t in time()` uses it as any other strategy.
- Only valid times are made: the ranges are those of a real hour and minute. Shrinking keeps them valid too, so a failure is always a real time.

## Properties worth testing

The properties of this lesson, and the shape of each:

- It doesn't crash: any input, no check but returning. `doesnt_crash`.
- Every valid input is accepted: inputs made to be valid. `parses_all_valid_dates`.
- A round trip: make the value, write it out, read it back, compare. `parses_date_back_to_original` and `reads_what_it_writes`. It checks reading without writing a second parser in the test.
- What the result means: `largest` is one of the values and none is above it. The test says what's true of the answer, not what the answer is.
- A law, true of any values: `x / y * y + x % y == x`.

Each property is checked on 256 inputs, and the unit tests keep the cases that once failed.

## Check yourself

```quiz
id: successes-zero
question: "A property test fails with `successes: 0`, and `proptest-regressions/lib.txt` has a `cc` line. What most likely failed?"
options:
  - text: "A saved case, replayed before any new input"
    correct: true
  - text: "Nothing ran: proptest found no inputs"
    why: "A failure report has a minimal failing input, so an input ran and failed. `successes` counts the inputs that passed before it."
  - text: "The test failed to compile"
    why: "A test that doesn't compile never reaches proptest's report. `cargo test` stops with a compiler error."
explain: "Saved cases are \"re-run before any novel cases are generated\", and they don't count as cases. The first one failed."
```

```quiz
id: what-cc-stores
question: "What does a `cc` line in `proptest-regressions` store?"
options:
  - text: "The seed the failing input was made from"
    correct: true
  - text: "The failing input itself"
    why: "The input is in the comment after `#`, for you to read. Proptest makes the input again from the seed: \"This approach requires no support from the strategy or the produced value.\""
  - text: "A hash of the test's source code"
    why: "Every test in the crate replays every line of the file, whatever its code: `parses_date_back_to_original` replayed the seed `doesnt_crash` saved."
explain: "From the same strategy, the seed makes the same input. From another, it \"may or may not produce the problematic value, but nonetheless produces a valid value.\""
```

```quiz
id: minimal-input
question: "A round trip fails with `minimal failing input: y = 0, m = 10, d = 1`, from `y in 0u32..10000, m in 1u32..13, d in 1u32..32`. What does it say?"
options:
  - text: "The year and the day don't matter, and 10 is the smallest month that fails"
    correct: true
  - text: "Only the date 0000-10-01 fails"
    why: "It's the smallest of the inputs that fail. The first one that failed was `1351-10-27`."
  - text: "Months above 10 pass"
    why: "Shrinking looks for a smaller failing input, and doesn't try the larger ones. 11 and 12 fail too: they're two digits wide."
explain: "`y` and `d` shrank to the smallest values of their ranges, so they aren't part of the bug. `m` stopped at 10: 9 passed."
```

```quiz
id: prop-assert-quiet
question: "Why does `prop_assert!` print less than `assert!` when a property fails?"
options:
  - text: "It returns a failure instead of panicking, so the inputs that fail while shrinking print no panic message"
    correct: true
  - text: "It shrinks fewer inputs"
    why: "Shrinking is the same: \"Both panicking via `assert!` and returning a test case failure have the same effect as far as proptest is concerned\"."
  - text: "It hides the minimal failing input"
    why: "\"the only output on a failing test case is the final panic including the minimal test case.\""
explain: "The Rust runtime prints every panic. `doesnt_crash` and the division printed one for each input that failed while shrinking."
```

```quiz
id: any-misses-zero
question: "`quotient_and_remainder(x in any::<u32>(), y in any::<u32>())` passed, but dividing by 0 panics. Why didn't it fail?"
options:
  - text: "256 cases from 4,294,967,296 values almost never draw 0"
    correct: true
  - text: "proptest never makes 0"
    why: "With `y in 0u32..10`, it made 0 within 15 cases."
  - text: "`prop_assert_eq!` catches the panic"
    why: "A panic in the test fails it: `attempt to divide by zero` did, with the smaller range."
explain: "A property test only sees what its strategy makes. A narrow range, or `prop_assume!`, decides which inputs matter."
```

```quiz
id: assume-or-strategy
question: "A property only holds when `y` isn't 0. Which is better: `y in 0u32..10` with `prop_assume!(y != 0)`, or `y in 1u32..10`?"
options:
  - text: "`y in 1u32..10`: every input is tested, and none is rejected"
    correct: true
  - text: "`prop_assume!`: rejected inputs count as passed cases"
    why: "A rejected input doesn't count as a case. proptest makes another, and too many rejects abort the test."
  - text: "They're the same in every way"
    why: "They test the same inputs, but `prop_assume!` throws away about one in ten, and counts them as rejects."
explain: "`prop_assume!` is for conditions a strategy can't express easily."
```

```quiz
id: round-trip-why
question: "Why does the round trip make the three numbers, and not date strings?"
options:
  - text: "From a string, the test would need a second date parser to know the right answer"
    correct: true
  - text: "proptest can't make strings that look like dates"
    why: "`parses_all_valid_dates` made them, with `\"[0-9]{4}-[0-9]{2}-[0-9]{2}\"`."
  - text: "Numbers shrink and strings don't"
    why: "Strings shrink too: `doesnt_crash`'s did, to `\"®A𛰀ཉ\"`."
explain: "\"Instead, we start from the expected output, generate the string, and check that it gets parsed back.\""
```

```command
id: more-cases
question: "Run the tests with 10000 cases for each property that doesn't set its own number."
accept: [PROPTEST_CASES=10000 cargo test]
pattern: '^PROPTEST_CASES=10000 cargo test( -q)?$'
placeholder: … cargo test
```

```command
id: fixed-seed
question: "Run the tests with the seed 7, so that a second run makes the same inputs."
accept: [PROPTEST_RNG_SEED=7 cargo test]
pattern: '^PROPTEST_RNG_SEED=7 cargo test( -q)?$'
placeholder: … cargo test
```
## Practice

Each package has proptest in its `[dev-dependencies]` already. A check runs your property tests with a fixed seed, `PROPTEST_RNG_SEED=1`, so that it gives the same answer each time: with another seed, the cases are different.

```task
id: round-trip
title: A round trip
goal: |
  `~/lab/crates/rle` encodes text by runs, `aaab` as `3a1b`, with `encode`, and decodes it with `decode`. Don't change the code. In `mod tests`, write a property test, `round_trip`, in a `proptest!` block: for any text without digits, `decode(&encode(&text))` is `Some(text)`. It passes, and fails if any of these bugs were in the code:

  - a run of one character is written without its length: `aab` is `2ab`
  - a length of 10 or more is read from its last digit: `12a` is 2 `a`s
  - a run's length counts bytes, not characters: `éé` is `3é`
  - `decode` writes each run one character short
hints:
  - "Random text rarely has a character 10 times in a row, so the second bug hides from it. Generate runs: a `prop::collection::vec` of pairs, a character and a length, and make the text by repeating each character its length."
  - "`\"[^0-9]\"` is a strategy for a string of one character that isn't a digit, ASCII or not. `\"[a-z]\"` never makes an `é`, so the third bug hides from it."
  - "`(\"[^0-9]\", 1..30usize)` is a strategy for a pair: a tuple of strategies makes tuples of values."
folder: /home/learner/lab/crates/rle
setup: |
  @include shared/property-testing.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/rle || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^minimal|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: round_trip is a property test
    run: |
      cd /home/learner/lab/crates/rle || exit 1
      if tr '\n' ' ' < src/lib.rs | grep -q -E 'proptest! *\{.*fn round_trip\([^)]*[a-z_] in '; then echo ok; else echo "There's no fn round_trip(… in …) in a proptest! block"; fi
    expect: ok
  - name: round_trip catches each bug
    run: |
      cd /home/learner/lab/crates/rle || exit 1
      w=/var/cache/sy-grade/testing-rle
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target PROPTEST_RNG_SEED=1 PROPTEST_DISABLE_FAILURE_PERSISTENCE=1 cargo test --offline -q --lib round_trip >/dev/null 2>&1; }
      t || { echo "round_trip fails on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "round_trip passes when $bug"; missed=1; fi
      done <<'BUGS'
      a run of one character is written without its length
      s/code.push_str(&run.to_string());/if run > 1 { code.push_str(\&run.to_string()); }/
      a length of 10 or more is read from its last digit
      s/run = run \* 10 + digit as usize;/run = digit as usize;/
      a run's length counts bytes
      s/run += 1;/run += c.len_utf8();/
      decode writes each run one character short
      s/repeat_n(c, run)/repeat_n(c, run - 1)/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rle
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/rle
  cat > src/lib.rs <<'RS'
  //! Run-length encoding: `aaabcc` is `3a1b2c`.

  /// `text` with each run of the same character written as its length and the character: `aaab` is
  /// `3a1b`. `text` must have no digits, which would be read as lengths.
  pub fn encode(text: &str) -> String {
      let mut code = String::new();
      let mut chars = text.chars().peekable();
      while let Some(c) = chars.next() {
          let mut run = 1;
          while chars.peek() == Some(&c) {
              chars.next();
              run += 1;
          }
          code.push_str(&run.to_string());
          code.push(c);
      }
      code
  }

  /// The text `encode` made `code` from, or `None` if `encode` can't have made it: a character
  /// without a length before it, or a length at the end.
  pub fn decode(code: &str) -> Option<String> {
      let mut text = String::new();
      let mut run = 0;
      for c in code.chars() {
          if let Some(digit) = c.to_digit(10) {
              run = run * 10 + digit as usize;
          } else {
              if run == 0 {
                  return None;
              }
              text.extend(std::iter::repeat_n(c, run));
              run = 0;
          }
      }
      (run == 0).then_some(text)
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use proptest::prelude::*;

      proptest! {
          #[test]
          fn round_trip(runs in prop::collection::vec(("[^0-9]", 1..30usize), 0..10)) {
              let text: String = runs.iter().map(|(c, n)| c.repeat(*n)).collect();
              prop_assert_eq!(decode(&encode(&text)), Some(text));
          }
      }
  }
  RS
  cargo test -q
```

```task
id: keep-the-failure
title: A bug found, and kept
goal: |
  `~/lab/crates/stats` has `mean`, with a bug that its author didn't test for. Find it with a property:

  - write `mean_is_between`, a property test in a `proptest!` block: for any `Vec<i32>` of 1 to 19 values, the mean is at least the smallest value, and at most the largest
  - run it: it fails, and proptest saves the failure in `proptest-regressions/lib.txt`. Keep that file
  - copy the minimal failing input into a unit test that fails on the bug
  - fix `mean`, so that both pass, without changing what it returns for the inputs it handled

  The property must also fail if `mean` divided by one more than the number of values.
hints:
  - "`prop::collection::vec(any::<i32>(), 1..20)` makes vectors of 1 to 19 values. `values.iter().min()` and `.max()` give the smallest and largest."
  - "The panic message names the bug: `attempt to add with overflow`. Two large `i32`s add up to more than `i32::MAX`."
  - "`i64::from(v)` widens a value without loss. The mean is between two `i32`s, so it fits back in one."
folder: /home/learner/lab/crates/stats
setup: |
  @include shared/property-testing.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/stats || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^minimal|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: mean_is_between is a property test
    run: |
      cd /home/learner/lab/crates/stats || exit 1
      if tr '\n' ' ' < src/lib.rs | grep -q -E 'proptest! *\{.*fn mean_is_between\([^)]*[a-z_] in '; then echo ok; else echo "There's no fn mean_is_between(… in …) in a proptest! block"; fi
    expect: ok
  - name: proptest-regressions/lib.txt keeps the failure
    run: |
      cd /home/learner/lab/crates/stats || exit 1
      if grep -q '^cc [0-9a-f]' proptest-regressions/lib.txt 2>/dev/null; then echo ok; else echo "proptest-regressions/lib.txt has no cc line: run the property on the bug before fixing it"; fi
    expect: ok
  - name: the property catches the bug, and a short divide
    run: |
      cd /home/learner/lab/crates/stats || exit 1
      w=/var/cache/sy-grade/testing-stats
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target PROPTEST_RNG_SEED=1 PROPTEST_DISABLE_FAILURE_PERSISTENCE=1 cargo test --offline -q --lib mean_is_between >/dev/null 2>&1; }
      t || { echo "mean_is_between fails on the code as it is"; exit 1; }
      plant() { awk -v f="$w/$1.rs" '/^pub fn mean\(/ { while ((getline l < f) > 0) print l; skip = 1; next } skip && /^}/ { skip = 0; next } !skip' $w/lib.rs > src/lib.rs; }
      cat > $w/overflow.rs <<'RS'
      pub fn mean(values: &[i32]) -> Option<i32> {
          if values.is_empty() {
              return None;
          }
          let sum: i32 = values.iter().sum();
          Some(sum / values.len() as i32)
      }
      RS
      cat > $w/short.rs <<'RS'
      pub fn mean(values: &[i32]) -> Option<i32> {
          if values.is_empty() {
              return None;
          }
          let sum: i64 = values.iter().map(|&v| i64::from(v)).sum();
          Some((sum / (values.len() as i64 + 1)) as i32)
      }
      RS
      missed=0
      plant overflow; if t; then echo "mean_is_between passes when the sum overflows an i32"; missed=1; fi
      plant short; if t; then echo "mean_is_between passes when mean divides by one more than the number of values"; missed=1; fi
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: a unit test catches the overflow
    run: |
      cd /home/learner/lab/crates/stats || exit 1
      w=/var/cache/sy-grade/testing-stats
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      cat > $w/overflow.rs <<'RS'
      pub fn mean(values: &[i32]) -> Option<i32> {
          if values.is_empty() {
              return None;
          }
          let sum: i32 = values.iter().sum();
          Some(sum / values.len() as i32)
      }
      RS
      awk -v f="$w/overflow.rs" '/^pub fn mean\(/ { while ((getline l < f) > 0) print l; skip = 1; next } skip && /^}/ { skip = 0; next } !skip' $w/lib.rs > src/lib.rs
      if CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib -- --skip mean_is_between >/dev/null 2>&1; then echo "With the sum in an i32 again, every test but mean_is_between passes"; else echo ok; fi
      cp $w/lib.rs src/lib.rs
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/stats
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/stats
  cat > src/lib.rs <<'RS'
  //! Statistics of whole numbers.

  /// The mean of `values`, rounded toward zero, or `None` if there are none.
  pub fn mean(values: &[i32]) -> Option<i32> {
      if values.is_empty() {
          return None;
      }
      let sum: i64 = values.iter().map(|&v| i64::from(v)).sum();
      // between the smallest and the largest value, so it fits in an i32
      Some((sum / values.len() as i64) as i32)
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use proptest::prelude::*;

      #[test]
      fn regression_sum_overflows() {
          assert_eq!(mean(&[-306696147, -1840787502]), Some(-1073741824));
      }

      proptest! {
          #[test]
          fn mean_is_between(values in prop::collection::vec(any::<i32>(), 1..20)) {
              let mean = mean(&values).unwrap();
              let min = *values.iter().min().unwrap();
              let max = *values.iter().max().unwrap();
              prop_assert!(min <= mean && mean <= max);
          }
      }
  }
  RS
  mkdir -p proptest-regressions
  cat > proptest-regressions/lib.txt <<'RS'
  # Seeds for failure cases proptest has generated in the past. It is
  # automatically read and these particular cases re-run before any
  # novel cases are generated.
  #
  # It is recommended to check this file in to source control so that
  # everyone who runs the test benefits from these saved cases.
  cc c0e16018e5c8b504aed596a4bdc4d52df538053288a0a431776bb030a5804867 # shrinks to values = [-306696147, -1840787502]
  RS
  cargo test -q
```

```task
id: span-properties
title: A strategy for valid values
goal: |
  `~/lab/crates/spans` has `Span`, the whole numbers from a start to an end, both included, with `overlaps` and `intersection`. `Span::new` panics if the start is after the end. Don't change the code. In `mod tests`, write a strategy `span()` with `prop_compose!` that makes spans, and three property tests that take two spans each from it:

  - `overlaps_is_symmetric`: `a.overlaps(b)` is `b.overlaps(a)`
  - `overlaps_when_intersection`: `a.overlaps(b)` is true when `a.intersection(b)` is `Some`, and false when it's `None`
  - `intersection_is_inside_both`: an intersection starts at or after both spans' starts, and ends at or before both spans' ends

  They pass, and fail if any of these bugs were in the code:

  - spans that share one number only, 0 to 5 and 5 to 9, don't overlap
  - `overlaps` is true when either span starts before the other ends
  - the intersection starts where `self` starts
  - the intersection ends where the later of the two spans ends
hints:
  - "`prop_compose! { fn span()(a in 0..50u32, b in 0..50u32) -> Span { … } }` draws two numbers for each span. Make the span from the smaller to the larger, so that `Span::new` never panics."
  - "Two spans drawn from all of `u32` almost never end where the other starts, so the first bug hides. From `0..50`, they often do."
  - "A property test takes its spans as `a in span(), b in span()`."
folder: /home/learner/lab/crates/spans
setup: |
  @include shared/property-testing.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/spans || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^minimal|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: span() is a prop_compose! strategy, and the properties use it
    run: |
      cd /home/learner/lab/crates/spans || exit 1
      src=$(tr '\n' ' ' < src/lib.rs)
      printf '%s\n' "$src" | grep -q -E 'prop_compose! *\{ *(pub(\([a-z]+\))? )?fn span\(\)' || { echo "There's no fn span() in a prop_compose! block"; exit 0; }
      bad=0
      for p in overlaps_is_symmetric overlaps_when_intersection intersection_is_inside_both; do
        printf '%s\n' "$src" | grep -q -E "proptest! *\{.*fn $p\([^)]*[a-z_] in span\(\)" || { echo "There's no fn $p(… in span() …) in a proptest! block"; bad=1; }
      done
      [ $bad = 0 ] && echo ok
    expect: ok
  - name: the properties catch each bug
    run: |
      cd /home/learner/lab/crates/spans || exit 1
      w=/var/cache/sy-grade/testing-spans
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target PROPTEST_RNG_SEED=1 PROPTEST_DISABLE_FAILURE_PERSISTENCE=1 cargo test --offline -q --lib -- overlaps_is_symmetric overlaps_when_intersection intersection_is_inside_both >/dev/null 2>&1; }
      t || { echo "The properties fail on the code as it is"; exit 1; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The code above the tests has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The properties pass when $bug"; missed=1; fi
      done <<'BUGS'
      spans that share one number only don't overlap
      s/other.start <= self.end/other.start < self.end/
      overlaps is true when either span starts before the other ends
      s/self.start <= other.end && other.start <= self.end/self.start <= other.end || other.start <= self.end/
      the intersection starts where self starts
      s/let start = self.start.max(other.start);/let start = self.start;/
      the intersection ends where the later span ends
      s/let end = self.end.min(other.end);/let end = self.end.max(other.end);/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/spans
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/spans
  cat > src/lib.rs <<'RS'
  //! Spans of whole numbers.

  /// The whole numbers from `start` to `end`, both included.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Span {
      start: u32,
      end: u32,
  }

  impl Span {
      /// The span from `start` to `end`.
      ///
      /// # Panics
      ///
      /// If `start` is after `end`.
      pub fn new(start: u32, end: u32) -> Span {
          assert!(start <= end, "start {start} is after end {end}");
          Span { start, end }
      }

      /// The first number in the span.
      pub fn start(self) -> u32 {
          self.start
      }

      /// The last number in the span.
      pub fn end(self) -> u32 {
          self.end
      }

      /// Whether `self` and `other` have a number in common.
      pub fn overlaps(self, other: Span) -> bool {
          self.start <= other.end && other.start <= self.end
      }

      /// The numbers `self` and `other` have in common, or `None` if they have none.
      pub fn intersection(self, other: Span) -> Option<Span> {
          let start = self.start.max(other.start);
          let end = self.end.min(other.end);
          (start <= end).then(|| Span::new(start, end))
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use proptest::prelude::*;

      prop_compose! {
          fn span()(a in 0..50u32, b in 0..50u32) -> Span {
              Span::new(a.min(b), a.max(b))
          }
      }

      proptest! {
          #[test]
          fn overlaps_is_symmetric(a in span(), b in span()) {
              prop_assert_eq!(a.overlaps(b), b.overlaps(a));
          }

          #[test]
          fn overlaps_when_intersection(a in span(), b in span()) {
              prop_assert_eq!(a.overlaps(b), a.intersection(b).is_some());
          }

          #[test]
          fn intersection_is_inside_both(a in span(), b in span()) {
              if let Some(both) = a.intersection(b) {
                  prop_assert!(both.start() >= a.start() && both.start() >= b.start());
                  prop_assert!(both.end() <= a.end() && both.end() <= b.end());
              }
          }
      }
  }
  RS
  cargo test -q
```
