---
id: test-first
title: Writing the test first
summary: "Writing the test before the code means deciding what \"done\" looks like before you start. Test-driven development goes round a short loop: a test that fails (red), the least code that makes it pass (green), then tidying the code while the tests stay green. Seeing every test fail first proves it can catch a mistake."
minutes: 40
objectives:
  - "Go round the loop of red, green and refactor, one small test at a time"
  - "Start a function as a stub with `todo!()` and grow it until its tests pass"
  - Tell a test that can fail from one that cannot, by watching it fail first
sources:
  - title: Martin Fowler, Test Driven Development
    url: https://martinfowler.com/bliki/TestDrivenDevelopment.html
  - title: The Rust Programming Language, Adding Functionality with Test Driven Development
    url: https://doc.rust-lang.org/book/ch12-04-testing-the-librarys-functionality.html
  - title: The todo! macro in the standard library
    url: https://doc.rust-lang.org/std/macro.todo.html
resources:
  - title: Leap, on Exercism's Rust track
    url: https://exercism.org/tracks/rust/exercises/leap
    kind: lab
    note: "This lesson's leap-year function as an exercise, with its tests waiting for you to make them pass."
  - title: Martin Fowler, Definition of Refactoring
    url: https://martinfowler.com/bliki/DefinitionOfRefactoring.html
    kind: article
    note: "A short page on what refactoring is and is not."
---

## Deciding what "done" means

Until now you have written a function, then tested it. Turn that round. Before you write a line of the function, write a test that says what it must do, and watch the test fail because the function does not do it yet. Then write the function until the test passes. You know exactly when you are done, because the tests say so, and you never write a test that could not have failed. [[problem-solving]] had you work examples by hand before writing code; writing the test first turns those examples straight into checks.

## Red, green, refactor

Working this way is called **test-driven development**, **TDD** for short. It goes round a loop:

```text
          +-----------------------------------+
          |                                   |
          v                                   |
    +-----------+      +-----------+      +-----------+
    |    RED    | ---> |   GREEN   | ---> | REFACTOR  |
    | write one | run  | write the | run  | tidy the  |
    | test that | it,  | least     | the  | code, the |
    | fails     | see  | code that | tests| tests stay|
    |           | it   | passes    |      | green     |
    |           | fail |           |      |           |
    +-----------+      +-----------+      +-----------+
```

- **Red**: write one test for the next small piece of behaviour, and run it. It fails. Test runners in many tools show failures in red, hence the name.
- **Green**: change the code as little as you can to make that test pass, and run all the tests. They pass.
- **Refactor**: make the code clearer without changing what it does, and run the tests again to prove you did not change it. To **refactor** is to change how code is written while it does exactly the same thing.

Then back to red with the next test. Before you start, write a list of the examples you will turn into tests, ordinary ones and edge cases, and work down it one at a time.

## A leap year, one test at a time

A leap year has 366 days. The rule, from the calendar most of the world uses: a year divisible by 4 is a leap year, except a year divisible by 100, which is not, except a year divisible by 400, which is. The list of examples: 2024 is a leap year; 1900 is not; 2000 is; 2023 is not.

### Red: a stub and the first test

The function does not exist yet, but the test needs something to call. A **stub** is a function with the right name, parameters and return type and a placeholder for a body. `todo!()` is that placeholder: it builds, and if it ever runs, it panics with `not yet implemented`.

```rust
fn is_leap_year(year: u32) -> bool {
    todo!()
}

fn main() {
    println!("2024: {}", is_leap_year(2024));
}

#[test]
fn a_year_divisible_by_4_is_a_leap_year() {
    assert!(is_leap_year(2024));
}
```

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
warning: unused variable: `year`
 --> src/main.rs:1:17
  |
1 | fn is_leap_year(year: u32) -> bool {
  |                 ^^^^ help: if this is intentional, prefix it with an underscore: `_year`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `leap_years` (bin "leap_years" test) generated 1 warning (run `cargo fix --bin "leap_years" -p leap_years --tests` to apply 1 suggestion)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 1 test
test a_year_divisible_by_4_is_a_leap_year ... FAILED

failures:

---- a_year_divisible_by_4_is_a_leap_year stdout ----

thread 'a_year_divisible_by_4_is_a_leap_year' (828706) panicked at src/main.rs:2:5:
not yet implemented
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_year_divisible_by_4_is_a_leap_year

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin leap_years`
```

Red, for the right reason: the panic is at line 2, the `todo!()`, with `not yet implemented`. The warning is expected too: the stub does not use `year` yet, and it goes away once the body does. Ignore its `help` here: an underscore would be wrong for a parameter you are about to use.

### Green: the least code that passes

The least code that makes 2024 a leap year is the first part of the rule:

```rust
fn is_leap_year(year: u32) -> bool {
    year % 4 == 0
}
```

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 1 test
test a_year_divisible_by_4_is_a_leap_year ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Green. It is not the whole rule yet, and that is the point: each step adds only what a failing test asks for.

### Red again: 1900

The next example is the first exception:

```rust
#[test]
fn a_century_is_not_a_leap_year() {
    assert!(!is_leap_year(1900));
}
```

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 2 tests
test a_year_divisible_by_4_is_a_leap_year ... ok
test a_century_is_not_a_leap_year ... FAILED

failures:

---- a_century_is_not_a_leap_year stdout ----

thread 'a_century_is_not_a_leap_year' (830564) panicked at src/main.rs:16:5:
assertion failed: !is_leap_year(1900)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_century_is_not_a_leap_year

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin leap_years`
```

1900 is divisible by 4, so the function says yes. Green again means adding the exception, `year % 4 == 0 && year % 100 != 0`, and then both tests pass: `test result: ok. 2 passed; 0 failed`.

### Red, then green: 2000

```rust
#[test]
fn every_400_years_is_a_leap_year() {
    assert!(is_leap_year(2000));
}
```

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 3 tests
test a_century_is_not_a_leap_year ... ok
test a_year_divisible_by_4_is_a_leap_year ... ok
test every_400_years_is_a_leap_year ... FAILED

failures:

---- every_400_years_is_a_leap_year stdout ----

thread 'every_400_years_is_a_leap_year' (830714) panicked at src/main.rs:21:5:
assertion failed: is_leap_year(2000)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    every_400_years_is_a_leap_year

test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin leap_years`
```

The exception to the exception: `(year % 4 == 0 && year % 100 != 0) || year % 400 == 0`.

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 3 tests
test a_century_is_not_a_leap_year ... ok
test a_year_divisible_by_4_is_a_leap_year ... ok
test every_400_years_is_a_leap_year ... ok

test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

### Refactor: clearer, still green

The condition works, but it is hard to read, with its brackets and `&&` and `||`. The rule reads best from its last exception back, and an `else if` chain from [[decisions]] says it that way. Here is the whole file after the refactor, with the last example on the list, 2023, as a fourth test:

```rust
fn is_leap_year(year: u32) -> bool {
    if year % 400 == 0 {
        true
    } else if year % 100 == 0 {
        false
    } else {
        year % 4 == 0
    }
}

fn main() {
    println!("2024: {}", is_leap_year(2024));
}

#[test]
fn a_year_divisible_by_4_is_a_leap_year() {
    assert!(is_leap_year(2024));
}

#[test]
fn a_century_is_not_a_leap_year() {
    assert!(!is_leap_year(1900));
}

#[test]
fn every_400_years_is_a_leap_year() {
    assert!(is_leap_year(2000));
}

#[test]
fn other_years_are_not_leap_years() {
    assert!(!is_leap_year(2023));
}
```

```console
$ cargo test
   Compiling leap_years v0.1.0 (/home/learner/lab/testing/leap_years)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/leap_years-89dadd112a91b597)

running 4 tests
test a_century_is_not_a_leap_year ... ok
test every_400_years_is_a_leap_year ... ok
test other_years_are_not_leap_years ... ok
test a_year_divisible_by_4_is_a_leap_year ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The function is written differently and the tests prove it does the same thing. That is what makes refactoring safe: without tests, tidying code is a gamble. The 2023 test passed the first time it ran, which is fine for the last example on a list that is already covered, but it is worth a second look every time it happens, as the next section says.

## Why see it fail first

A test that has never failed might not be able to. These are easy to write by accident:

- a test that calls the function and forgets to assert anything;
- a test that asserts the wrong thing, such as `assert_eq!(fee(3), fee(3))`, which compares the function's answer with itself;
- a test whose `#[test]` line is missing, so it never runs at all.

Each one passes, says `ok`, and checks nothing. Running a new test before the code exists, and seeing it fail with the message you expected, is the cheapest proof that it really checks something. When a new test passes on its first run, stop and ask why: either the code already does it, which is fine, or the test is broken.

## Check yourself

```rust
// days are numbered 1 for Monday to 7 for Sunday
fn is_weekend(day: u32) -> bool {
    day == 7
}

fn main() {
    println!("{}", is_weekend(7));
}

#[test]
fn saturday_is_a_weekend_day() {
    is_weekend(6);
}

#[test]
fn sunday_is_a_weekend_day() {
    assert!(is_weekend(7));
}
```

```quiz
id: predict-no-assert
question: "`is_weekend(6)` is `false`, which is wrong: Saturday is a weekend day. What does `cargo test` report?"
options:
  - text: "`test result: ok. 2 passed; 0 failed`"
    correct: true
  - text: "`saturday_is_a_weekend_day` fails with `assertion failed`"
    why: "There is no assertion in it. It calls the function, throws the answer away, and ends, which counts as a pass."
  - text: "A warning that the result of `is_weekend(6)` is unused, and 1 failed"
    why: "Rust does not warn about an unused `bool` here, and a test without an assertion cannot fail."
explain: "A test passes unless it panics. `saturday_is_a_weekend_day` checks nothing. Writing it first, against a stub, would have shown it pass when it should fail."
```

```rust
fn word_count(text: &str) -> usize {
    todo!()
}

fn main() {
    println!("{}", word_count("hello world"));
}

#[test]
fn two_words() {
    assert_eq!(word_count("hello world"), 2);
}

#[test]
fn no_words() {
    assert_eq!(word_count(""), 0);
}
```

```quiz
id: predict-stub
question: "What does `cargo test` report for the stub above, apart from a warning?"
options:
  - text: "Both tests fail, each with `not yet implemented` at `src/main.rs:2:5`, and `0 passed; 2 failed`"
    correct: true
  - text: "It does not build, because `word_count` has no body"
    why: "`todo!()` is a body. It builds, and panics when it runs."
  - text: "`no_words` passes, because an empty text has 0 words"
    why: "`word_count` never gets as far as counting; `todo!()` panics before any answer exists."
explain: "Every test that calls a stub fails on the `todo!()` line. That is red for the right reason, and the start of the loop."
```

```quiz
id: after-red
question: "You have just seen a new test fail with the message you expected. What do you do next?"
options:
  - text: "Change the code as little as you can to make that test pass, then run all the tests"
    correct: true
  - text: "Write the rest of the function in one go, since you know what it must do"
    why: "Small steps keep you on the loop: each change answers one failing test, and a mistake is in the last few lines you wrote."
  - text: "Tidy the code"
    why: "Refactoring comes after green. Tidying red code mixes two changes, and the tests cannot tell you which one broke something."
explain: "Red, then green, then refactor. Green means the least code that passes."
```

```quiz
id: refactor-meaning
question: "Which of these is a refactor?"
options:
  - text: "Rewriting a condition full of `&&` and `||` as an `else if` chain that gives the same answers"
    correct: true
  - text: "Changing a function so that 1900 counts as a leap year"
    why: "That changes what the function does. A refactor keeps the behaviour and every test result the same."
  - text: "Deleting a failing test"
    why: "That hides a problem. A refactor changes the code and leaves the tests green."
explain: "To refactor is to change how code is written while it does exactly the same thing, and the tests are how you know it does."
```

## Practice

**Prepare the sandbox for this task** makes `parking` and `postage` in `~/lab/testing`, if they are not there yet.

```task
id: parking-green
title: Make the tests pass
goal: |
  `~/lab/testing/parking` is a car park's fee, written test first by someone else: its six tests are done, and `parking_fee` is still a stub. The rule: the first 30 minutes are free; after that, each hour or part of an hour costs 150 cents; and a day's parking never costs more than 1000 cents. Make the tests pass one at a time: run `cargo test`, pick a failing test, write the least code that makes it pass, and run again. Keep all six tests as they are. When they pass, the build must have no warnings.
hints:
  - "Start with `the_first_30_minutes_are_free`: an `if` that returns 0 for 30 minutes or less."
  - "After the free 30 minutes, the paid minutes are `minutes - 30`. Dividing by 60 drops the remainder, so add 59 first to count a part of an hour as a whole one: `(paid + 59) / 60`."
  - "The last test needs a cap: if the fee is over 1000, the answer is 1000."
folder: /home/learner/lab/testing/parking
setup: |
  @include shared/test-first.sh
checks:
  - name: cargo test runs at least 6 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/parking 6
    expect: ok
  - name: The six tests are still there, unchanged
    run: |
      grep -c -F -e 'assert_eq!(parking_fee(30), 0);' -e 'assert_eq!(parking_fee(31), 150);' -e 'assert_eq!(parking_fee(90), 150);' -e 'assert_eq!(parking_fee(91), 300);' -e 'assert_eq!(parking_fee(390), 900);' -e 'assert_eq!(parking_fee(600), 1000);' /home/learner/lab/testing/parking/src/main.rs
    expect: "6"
  - name: parking_fee follows the rule for other stays too
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/parking <<'RS'
      #[test]
      fn grade_parking() {
          assert_eq!(parking_fee(1), 0);
          assert_eq!(parking_fee(29), 0);
          assert_eq!(parking_fee(60), 150);
          assert_eq!(parking_fee(150), 300);
          assert_eq!(parking_fee(151), 450);
          assert_eq!(parking_fee(450), 1000);
          assert_eq!(parking_fee(5000), 1000);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/parking
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/parking
  cat > src/main.rs <<'RS'
  // the first 30 minutes are free; after that each hour or part of an hour costs 150 cents,
  // and a day's parking never costs more than 1000 cents
  fn parking_fee(minutes: u32) -> u32 {
      if minutes <= 30 {
          return 0;
      }
      let hours = (minutes - 30 + 59) / 60;
      let fee = hours * 150;
      if fee > 1000 { 1000 } else { fee }
  }

  fn main() {
      for minutes in [20, 45, 200, 900] {
          println!("{minutes} minutes: {} cents", parking_fee(minutes));
      }
  }

  #[test]
  fn the_first_30_minutes_are_free() {
      assert_eq!(parking_fee(0), 0);
      assert_eq!(parking_fee(30), 0);
  }

  #[test]
  fn minute_31_starts_the_first_hour() {
      assert_eq!(parking_fee(31), 150);
  }

  #[test]
  fn a_whole_hour_after_the_free_time_costs_150() {
      assert_eq!(parking_fee(90), 150);
  }

  #[test]
  fn the_next_minute_starts_another_hour() {
      assert_eq!(parking_fee(91), 300);
  }

  #[test]
  fn six_hours_cost_900() {
      assert_eq!(parking_fee(390), 900);
  }

  #[test]
  fn a_day_never_costs_more_than_1000() {
      assert_eq!(parking_fee(600), 1000);
      assert_eq!(parking_fee(1440), 1000);
  }
  RS
  cargo test
```

```task
id: postage-test-first
title: Postage, test first
goal: |
  `~/lab/testing/postage` has a stub, `postage(grams)`, and no tests. Write the tests first, then the function. The spec:

  - a letter of 1 to 100 grams needs a stamp of 85 cents;
  - 101 to 250 grams, 155 cents;
  - 251 to 500 grams, 210 cents;
  - over 500 grams is not a letter, and 0 grams is nothing to send: for both, `postage` gives `None`.

  So `postage(100)` is `Some(85)` and `postage(501)` is `None`. Write at least 5 tests, run them against the stub and see them fail, then write `postage` until they all pass, with no warnings. Test every boundary: the checks run your tests on versions of `postage` with a mistake at each one.
hints:
  - "List the examples first: 0, 1, 100, 101, 250, 251, 500 and 501 grams, each with its answer."
  - "`assert_eq!(postage(100), Some(85));` and `assert_eq!(postage(501), None);` are two of them."
  - "One `if` for the two `None` cases, then `else if` for each weight band, from the lightest up."
folder: /home/learner/lab/testing/postage
setup: |
  @include shared/test-first.sh
checks:
  - name: cargo test runs at least 5 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/postage 5
    expect: ok
  - name: postage follows the spec
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/postage <<'RS'
      #[test]
      fn grade_postage() {
          assert_eq!(postage(0), None);
          assert_eq!(postage(1), Some(85));
          assert_eq!(postage(100), Some(85));
          assert_eq!(postage(101), Some(155));
          assert_eq!(postage(250), Some(155));
          assert_eq!(postage(251), Some(210));
          assert_eq!(postage(500), Some(210));
          assert_eq!(postage(501), None);
          assert_eq!(postage(2000), None);
      }
      RS
    expect: ok
  - name: Your tests fail when 0 grams needs a stamp
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/postage postage <<'RS'
      fn postage(grams: u32) -> Option<u32> {
          if grams > 500 { None } else if grams <= 100 { Some(85) } else if grams <= 250 { Some(155) } else { Some(210) }
      }
      RS
    expect: caught
  - name: Your tests fail when 100 grams costs 155
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/postage postage <<'RS'
      fn postage(grams: u32) -> Option<u32> {
          if grams == 0 || grams > 500 { None } else if grams < 100 { Some(85) } else if grams <= 250 { Some(155) } else { Some(210) }
      }
      RS
    expect: caught
  - name: Your tests fail when 250 grams costs 210
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/postage postage <<'RS'
      fn postage(grams: u32) -> Option<u32> {
          if grams == 0 || grams > 500 { None } else if grams <= 100 { Some(85) } else if grams < 250 { Some(155) } else { Some(210) }
      }
      RS
    expect: caught
  - name: Your tests fail when 500 grams is not a letter
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/postage postage <<'RS'
      fn postage(grams: u32) -> Option<u32> {
          if grams == 0 || grams >= 500 { None } else if grams <= 100 { Some(85) } else if grams <= 250 { Some(155) } else { Some(210) }
      }
      RS
    expect: caught
  - name: Your tests fail when 501 grams is still a letter
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/postage postage <<'RS'
      fn postage(grams: u32) -> Option<u32> {
          if grams == 0 || grams > 501 { None } else if grams <= 100 { Some(85) } else if grams <= 250 { Some(155) } else { Some(210) }
      }
      RS
    expect: caught
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/postage
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/postage
  cat > src/main.rs <<'RS'
  // the stamp a letter needs, in cents, from its weight in grams
  fn postage(grams: u32) -> Option<u32> {
      if grams == 0 || grams > 500 {
          None
      } else if grams <= 100 {
          Some(85)
      } else if grams <= 250 {
          Some(155)
      } else {
          Some(210)
      }
  }

  fn main() {
      for grams in [20, 180, 400, 900] {
          println!("{grams} g: {:?}", postage(grams));
      }
  }

  #[test]
  fn zero_grams_is_nothing_to_send() {
      assert_eq!(postage(0), None);
  }

  #[test]
  fn up_to_100_grams_costs_85() {
      assert_eq!(postage(1), Some(85));
      assert_eq!(postage(100), Some(85));
  }

  #[test]
  fn from_101_to_250_grams_costs_155() {
      assert_eq!(postage(101), Some(155));
      assert_eq!(postage(250), Some(155));
  }

  #[test]
  fn from_251_to_500_grams_costs_210() {
      assert_eq!(postage(251), Some(210));
      assert_eq!(postage(500), Some(210));
  }

  #[test]
  fn over_500_grams_is_not_a_letter() {
      assert_eq!(postage(501), None);
  }
  RS
  cargo test
```

```mistakes Common mistakes
- **Writing the whole function before the first test.** Then every test is written to match code you already have, and none of them is seen failing. Write one test, see it fail, then write the code for it.
- **A test that fails for the wrong reason.** Red should be the panic you expected: `not yet implemented` from the stub, or an assertion with the values you predicted. A compiler error is not red, it is a test that does not build yet; fix it first.
- **Doing more than green asks.** Adding the 400-year rule while the 1900 test is the only one failing means code no test has asked for. Wait for its test.
- **Taking the `help` on a stub's unused parameter.** ``warning: unused variable: `year` `` suggests `_year`. The warning goes away by itself once the body uses `year`, so leave the name alone.
- **Changing what the code does in a refactor.** If a test goes red while you tidy, you changed the behaviour. Undo the last change, and tidy in smaller steps.
```

## Words from this lesson

- **test-driven development (TDD)**: writing each test before the code that makes it pass, one small step at a time.
- **red**: the step where a new test fails, because the code does not do that yet.
- **green**: the step where you write the least code that makes the failing test pass.
- **refactor**: to change how code is written while it does exactly the same thing; the tests prove it still does.
- **stub**: a function with the right name, parameters and return type, and a placeholder for a body.
- **`todo!()`**: the placeholder body for a stub; it builds, and panics with `not yet implemented` when it runs.
