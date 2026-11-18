---
id: running-tests
title: Running and reading tests
summary: "`cargo test` runs every test, at the same time, and `cargo test word` runs only those whose names contain the word. When tests fail, the report says which, where each one panicked and with which values, and shows what they printed. Reading it from the smallest failure up finds the mistake fastest."
minutes: 35
objectives:
  - "Run all the tests, or only those whose names contain a word, and read the counts"
  - "Pass options to the test program after `--`, to see printed output or run one test at a time"
  - Read a report with several failures, and tell a failed assertion from another panic and from a test that does not build
sources:
  - title: The Rust Programming Language, Controlling How Tests Are Run
    url: https://doc.rust-lang.org/book/ch11-02-running-tests.html
  - title: The rustc book, Tests
    url: https://doc.rust-lang.org/rustc/tests/index.html
resources:
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
    kind: reference
    note: "Every option `cargo test` takes, and which of them go after `--`."
  - title: Rust by Example, Testing
    url: https://doc.rust-lang.org/rust-by-example/testing.html
    kind: guide
    note: "Short examples of the kinds of test Rust has, for when your projects grow."
---

## Many tests, one change

A real project collects tests the way a kitchen collects recipes: a few dozen after a month, hundreds after a year. When you are working on one function, you want to run only its tests. When five tests fail at once, you want to know where to look first. This lesson shows how to choose which tests run and how to read what comes back.

The examples use a library's late fees. A book costs 25 cents for each day it is late, but never more than 500 cents, and a member owes the fees of all their books together:

```rust
// a library charges 25 cents for each day a book is late, and never more than 500 cents a book
fn late_fee(days_late: u32) -> u32 {
    let fee = days_late * 25;
    if fee > 500 {
        500
    } else {
        fee
    }
}

// a member owes the fees of all their late books together
fn total_owed(days_late: &[u32]) -> u32 {
    let mut total = 0;
    for days in days_late {
        total += late_fee(*days);
    }
    total
}

fn main() {
    println!("3 days late: {} cents", late_fee(3));
    println!("three books: {} cents", total_owed(&[0, 3, 30]));
}

#[test]
fn a_book_on_time_costs_nothing() {
    assert_eq!(late_fee(0), 0);
}

#[test]
fn each_late_day_costs_25_cents() {
    assert_eq!(late_fee(3), 75);
}

#[test]
fn the_fee_stops_at_500() {
    assert_eq!(late_fee(30), 500);
}

#[test]
fn the_total_adds_every_book() {
    assert_eq!(total_owed(&[0, 3, 30]), 575);
}

#[test]
fn the_total_for_no_books_is_zero() {
    assert_eq!(total_owed(&[]), 0);
}
```

## Running all of them

```console
$ cargo test
   Compiling fines v0.1.0 (/home/learner/lab/testing/fines)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 5 tests
test a_book_on_time_costs_nothing ... ok
test each_late_day_costs_25_cents ... ok
test the_fee_stops_at_500 ... ok
test the_total_adds_every_book ... ok
test the_total_for_no_books_is_zero ... ok

test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The test program runs several tests at the same time, **in parallel**, each in its own thread, because that finishes sooner than one after another. So the `ok` lines come in the order the tests finish, which can change from one run to the next, as you saw in the first lesson. That leads to a rule: a test must never depend on another test having run first. Each one sets up everything it needs.

## Running some of them

A word after `cargo test` is a **filter**: only tests whose names contain it run.

```console
$ cargo test total
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 2 tests
test the_total_adds_every_book ... ok
test the_total_for_no_books_is_zero ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s
```

Two names contain `total`, and `3 filtered out` counts the tests that did not run. Nothing was compiled this time, so there is no `Compiling` line: the test program from the last run was still up to date. A whole name runs just that test:

```console
$ cargo test the_fee_stops_at_500
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 1 test
test the_fee_stops_at_500 ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 4 filtered out; finished in 0.00s
```

The filter matches any part of a name, which is one more reason to name tests carefully: tests that start with the name of the function they test, or share a word, can be run together.

`ignored` counts the tests marked `#[ignore]` on the line under `#[test]`. `cargo test` skips them, and `cargo test -- --ignored` runs only them. People use it for tests that take minutes, so that the everyday run stays fast.

## Options for the test program, after `--`

`cargo test` builds a test program and runs it, and both take options. Options before a lone `--` are for Cargo; options after it are passed to the test program. Two of the test program's are worth knowing.

A test can print with `println!`, which helps when you want to see a value. But the test program hides what a passing test prints, so that a run of hundreds of tests stays readable. Suppose `the_total_adds_every_book` printed its total:

```rust
#[test]
fn the_total_adds_every_book() {
    let total = total_owed(&[0, 3, 30]);
    println!("three books owe {} cents", total);
    assert_eq!(total, 575);
}
```

```console
$ cargo test total
   Compiling fines v0.1.0 (/home/learner/lab/testing/fines)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 2 tests
test the_total_adds_every_book ... ok
test the_total_for_no_books_is_zero ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s
```

The line it printed is not there. `--show-output` shows it:

```console
$ cargo test total -- --show-output
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 2 tests
test the_total_for_no_books_is_zero ... ok
test the_total_adds_every_book ... ok

successes:

---- the_total_adds_every_book stdout ----
three books owe 575 cents


successes:
    the_total_adds_every_book
    the_total_for_no_books_is_zero

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s
```

`total` is the filter, for Cargo, and `--show-output` is for the test program. **stdout**, short for standard output, is where `println!` writes: the terminal, normally. Under `successes:` each passing test's printing appears under its name.

The other option is `--test-threads=1`, which runs the tests one at a time, in name order. It is slower, and it helps when tests print and you want their lines in order: `cargo test -- --test-threads=1`.

## Reading a report with several failures

Now suppose `late_fee` said `days_late * 20` by mistake:

```console
$ cargo test
   Compiling fines v0.1.0 (/home/learner/lab/testing/fines)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/fines-ed4af247b0d3cc95)

running 5 tests
test a_book_on_time_costs_nothing ... ok
test each_late_day_costs_25_cents ... FAILED
test the_total_adds_every_book ... FAILED
test the_fee_stops_at_500 ... ok
test the_total_for_no_books_is_zero ... ok

failures:

---- each_late_day_costs_25_cents stdout ----

thread 'each_late_day_costs_25_cents' (661451) panicked at src/main.rs:32:5:
assertion `left == right` failed
  left: 60
 right: 75
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

---- the_total_adds_every_book stdout ----
three books owe 560 cents

thread 'the_total_adds_every_book' (661453) panicked at src/main.rs:44:5:
assertion `left == right` failed
  left: 560
 right: 575


failures:
    each_late_day_costs_25_cents
    the_total_adds_every_book

test result: FAILED. 3 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin fines`
```

A way to read it that works every time:

1. **Count first.** `3 passed; 2 failed`. The `failures:` list at the end names the two.
2. **Look at what passed.** A book on time costs nothing and the fee stops at 500, so the cap works. The trouble is somewhere in the days.
3. **Start with the failure that tests the least code.** `each_late_day_costs_25_cents` calls only `late_fee`; `the_total_adds_every_book` calls `total_owed`, which calls `late_fee`. A mistake in `late_fee` would break both, so look at `late_fee` first. `left: 60` for 3 days is 20 a day, not 25.
4. **Fix it, run again, and see what is left.** Here one mistake caused both failures, and changing `20` to `25` fixes them together. Often a long list of failures has one cause.

Notice that `three books owe 560 cents` appears in the failing test's section without `--show-output`: when a test fails, the report shows everything it printed, because that is when you need it.

### A test that panics for another reason

An assertion is not the only thing that can make a test fail. Any panic does, wherever it happens:

```rust
fn seconds(hours: u32) -> u32 {
    hours * 3600
}

fn main() {
    println!("{}", seconds(2));
}

#[test]
fn a_day_has_86400_seconds() {
    assert_eq!(seconds(24), 86400);
}

#[test]
fn a_very_long_time() {
    let s = seconds(2_000_000);
    assert!(s > 0);
}
```

```console
$ cargo test
   Compiling hours v0.1.0 (/home/learner/lab/testing/hours)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running unittests src/main.rs (target/debug/deps/hours-b15e5d2ed9727387)

running 2 tests
test a_day_has_86400_seconds ... ok
test a_very_long_time ... FAILED

failures:

---- a_very_long_time stdout ----

thread 'a_very_long_time' (674978) panicked at src/main.rs:2:5:
attempt to multiply with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_very_long_time

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin hours`
```

There is no `assertion ... failed` and no `left` and `right`. The panic is at `src/main.rs:2:5`, inside `seconds`, not in the test: 2,000,000 hours is 7,200,000,000 seconds, too many for a `u32`, the overflow from [[expressions-and-operators]]. The `assert!` never ran. When a report says `panicked at` a line in your function, the function itself panicked, and the message says why. A function whose body is still `todo!()` fails the same way, with `not yet implemented`.

### Tests that do not build

If a test does not compile, no test runs at all. You get compiler errors, as from `cargo build`, read the same way as in [[errors-and-debugging]], and the last line names the test build: ``could not compile `fines` (bin "fines" test)``. Fix the errors first; there is no report until the tests build.

## Check yourself

The late-fee program above has five tests: `a_book_on_time_costs_nothing`, `each_late_day_costs_25_cents`, `the_fee_stops_at_500`, `the_total_adds_every_book` and `the_total_for_no_books_is_zero`.

```quiz
id: predict-filter-book
question: "What does `cargo test book` report on its `test result` line?"
options:
  - text: "`3 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out`"
    correct: true
  - text: "`1 passed; 0 failed; 0 ignored; 0 measured; 4 filtered out`"
    why: "The filter matches any part of a name. `the_total_adds_every_book` and `the_total_for_no_books_is_zero` contain `book` too."
  - text: "`0 passed; 0 failed; 0 ignored; 0 measured; 5 filtered out`"
    why: "A filter runs every test whose name contains the word anywhere, not only at the start."
explain: "`a_book_on_time_costs_nothing`, `the_total_adds_every_book` and `the_total_for_no_books_is_zero` all contain `book`, so three run and two are filtered out."
```

```rust
fn double(n: u32) -> u32 {
    n * 2
}

fn main() {
    println!("{}", double(4));
}

#[test]
fn doubling_four_gives_eight() {
    let answer = double(4);
    println!("double(4) is {}", answer);
    assert_eq!(answer, 8);
}
```

```quiz
id: predict-hidden-print
question: "Where does `double(4) is 8` appear when you run `cargo test` on the program above?"
options:
  - text: "Nowhere; the test passes, and the test program hides what passing tests print"
    correct: true
  - text: "Above the line `test doubling_four_gives_eight ... ok`"
    why: "Printing in a test is held back. A passing test's printing appears only with `cargo test -- --show-output`."
  - text: "Under `---- doubling_four_gives_eight stdout ----`"
    why: "That section appears for a failing test, or under `successes:` with `--show-output`."
explain: "The run shows `running 1 test`, `test doubling_four_gives_eight ... ok` and the summary, and nothing the test printed."
```

```quiz
id: predict-panic-location
question: "In the `hours` program above, `a_very_long_time` panics at `src/main.rs:2:5`. What does that tell you?"
options:
  - text: "The function `seconds` panicked, on its line 2, before the test's `assert!` ran"
    correct: true
  - text: "The `assert!` failed, because `s` was 0"
    why: "A failed `assert!` points at the `assert!` line and says `assertion failed`. This one says `attempt to multiply with overflow`."
  - text: "The test did not build"
    why: "A test that does not build gives compiler errors and runs nothing. This one ran and panicked."
explain: "The location is the line that panicked. 2,000,000 times 3600 does not fit in a `u32`, so the multiplication on line 2 panicked."
```

```quiz
id: parallel-order
question: "You run `cargo test` twice, change nothing, and the `ok` lines come out in a different order. Why?"
options:
  - text: "The tests run in parallel, and the lines are printed in the order the tests finish"
    correct: true
  - text: "Cargo sorts the tests at random to catch mistakes"
    why: "Cargo starts them in name order. They finish in whatever order the threads get through them."
  - text: "Something in the code changed"
    why: "Nothing changed. The order is not part of the result; the counts are."
explain: "Because the order can change, a test must never rely on another test having run before it."
```

```command
id: run-total-tests
question: "In the late-fee project, type the command that runs only the tests whose names contain `total`."
accept: [cargo test total]
placeholder: cargo test …
```

```command
id: show-passing-output
question: "Type the command that runs all the tests and also shows what the passing ones printed."
accept: [cargo test -- --show-output]
placeholder: cargo test …
```

```command
id: one-thread
question: "Type the command that runs all the tests one at a time, on a single thread."
accept: [cargo test -- --test-threads=1, cargo test -- --test-threads 1]
placeholder: cargo test …
```

## Practice

**Prepare the sandbox for this task** makes `phone_bill` and `bus_pass` in `~/lab/testing`, if they are not there yet.

```task
id: read-the-report
title: Two mistakes, five failures
goal: |
  `~/lab/testing/phone_bill` works out a phone bill: the first 100 minutes of calls are free and each minute after that costs 5 cents, each text costs 2 cents but texts never cost more than 300 cents in a month, and every month costs a fixed 500 cents on top. It has six tests, and `cargo test` fails five of them. The tests are right; there is one mistake in `call_cost` and one in `text_cost`. Read the report, fix the two functions, and keep all six tests as they are, so that `cargo test` passes all of them and the build has no warnings.
hints:
  - "Start with the failures that call only one function: `the_first_100_minutes_are_free` and `each_text_costs_2_cents`. `left` is what the function gave."
  - "Fix one function, run `cargo test` again, and see which failures are left. The two `monthly_bill` tests fail only because of the other two functions."
folder: /home/learner/lab/testing/phone_bill
setup: |
  @include shared/running.sh
checks:
  - name: cargo test runs at least 6 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/phone_bill 6
    expect: ok
  - name: The six tests are still there, unchanged
    run: |
      grep -c -F -e 'assert_eq!(call_cost(100), 0);' -e 'assert_eq!(call_cost(150), 250);' -e 'assert_eq!(text_cost(10), 20);' -e 'assert_eq!(text_cost(500), 300);' -e 'assert_eq!(monthly_bill(0, 0), 500);' -e 'assert_eq!(monthly_bill(160, 400), 1100);' /home/learner/lab/testing/phone_bill/src/main.rs
    expect: "6"
  - name: The calls, the texts and the bill are right for other months too
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/phone_bill <<'RS'
      #[test]
      fn grade_calls() {
          assert_eq!(call_cost(0), 0);
          assert_eq!(call_cost(99), 0);
          assert_eq!(call_cost(100), 0);
          assert_eq!(call_cost(101), 5);
          assert_eq!(call_cost(150), 250);
      }
      #[test]
      fn grade_texts() {
          assert_eq!(text_cost(0), 0);
          assert_eq!(text_cost(10), 20);
          assert_eq!(text_cost(150), 300);
          assert_eq!(text_cost(151), 300);
      }
      #[test]
      fn grade_bill() {
          assert_eq!(monthly_bill(0, 0), 500);
          assert_eq!(monthly_bill(120, 30), 660);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/phone_bill
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/phone_bill
  sed -i 's/(minutes - 99) \* 5/(minutes - 100) * 5/; s/let cost = texts + 2;/let cost = texts * 2;/' src/main.rs
  cargo test
```

```task
id: tests-that-do-not-build
title: Tests that do not build
goal: |
  `~/lab/testing/bus_pass` has a function `rides_left` that is right, and three tests that are not: `cargo test` does not even build them. Fix the tests, not the function, so that they build and all three pass. Each test must still check what its name says.
hints:
  - "Read each error's line number and its `help`. One test calls a function that does not exist."
  - "`rides_left` takes a `u32`, a number, not the text `\"3\"`."
folder: /home/learner/lab/testing/bus_pass
setup: |
  @include shared/running.sh
checks:
  - name: cargo test builds and runs at least 3 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/bus_pass 3
    expect: ok
  - name: rides_left still counts the rides that are left
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/bus_pass <<'RS'
      #[test]
      fn grade_rides() {
          assert_eq!(rides_left(0), 10);
          assert_eq!(rides_left(3), 7);
          assert_eq!(rides_left(9), 1);
          assert_eq!(rides_left(10), 0);
          assert_eq!(rides_left(12), 0);
      }
      RS
    expect: ok
  - name: Your tests fail when a pass starts with 9 rides
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/bus_pass rides_left <<'RS'
      fn rides_left(used: u32) -> u32 {
          if used >= 10 { 0 } else { 9 - used }
      }
      RS
    expect: caught
  - name: Your tests fail when a used-up pass still has 10 rides
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/bus_pass rides_left <<'RS'
      fn rides_left(used: u32) -> u32 {
          if used >= 10 { 10 } else { 10 - used }
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/bus_pass
  sed -i 's/ride_left(0)/rides_left(0)/; s/rides_left("3")/rides_left(3)/' src/main.rs
  cargo test
```

```mistakes Common mistakes
- **Putting the test program's options before `--`.** `cargo test --show-output` is read by Cargo, which does not know it: `error: unexpected argument '--show-output' found`, with the tip `to pass '--show-output' as a value, use '-- --show-output'`. Write `cargo test -- --show-output`.
- **Thinking a filter must match the whole name.** `cargo test book` runs every test with `book` anywhere in its name, which may be more than you meant. Check the `filtered out` count.
- **Fixing the longest failure first.** A test of the whole bill fails when any piece of it is wrong. Fix the tests of the smallest pieces first; the big ones often pass after.
- **Reading an overflow as a failed assertion.** `attempt to multiply with overflow` at a line in your function means the function panicked; the test's assertion never ran.
- **Tests that rely on each other.** Tests run in parallel and in any order, so a test that needs another to have run first passes on some runs and fails on others. Make each test set up everything it uses.
```

## Words from this lesson

- **in parallel**: at the same time, on several threads; `cargo test` runs tests this way.
- **filter**: a word after `cargo test`; only tests whose names contain it run.
- **filtered out**: the count of tests a filter left out.
- **`#[ignore]`**: marks a test that `cargo test` skips until you run `cargo test -- --ignored`.
- **`--`**: separates Cargo's options from the test program's, as in `cargo test -- --show-output`.
- **stdout**: standard output, where `println!` writes; a test's printing is shown only when it fails, or with `--show-output`.
