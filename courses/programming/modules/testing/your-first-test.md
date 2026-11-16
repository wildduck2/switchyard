---
id: your-first-test
title: Your first test
summary: "A test is a small function that runs your code on one example and checks the answer, so the computer does the checking you used to do by eye. You mark it with `#[test]`, check the answer with `assert_eq!`, and run every test at once with `cargo test`."
minutes: 30
objectives:
  - Say what a test is and why checking a program by eye does not last
  - "Write a test function with `#[test]` and `assert_eq!`"
  - "Run the tests with `cargo test` and tell a passing run from a failing one"
sources:
  - title: The Rust Programming Language, How to Write Tests
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html
  - title: Rust by Example, Unit testing
    url: https://doc.rust-lang.org/rust-by-example/testing/unit_testing.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
resources:
  - title: The Rust Reference, Testing attributes
    url: https://doc.rust-lang.org/reference/attributes/testing.html
    kind: reference
    note: "The exact rules for `#[test]`: which functions can be tests and what makes one pass."
  - title: The Rust Programming Language, Test Organization
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
    kind: guide
    note: "Where tests live in bigger projects, for when your programs grow past one file."
---

## Checking by eye does not last

So far you have checked every program the same way: run it, read what it printed, and compare it with the answer you expected. That works once. But programs change. Next week you add a pensioner's fare to a ticket machine, and to be sure the child fare still works you have to run it again and read every line again, and again after the next change, and the one after that. People get tired of it and skip a line, and that is exactly when a mistake gets through. This lesson hands that job to the computer.

## What a test is

A **test** is a small piece of code that runs your code on one example and checks the answer against the one you worked out by hand. In [[problem-solving]] you worked examples before writing any code: an input and the answer it should give, worked out by hand, such as "a 10-year-old pays 150 cents". A test is one of those examples, written so that the computer can check it:

```text
 the example, in words              the same example, as a test
 +--------------------------+       +---------------------------------+
 | a 10-year-old pays 150   |  -->  | run fare(10), expect 150        |
 +--------------------------+       +---------------------------------+
                                                    |
                                           cargo test runs it
                                                    |
                                    +---------------+---------------+
                                    |                               |
                            the answer is 150                any other answer
                                  "ok"                           "FAILED"
```

You write a test once, and from then on the computer checks it for you, in a fraction of a second, as often as you like. A program that finds your tests, runs them all and reports which passed is called a **test runner**. Rust's is built into Cargo: `cargo test`.

## A test in Rust

Here is a ticket machine's fare rule, with one test under it. Children under 5 travel free, ages 5 to 15 pay the child fare of 150 cents, and everyone 16 and over pays the full 300 cents. The program lives in `~/lab/testing/fares`:

```rust
fn fare(age: u32) -> u32 {
    if age < 5 {
        0
    } else if age < 16 {
        150
    } else {
        300
    }
}

fn main() {
    println!("a 3-year-old pays {} cents", fare(3));
    println!("a 10-year-old pays {} cents", fare(10));
    println!("a 40-year-old pays {} cents", fare(40));
}

#[test]
fn a_child_pays_half() {
    assert_eq!(fare(10), 150);
}
```

The last four lines are the test:

- `#[test]` is an **attribute**, a note to the compiler about the item under it, like the `#[derive(Debug)]` you met in [[structs]]. This one says "the function below is a test". `cargo test` finds every function marked this way and calls it. `cargo run` and `cargo build` leave these functions out of the program completely.
- `fn a_child_pays_half()` is an ordinary function, except that a test takes no parameters and returns nothing. Its name says what it checks, and you will see the name in the report.
- `assert_eq!(fare(10), 150);` does the checking. To **assert** something is to state firmly that it is true. `assert_eq!` is a macro, like `println!`, which is why it has a `!`. It takes two values and checks that they are **equal**. If they are, nothing happens, the function ends, and the test passes. If they are not, it panics, the way you saw programs stop in [[errors-and-debugging]], and a test that panics has failed. The first value is usually what your code gave, `fare(10)`, and the second the answer you expect, `150`.

## Running the tests

In the project's folder, `cargo test` builds the program with its tests and runs them:

```console
$ cargo test
   Compiling fares v0.1.0 (/home/learner/lab/testing/fares)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/fares-ba29da69256eb3e1)

running 1 test
test a_child_pays_half ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Line by line:

- `Compiling` and `Finished` are the build, as with `cargo run`, but with the `test` profile: Cargo builds a separate test program from your code, one that runs your tests instead of `main`.
- `Running unittests src/main.rs (...)` starts that test program. A **unit test** tests one small part of a program, a unit, such as one function. The name in brackets is the test program's file; Cargo picks the letters and numbers at the end, and yours will be different.
- `running 1 test`, then one line per test: its name, three dots, and `ok` when it passed.
- `test result: ok.` is the summary. `1 passed; 0 failed` are the numbers that matter. `ignored` and `filtered out` count tests you chose not to run, which the lesson "Running and reading tests" shows; `measured` is for timing tests, which this course does not use.

`cargo run` is unchanged. The test is not part of the program it builds:

```console
$ cargo run
   Compiling fares v0.1.0 (/home/learner/lab/testing/fares)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/fares`
a 3-year-old pays 0 cents
a 10-year-old pays 150 cents
a 40-year-old pays 300 cents
```

## A test that fails

Tests earn their keep when something is wrong. Suppose the second condition in `fare` had been written `age <= 16`, "16 or less", by mistake. Every line `main` prints still looks right, because `main` never asks about a 16-year-old. A test for the age where the rule changes does:

```rust
fn fare(age: u32) -> u32 {
    if age < 5 {
        0
    } else if age <= 16 {
        150
    } else {
        300
    }
}

fn main() {
    println!("a 3-year-old pays {} cents", fare(3));
    println!("a 10-year-old pays {} cents", fare(10));
    println!("a 40-year-old pays {} cents", fare(40));
}

#[test]
fn a_child_pays_half() {
    assert_eq!(fare(10), 150);
}

#[test]
fn a_sixteen_year_old_pays_full_fare() {
    assert_eq!(fare(16), 300);
}
```

```console
$ cargo test
   Compiling fares v0.1.0 (/home/learner/lab/testing/fares)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/fares-ba29da69256eb3e1)

running 2 tests
test a_child_pays_half ... ok
test a_sixteen_year_old_pays_full_fare ... FAILED

failures:

---- a_sixteen_year_old_pays_full_fare stdout ----

thread 'a_sixteen_year_old_pays_full_fare' (394021) panicked at src/main.rs:24:5:
assertion `left == right` failed
  left: 150
 right: 300
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_sixteen_year_old_pays_full_fare

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin fares`
```

Read it from the top:

- `test a_sixteen_year_old_pays_full_fare ... FAILED`: the second test failed. The first still passed.
- `---- a_sixteen_year_old_pays_full_fare stdout ----` starts the story of that failure.
- `panicked at src/main.rs:24:5` is a panic like the ones in [[errors-and-debugging]], at line 24, column 5: the `assert_eq!` line. Each test runs in its own **thread**, a separate line of work inside the program, named after the test; the number in brackets changes on every run.
- `assertion `left == right` failed`: `left` is the first value you gave `assert_eq!`, and `right` the second. `left: 150` says `fare(16)` returned 150, the child fare, and `right: 300` is what the test expected.
- The second `failures:` list names every test that failed, and `test result: FAILED. 1 passed; 1 failed` counts them.
- `error: test failed` is Cargo saying that not every test passed. `--bin fares` is how to run only this program's tests again, which you will rarely need.

The test points straight at the mistake: a 16-year-old is charged the child fare. Change `age <= 16` back to `age < 16`, run the tests again, and both pass:

```console
$ cargo test
   Compiling fares v0.1.0 (/home/learner/lab/testing/fares)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/fares-ba29da69256eb3e1)

running 2 tests
test a_sixteen_year_old_pays_full_fare ... ok
test a_child_pays_half ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The two tests came out in the other order this time. Tests run at the same time, so whichever finishes first is printed first; the lesson "Running and reading tests" says more.

A test is code too, and it can be wrong. When one fails, go back to the rule before you change anything. Here the rule says 16-year-olds pay the full fare, so the function was wrong. Had the test said `assert_eq!(fare(16), 150)`, the test would have been the thing to fix.

## Why it is worth the trouble

- You write the check once, and it runs every time, in a fraction of a second.
- When a change breaks something that used to work, a **regression**, the test that covers it fails at once and its name says which example broke.
- The tests sit next to the code, so whoever changes the code next, you included, gets your checks for free.

Run `cargo test` after every change you make, the way you used to run `cargo run`.

```note Where tests live in other projects
In this module, tests sit at the bottom of `src/main.rs`, under the code they test. In most Rust projects you will find them inside a block that starts with `#[cfg(test)]`, `mod tests {` and `use super::*;`. That is a module, a named box of code, which [[organizing-code]] explains. The tests inside it work exactly like the ones here.
```

## Check yourself

What does `cargo test` report for this program?

```rust
fn tip(bill: u32) -> u32 {
    bill / 10
}

fn main() {
    println!("tip on 200: {}", tip(200));
}

#[test]
fn tip_on_200_is_20() {
    assert_eq!(tip(200), 20);
}

#[test]
fn tip_on_55_is_5() {
    assert_eq!(tip(55), 5);
}

#[test]
fn tip_on_99_is_10() {
    assert_eq!(tip(99), 10);
}
```

```quiz
id: predict-tip-tests
question: What is the `test result` line when you run `cargo test` on the program above?
options:
  - text: "`test result: FAILED. 2 passed; 1 failed; ...`"
    correct: true
  - text: "`test result: ok. 3 passed; 0 failed; ...`"
    why: "`99 / 10` divides whole numbers and drops the remainder, so `tip(99)` is 9, not 10."
  - text: "`test result: FAILED. 1 passed; 2 failed; ...`"
    why: "`55 / 10` is 5 with the remainder dropped, which is what `tip_on_55_is_5` expects."
explain: "`tip(200)` is 20 and `tip(55)` is 5, so those two pass. `tip(99)` is 9, so `tip_on_99_is_10` fails with `left: 9` and `right: 10`."
```

```quiz
id: predict-tip-run
question: "What does `cargo run` print for the same program, with its failing test still in it?"
options:
  - text: "`tip on 200: 20`, and nothing else"
    correct: true
  - text: "`tip on 200: 20`, then a report of the three tests"
    why: "`cargo run` builds the program without its tests; only `cargo test` runs them."
  - text: "It panics, because `tip_on_99_is_10` fails"
    why: "A test runs only under `cargo test`. The normal program does not contain it at all."
explain: "Functions marked `#[test]` are left out of the program `cargo run` builds."
```

This one has a test function, but its `#[test]` line was forgotten:

```rust
fn fare(age: u32) -> u32 {
    if age < 16 { 150 } else { 300 }
}

fn main() {
    println!("{}", fare(40));
}

fn a_child_pays_half() {
    assert_eq!(fare(10), 150);
}
```

```quiz
id: predict-no-test-attribute
question: What does `cargo test` say about the program above?
options:
  - text: "A warning that `a_child_pays_half` is never used, then `running 0 tests` and `test result: ok. 0 passed`"
    correct: true
  - text: "`running 1 test` and `test a_child_pays_half ... ok`"
    why: "Without `#[test]` above it, `cargo test` does not know the function is a test, so it never calls it."
  - text: "An error, because `a_child_pays_half` is not a test"
    why: "It is a correct function that nothing calls. That is only a warning."
explain: "A test runs only when `#[test]` marks it. `0 passed; 0 failed` is a pass, which is why a forgotten `#[test]` is easy to miss: always check the number of tests that ran."
```

```quiz
id: read-left-right
question: "A test with `assert_eq!(fare(16), 300);` fails with `left: 150` and `right: 300`. What did `fare(16)` return?"
options:
  - text: "150"
    correct: true
  - text: "300"
    why: "`right` is the second value given to `assert_eq!`, the 300 written in the test."
  - text: "Nothing; the function panicked"
    why: "The function returned normally. The `assert_eq!` panicked, because the two values differ."
explain: "`left` is the first value given to `assert_eq!` and `right` the second. Putting the code's answer first and the expected answer second keeps reports easy to read."
```

## Practice

**Prepare the sandbox for this task** makes `celsius` and `fare_checks` in `~/lab/testing`, if they are not there yet. Open each in the editor, add your tests at the bottom of `src/main.rs`, and run `cargo test` in its folder.

```task
id: first-test
title: Water boils at 212
goal: |
  `~/lab/testing/celsius` has a function `to_fahrenheit` that turns degrees Celsius into degrees Fahrenheit. Water boils at 100 degrees Celsius, which is 212 degrees Fahrenheit. Add a test named `water_boils_at_212` at the bottom of `src/main.rs` that checks that `to_fahrenheit(100)` is 212, and run `cargo test` to see it pass. Do not change the function.
hints:
  - "A test is a function with `#[test]` on the line above it, no parameters and no return type."
  - "Inside it, `assert_eq!(to_fahrenheit(100), 212);` does the check."
folder: /home/learner/lab/testing/celsius
setup: |
  @include shared/first.sh
checks:
  - name: cargo test runs water_boils_at_212, and it passes
    run: cd /home/learner/lab/testing/celsius && cargo test --offline water_boils_at_212 -- --exact 2>/dev/null | grep -c '^test water_boils_at_212 \.\.\. ok$'
    expect: "1"
  - name: Your test fails on a wrong formula, Celsius times 2 plus 30
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/celsius to_fahrenheit <<'RS'
      fn to_fahrenheit(celsius: i32) -> i32 {
          celsius * 2 + 30
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/celsius
  grep -q 'fn water_boils_at_212(' src/main.rs || cat >> src/main.rs <<'RS'

  #[test]
  fn water_boils_at_212() {
      assert_eq!(to_fahrenheit(100), 212);
  }
  RS
  cargo test
```

```task
id: checks-to-tests
title: From checking by eye to tests
goal: |
  `~/lab/testing/fare_checks` checks its `fare` function by eye: `main` prints four lines, each with the fare and the fare it should be. Turn each of the four checks into a test of its own, with `assert_eq!`, so that `cargo test` runs at least 4 tests and they all pass. Keep `fare` as it is; `main` can stay too.
hints:
  - "The line `age 5 pays {} (should be 150)` becomes a test whose body is `assert_eq!(fare(5), 150);`."
  - "Each test needs its own name and its own `#[test]` line, such as `fn a_five_year_old_pays_the_child_fare()`."
folder: /home/learner/lab/testing/fare_checks
setup: |
  @include shared/first.sh
checks:
  - name: cargo test runs at least 4 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/fare_checks 4
    expect: ok
  - name: Your tests fail when a 4-year-old has to pay
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/fare_checks fare <<'RS'
      fn fare(age: u32) -> u32 {
          if age < 4 { 0 } else if age < 16 { 150 } else { 300 }
      }
      RS
    expect: caught
  - name: Your tests fail when a 5-year-old travels free
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/fare_checks fare <<'RS'
      fn fare(age: u32) -> u32 {
          if age <= 5 { 0 } else if age < 16 { 150 } else { 300 }
      }
      RS
    expect: caught
  - name: Your tests fail when a 15-year-old pays the full fare
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/fare_checks fare <<'RS'
      fn fare(age: u32) -> u32 {
          if age < 5 { 0 } else if age < 15 { 150 } else { 300 }
      }
      RS
    expect: caught
  - name: Your tests fail when a 16-year-old pays the child fare
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/fare_checks fare <<'RS'
      fn fare(age: u32) -> u32 {
          if age < 5 { 0 } else if age <= 16 { 150 } else { 300 }
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/fare_checks
  grep -q 'fn a_four_year_old_travels_free(' src/main.rs || cat >> src/main.rs <<'RS'

  #[test]
  fn a_four_year_old_travels_free() {
      assert_eq!(fare(4), 0);
  }

  #[test]
  fn a_five_year_old_pays_the_child_fare() {
      assert_eq!(fare(5), 150);
  }

  #[test]
  fn a_fifteen_year_old_pays_the_child_fare() {
      assert_eq!(fare(15), 150);
  }

  #[test]
  fn a_sixteen_year_old_pays_the_full_fare() {
      assert_eq!(fare(16), 300);
  }
  RS
  cargo test
```

````mistakes Common mistakes
- **Forgetting `#[test]`.** The function is never run, and the only sign is a warning and a count of 0:

  ```console
  warning: function `a_child_pays_half` is never used
   --> src/main.rs:9:4
    |
  9 | fn a_child_pays_half() {
    |    ^^^^^^^^^^^^^^^^^
  ```

  followed by `running 0 tests`. Always look at how many tests ran.
- **Leaving out the `!`.** `assert_eq(fare(10), 150);` is not the macro: ``error[E0423]: cannot find function `assert_eq` in this scope``, with `help: use `!` to invoke the macro`.
- **Giving a test parameters.** `#[test] fn a_child_pays_half(age: u32)` gives `error: functions used as tests can not have any arguments`. The runner has no values to pass, so put the example's numbers inside the test.
- **Thinking `cargo build` checked the tests.** It leaves them out. A test that calls `fare("10")` builds fine with `cargo build`, and only `cargo test` reports ``error[E0308]: mismatched types``, ``expected `u32`, found `&str` ``, ending with ``could not compile `fares` (bin "fares" test)``. The word `test` in brackets says it is the test build that failed.
````

## Words from this lesson

- **test**: code that runs your code on one example and checks the answer against the one you expect.
- **test runner**: the program that finds the tests, runs them and reports; in Rust, `cargo test`.
- **attribute**: a note to the compiler about the item under it, written `#[...]`; `#[test]` marks a test.
- **assert**: to state firmly that something is true; an assertion panics when it is not.
- **`assert_eq!`**: checks that two values are equal, and panics with both of them, `left` and `right`, when they are not.
- **unit test**: a test of one small part of a program, such as one function.
- **thread**: a separate line of work inside a running program; each test runs in its own.
- **regression**: something that used to work and broke after a change.
