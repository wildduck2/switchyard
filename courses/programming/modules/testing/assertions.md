---
id: assertions
title: Assertions
summary: "`assert_eq!` is one of three assertions. `assert!` checks that a condition is true and `assert_ne!` that two values differ, and each takes a message that says what went wrong. Structs need `PartialEq` and `Debug` before `assert_eq!` can compare them, and decimals are compared with a tolerance."
minutes: 35
objectives:
  - "Check a yes-or-no answer with `assert!`, and a value that must change with `assert_ne!`"
  - Add a message to an assertion that says which rule broke and with which value
  - "Compare structs by deriving `PartialEq` and `Debug`, and decimals with a tolerance"
sources:
  - title: The Rust Programming Language, Checking Results with assert!
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html#checking-results-with-the-assert-macro
  - title: The assert! macro in the standard library
    url: https://doc.rust-lang.org/std/macro.assert.html
  - title: The assert_eq! macro in the standard library
    url: https://doc.rust-lang.org/std/macro.assert_eq.html
resources:
  - title: The assert_ne! macro in the standard library
    url: https://doc.rust-lang.org/std/macro.assert_ne.html
    kind: reference
    note: "`assert_ne!` with its message form, and what it prints when it fails."
  - title: E0369 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0369.html
    kind: reference
    note: "The error for `==` on a type that cannot be compared, with the fix."
---

## Not every check is "equal to"

A freezer alarm asks a yes-or-no question: is it freezing in there? A heating system must change the temperature, and you may not care by exactly how much. A recipe app hands back a whole struct. `assert_eq!` from the last lesson compares two values, which fits some of these checks and not others. Rust has three **assertions**, lines that state something must be true and panic when it is not, and this lesson shows when to use each.

## `assert!`: a condition that must be true

`assert!(condition)` takes one `bool`, the kind of value an `if` takes. It does nothing when the condition is `true` and panics when it is `false`. A thermometer's `is_freezing` answers with a `bool`, and this one has a mistake, `<` where the rule says "0 and below":

```rust
// water freezes at 0 degrees Celsius and below
fn is_freezing(celsius: i32) -> bool {
    celsius < 0
}

fn main() {
    println!("is -3 freezing? {}", is_freezing(-3));
}

#[test]
fn minus_three_is_freezing() {
    assert!(is_freezing(-3));
}

#[test]
fn five_is_not_freezing() {
    assert!(!is_freezing(5));
}

#[test]
fn zero_is_freezing() {
    assert!(is_freezing(0));
}
```

```console
$ cargo test
   Compiling thermometer v0.1.0 (/home/learner/lab/testing/thermometer)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running unittests src/main.rs (target/debug/deps/thermometer-5b181a15be755437)

running 3 tests
test minus_three_is_freezing ... ok
test five_is_not_freezing ... ok
test zero_is_freezing ... FAILED

failures:

---- zero_is_freezing stdout ----

thread 'zero_is_freezing' (531216) panicked at src/main.rs:22:5:
assertion failed: is_freezing(0)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    zero_is_freezing

test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin thermometer`
```

- `assert!(is_freezing(-3))` reads like the sentence it checks: "-3 is freezing".
- `assert!(!is_freezing(5))` checks that something is false. Two `!` with two meanings sit side by side here: the one after `assert` is part of the macro's name, as in `println!`, and the one before `is_freezing` is "not", from [[expressions-and-operators]].
- The failure says `assertion failed: is_freezing(0)`, the condition exactly as you wrote it. There is no `left` and `right`, because there was only one value, and it was `false`.

You could write `assert_eq!(is_freezing(0), true)`, and it would work, but `assert!(is_freezing(0))` says the same in fewer words, and it is what Rust programmers expect to read. Changing `<` to `<=` fixes the function, and all three pass.

## Saying what went wrong

Each assertion takes a **message** after its values, written like `println!`, with `{}` for values. Here is the thermometer again, with `is_freezing`'s mistake still in it and a second function for a heating system:

```rust
// water freezes at 0 degrees Celsius and below
fn is_freezing(celsius: i32) -> bool {
    celsius < 0
}

// how many degrees the heating must add to reach the target; 0 if it is warm enough
fn degrees_to_add(reading: i32, target: i32) -> i32 {
    if reading > target {
        0
    } else {
        target - reading
    }
}

fn main() {
    println!("is -3 freezing? {}", is_freezing(-3));
    println!("from 17 to 21: add {}", degrees_to_add(17, 21));
}

#[test]
fn zero_is_freezing() {
    assert!(is_freezing(0), "water freezes at 0 degrees, so 0 should count as freezing");
}

#[test]
fn a_cold_room_is_heated_to_the_target() {
    let reading = 17;
    assert_eq!(degrees_to_add(reading, 21), 4, "from {} degrees to 21", reading);
}

#[test]
fn a_warm_room_needs_no_heat() {
    assert_eq!(degrees_to_add(25, 21), 0);
}

#[test]
fn heating_changes_a_cold_room() {
    assert_ne!(degrees_to_add(17, 21), 0);
}
```

```console
$ cargo test
   Compiling thermometer v0.1.0 (/home/learner/lab/testing/thermometer)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/thermometer-5b181a15be755437)

running 4 tests
test a_cold_room_is_heated_to_the_target ... ok
test a_warm_room_needs_no_heat ... ok
test heating_changes_a_cold_room ... ok
test zero_is_freezing ... FAILED

failures:

---- zero_is_freezing stdout ----

thread 'zero_is_freezing' (567703) panicked at src/main.rs:22:5:
water freezes at 0 degrees, so 0 should count as freezing
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    zero_is_freezing

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin thermometer`
```

For `assert!`, your message takes the place of `assertion failed: is_freezing(0)`, so it can say the rule that broke, not just the code. For `assert_eq!` the message is added to the end of the usual line. With `is_freezing` fixed, suppose the last line of `degrees_to_add` had been `target - reading + 1`:

```console
$ cargo test
   Compiling thermometer v0.1.0 (/home/learner/lab/testing/thermometer)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/thermometer-5b181a15be755437)

running 4 tests
test a_cold_room_is_heated_to_the_target ... FAILED
test heating_changes_a_cold_room ... ok
test a_warm_room_needs_no_heat ... ok
test zero_is_freezing ... ok

failures:

---- a_cold_room_is_heated_to_the_target stdout ----

thread 'a_cold_room_is_heated_to_the_target' (568361) panicked at src/main.rs:28:5:
assertion `left == right` failed: from 17 degrees to 21
  left: 5
 right: 4
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_cold_room_is_heated_to_the_target

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin thermometer`
```

`assertion `left == right` failed: from 17 degrees to 21`, then `left: 5` and `right: 4`. Write a message the way you wrote `panic!` messages in [[errors-and-debugging]]: the rule and the value, so that someone who never saw the test knows what broke.

## `assert_ne!`: a value that must differ

`assert_ne!(a, b)`, "assert not equal", passes when the two values are different and panics when they are the same. `heating_changes_a_cold_room` above uses it: in a cold room, the heating must add something. When it fails, it prints `assertion `left != right` failed` and the two values, which are equal.

`assert_ne!` rules out one wrong answer and accepts every other, so it checks much less than `assert_eq!`. A `degrees_to_add` that returned 1000 for a cold room would pass it. Use it when any answer but one is fine, such as a new ticket number that must not repeat the last one, and use `assert_eq!` whenever you know the exact answer.

## Comparing structs

`assert_eq!` compares with `==` and prints both values with `{:?}` when they differ, so it needs the type to have both abilities. A struct has neither until you ask for them:

```rust
struct Duration {
    hours: u32,
    minutes: u32,
}

fn from_minutes(total: u32) -> Duration {
    Duration { hours: total / 60, minutes: total % 60 }
}

fn main() {
    let film = from_minutes(135);
    println!("the film is {} h {} min", film.hours, film.minutes);
}

#[test]
fn a_long_film() {
    assert_eq!(from_minutes(135), Duration { hours: 2, minutes: 15 });
}
```

```console
$ cargo test
   Compiling duration v0.1.0 (/home/learner/lab/testing/duration)
error[E0369]: binary operation `==` cannot be applied to type `Duration`
  --> src/main.rs:17:5
   |
17 |     assert_eq!(from_minutes(135), Duration { hours: 2, minutes: 15 });
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |     |
   |     Duration
   |     Duration
   |
note: an implementation of `PartialEq` might be missing for `Duration`
  --> src/main.rs:1:1
   |
 1 | struct Duration {
   | ^^^^^^^^^^^^^^^ must implement `PartialEq`
help: consider annotating `Duration` with `#[derive(PartialEq)]`
   |
 1 + #[derive(PartialEq)]
 2 | struct Duration {
   |

error[E0277]: `Duration` doesn't implement `Debug`
  --> src/main.rs:17:5
   |
17 |     assert_eq!(from_minutes(135), Duration { hours: 2, minutes: 15 });
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ the trait `Debug` is not implemented for `Duration`
   |
help: consider annotating `Duration` with `#[derive(Debug)]`
   |
 1 + #[derive(Debug)]
 2 | struct Duration {
   |

Some errors have detailed explanations: E0277, E0369.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `duration` (bin "duration" test) due to 3 previous errors
```

These are the two abilities from [[structs]]: E0369 says `==` does not work on a `Duration`, and E0277 says it cannot be printed with `{:?}`. (rustc counts the second error twice, once for each side, and prints it once, which is why it says 3.) The line `#[derive(Debug, PartialEq)]` above `struct Duration` gives it both, and the test builds and passes. Now when a struct comparison fails, the report shows both structs, field by field. With `total % 6` in place of `total % 60`:

```console
$ cargo test
   Compiling duration v0.1.0 (/home/learner/lab/testing/duration)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/duration-5a0267a3276c96c7)

running 1 test
test a_long_film ... FAILED

failures:

---- a_long_film stdout ----

thread 'a_long_film' (618989) panicked at src/main.rs:18:5:
assertion `left == right` failed
  left: Duration { hours: 2, minutes: 3 }
 right: Duration { hours: 2, minutes: 15 }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_long_film

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin duration`
```

The hours agree and the minutes do not, which points at the `%` line.

## Comparing decimals

In [[how-computers-store-data]] you saw that most decimals are stored a tiny bit off, so `0.1 + 0.2` is not exactly `0.3`. A test that compares decimals with `assert_eq!` trips over it even when the code is right:

```rust
fn average(readings: &[f64]) -> f64 {
    let mut total = 0.0;
    for reading in readings {
        total += reading;
    }
    total / readings.len() as f64
}

fn main() {
    println!("{}", average(&[0.1, 0.2, 0.3]));
}

#[test]
fn average_of_three_readings() {
    assert_eq!(average(&[0.1, 0.2, 0.3]), 0.2);
}
```

```console
$ cargo test
   Compiling rain v0.1.0 (/home/learner/lab/testing/rain)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/rain-400abe0d35536606)

running 1 test
test average_of_three_readings ... FAILED

failures:

---- average_of_three_readings stdout ----

thread 'average_of_three_readings' (618537) panicked at src/main.rs:15:5:
assertion `left == right` failed
  left: 0.20000000000000004
 right: 0.2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    average_of_three_readings

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin rain`
```

The fix is the one from that module: check that the two numbers are close enough. The **tolerance** is how far apart they may be, and it should be far smaller than any real mistake but bigger than the rounding. `abs()` gives a number's size without its sign, so `-0.5` becomes `0.5`:

```rust
#[test]
fn average_of_three_readings() {
    let difference = average(&[0.1, 0.2, 0.3]) - 0.2;
    assert!(difference.abs() < 1e-9, "the average is off by {}", difference);
}
```

```console
$ cargo test
   Compiling rain v0.1.0 (/home/learner/lab/testing/rain)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/rain-400abe0d35536606)

running 1 test
test average_of_three_readings ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`1e-9` is 0.000000001. The rounding here is 0.00000000000000004, far smaller, and a real mistake in an average of rain readings would be far bigger.

## One failure ends the test

A test can hold several assertions, and they run in order. The first one that fails panics, and the panic ends the test, so the lines after it never run. That is one reason to keep each test about one example: when it fails, its name and its single assertion tell you what broke. The lesson "Tests as a description" comes back to this.

## Check yourself

What does `cargo test` report for this test?

```rust
fn is_even(n: u32) -> bool {
    n % 2 == 0
}

fn main() {
    println!("{}", is_even(4));
}

#[test]
fn even_numbers() {
    assert!(is_even(4));
    assert!(is_even(7));
    assert!(is_even(10));
}
```

```quiz
id: predict-first-failure
question: "What does the failure report of `even_numbers` say, and how many of its assertions ran?"
options:
  - text: "`assertion failed: is_even(7)`; the first two ran, and `is_even(10)` was never checked"
    correct: true
  - text: "`assertion failed: is_even(7)`; all three ran"
    why: "The failing assertion panics, and a panic ends the test on that line."
  - text: "`assertion `left == right` failed` with `left: false` and `right: true`"
    why: "`assert!` has only one value, the condition. It prints the condition's code, not `left` and `right`."
explain: "7 is odd, so the second `assert!` panics with its condition's code, and the test stops there."
```

```rust
// the next ticket in the queue: 1 to 99, then back to 1
fn next_ticket(last: u32) -> u32 {
    if last == 99 {
        1
    } else {
        last + 1
    }
}

fn main() {
    println!("{}", next_ticket(5));
}

#[test]
fn the_next_ticket_is_new() {
    assert_ne!(next_ticket(5), 5);
    assert_ne!(next_ticket(99), 99);
    assert_ne!(next_ticket(5), 6);
}
```

```quiz
id: predict-assert-ne
question: What does the failure report of `the_next_ticket_is_new` say?
options:
  - text: "`assertion `left != right` failed`, with `left: 6` and `right: 6`"
    correct: true
  - text: "It does not fail; every ticket is new"
    why: "The third line asserts that `next_ticket(5)` is not 6, and it is 6."
  - text: "`assertion `left != right` failed`, with `left: 1` and `right: 99`"
    why: "`next_ticket(99)` is 1, which is not 99, so the second line passes."
explain: "`assert_ne!` panics when both values are the same, here 6 and 6. The third line is a wrong test, not a wrong function."
```

```rust
fn seats_left(booked: u32) -> u32 {
    50 - booked
}

fn main() {
    println!("{}", seats_left(10));
}

#[test]
fn plenty_of_seats_are_left() {
    let left = seats_left(48);
    assert!(left > 5, "only {} seats left", left);
}
```

```quiz
id: predict-assert-message
question: "Which line does the failure report of `plenty_of_seats_are_left` show under `panicked at src/main.rs:12:5:`?"
options:
  - text: "`only 2 seats left`"
    correct: true
  - text: "`assertion failed: left > 5`"
    why: "With a message, `assert!` prints the message in place of the condition."
  - text: "`only {} seats left`"
    why: "The message is filled in like `println!`: `{}` becomes the value of `left`, 2."
explain: "50 minus 48 is 2, which is not more than 5, so the message is printed with 2 in it."
```

```quiz
id: which-assertion
question: "A test must check that `shopping_list(...)` gives back a list with something in it. Which line fits best?"
options:
  - text: "`assert!(!list.is_empty());`"
    correct: true
  - text: "`assert_eq!(list.is_empty(), false);`"
    why: "It works, but comparing a `bool` with `false` is the long way to write `assert!(!...)`."
  - text: "`assert_ne!(list.len(), 1);`"
    why: "That rules out only a length of 1. An empty list, length 0, would pass."
explain: "A yes-or-no check is `assert!`, and `!` turns \"is empty\" into \"is not empty\"."
```

## Practice

**Prepare the sandbox for this task** makes `freezer`, `recipe` and `rain_gauge` in `~/lab/testing`, if they are not there yet.

```task
id: freezer-asserts
title: Yes or no, with assert!
goal: |
  `~/lab/testing/freezer` has two functions that answer yes or no: `is_freezing` (0 degrees and below) and `is_safe_for_food` (-18 degrees and below). Add at least 5 tests to the bottom of `src/main.rs`, one for each of these examples:

  - -20 degrees is safe for food;
  - -18 degrees is safe for food;
  - -17 degrees is not safe for food;
  - 0 degrees is freezing;
  - 1 degree is not freezing.

  Use `assert!`, with `!` for the "not" examples, and never compare with `true` or `false`. Do not change the functions.
hints:
  - "`assert!(is_safe_for_food(-20));` checks a yes; `assert!(!is_safe_for_food(-17));` checks a no."
  - "Each example is its own function with `#[test]` above it."
folder: /home/learner/lab/testing/freezer
setup: |
  @include shared/assertions.sh
checks:
  - name: cargo test runs at least 5 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/freezer 5
    expect: ok
  - name: The tests use assert!, never true or false
    run: |
      f=/home/learner/lab/testing/freezer/src/main.rs
      n=$(grep -c 'assert!(' "$f")
      if [ "$n" -ge 5 ]; then echo "at least 5 lines with assert!"; else echo "$n lines with assert!"; fi
      grep -c -E '(true|false)[[:space:]]*[,)]|[=!]=[[:space:]]*(true|false)' "$f"
    expect: |-
      at least 5 lines with assert!
      0
  - name: Your tests fail when -18 does not count as safe
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/freezer is_safe_for_food <<'RS'
      fn is_safe_for_food(celsius: i32) -> bool {
          celsius < -18
      }
      RS
    expect: caught
  - name: Your tests fail when -17 counts as safe
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/freezer is_safe_for_food <<'RS'
      fn is_safe_for_food(celsius: i32) -> bool {
          celsius <= -17
      }
      RS
    expect: caught
  - name: Your tests fail when 0 does not count as freezing
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/freezer is_freezing <<'RS'
      fn is_freezing(celsius: i32) -> bool {
          celsius < 0
      }
      RS
    expect: caught
  - name: Your tests fail when 1 counts as freezing
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/freezer is_freezing <<'RS'
      fn is_freezing(celsius: i32) -> bool {
          celsius <= 1
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/freezer
  grep -q 'fn minus_twenty_is_safe_for_food(' src/main.rs || cat >> src/main.rs <<'RS'

  #[test]
  fn minus_twenty_is_safe_for_food() {
      assert!(is_safe_for_food(-20));
  }

  #[test]
  fn minus_eighteen_is_safe_for_food() {
      assert!(is_safe_for_food(-18));
  }

  #[test]
  fn minus_seventeen_is_not_safe_for_food() {
      assert!(!is_safe_for_food(-17));
  }

  #[test]
  fn zero_is_freezing() {
      assert!(is_freezing(0));
  }

  #[test]
  fn one_is_not_freezing() {
      assert!(!is_freezing(1));
  }
  RS
  cargo test
```

```task
id: compare-ingredients
title: A test that compares structs
goal: |
  `~/lab/testing/recipe` scales a recipe's ingredient to a number of servings, and it has one test, which compares two `Ingredient` structs with `assert_eq!`. `cargo test` does not build it. Without changing the test, make it build, then read what the failing test says and fix `scale`, so that the test passes and the build has no warnings.
hints:
  - "rustc's two errors each name an ability the struct is missing. One `#[derive(...)]` line above `struct Ingredient` can give both."
  - "Once it builds, `left` is what `scale` returned and `right` what the test expects: four servings need four times the grams."
folder: /home/learner/lab/testing/recipe
setup: |
  @include shared/assertions.sh
checks:
  - name: cargo test builds, and the test passes
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/recipe 1
    expect: ok
  - name: The test is unchanged, and Ingredient derives PartialEq
    run: |
      f=/home/learner/lab/testing/recipe/src/main.rs
      grep -c -F 'assert_eq!(scale(&flour, 4), Ingredient { name: String::from("flour"), grams: 800 });' "$f"
      grep -c -E '^#\[derive\(.*PartialEq' "$f"
    expect: |-
      1
      1
  - name: scale multiplies the grams by the servings and keeps the name
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/recipe <<'RS'
      #[test]
      fn grade_scale() {
          let sugar = Ingredient { name: String::from("sugar"), grams: 50 };
          let more = scale(&sugar, 3);
          assert_eq!(more.grams, 150);
          assert_eq!(more.name, "sugar");
          assert_eq!(scale(&sugar, 1).grams, 50);
          assert_eq!(scale(&sugar, 0).grams, 0);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/recipe
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/recipe
  cat > src/main.rs <<'RS'
  // how much of an ingredient one serving needs
  #[derive(Debug, PartialEq)]
  struct Ingredient {
      name: String,
      grams: u32,
  }

  // how much of the ingredient a number of servings needs
  fn scale(ingredient: &Ingredient, servings: u32) -> Ingredient {
      Ingredient {
          name: ingredient.name.clone(),
          grams: ingredient.grams * servings,
      }
  }

  fn main() {
      let flour = Ingredient { name: String::from("flour"), grams: 200 };
      let for_four = scale(&flour, 4);
      println!("{} g of {}", for_four.grams, for_four.name);
  }

  #[test]
  fn four_servings_need_four_times_the_flour() {
      let flour = Ingredient { name: String::from("flour"), grams: 200 };
      assert_eq!(scale(&flour, 4), Ingredient { name: String::from("flour"), grams: 800 });
  }
  RS
  cargo test
```

```task
id: close-enough
title: Close enough
goal: |
  `~/lab/testing/rain_gauge` works out the average of a day's rain readings. The function is right, but its test fails, because it compares decimals with `assert_eq!`. Change the test so that it checks that the average of `0.1`, `0.2` and `0.3` is within `1e-9` of `0.2`, with `assert!`. Do not change `average`.
hints:
  - "Work out the difference first: `let difference = average(&[0.1, 0.2, 0.3]) - 0.2;`"
  - "`difference.abs()` is its size without the sign, so `assert!(difference.abs() < 1e-9);` checks that it is small."
folder: /home/learner/lab/testing/rain_gauge
setup: |
  @include shared/assertions.sh
checks:
  - name: cargo test runs the test, and it passes
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/rain_gauge 1
    expect: ok
  - name: The test uses assert! and abs()
    run: |
      f=/home/learner/lab/testing/rain_gauge/src/main.rs
      if grep -q 'assert!(' "$f" && grep -q 'abs()' "$f"; then echo "assert! and abs()"; else echo "assert! or abs() is missing"; fi
    expect: assert! and abs()
  - name: Your test still fails when the average is off by 0.001
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/rain_gauge average <<'RS'
      fn average(readings: &[f64]) -> f64 {
          let mut total = 0.0;
          for reading in readings {
              total += reading;
          }
          total / readings.len() as f64 + 0.001
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/rain_gauge
  cat > src/main.rs <<'RS'
  // the average of a day's rain readings, in millimetres
  fn average(readings: &[f64]) -> f64 {
      let mut total = 0.0;
      for reading in readings {
          total += reading;
      }
      total / readings.len() as f64
  }

  fn main() {
      println!("average: {} mm", average(&[0.1, 0.2, 0.3]));
  }

  #[test]
  fn average_of_three_readings() {
      let difference = average(&[0.1, 0.2, 0.3]) - 0.2;
      assert!(difference.abs() < 1e-9, "the average is off by {}", difference);
  }
  RS
  cargo test
```

```mistakes Common mistakes
- **Giving `assert!` a value that is not a `bool`.** `assert!(degrees_to_add(17, 21));` gives ``error[E0308]: mismatched types`` with ``expected `bool`, found `i32` ``. `assert!` takes a condition; to check a number, compare it, `assert_eq!(degrees_to_add(17, 21), 4)`.
- **Comparing structs that cannot be compared.** ``error[E0369]: binary operation `==` cannot be applied to type `Duration` `` and ``error[E0277]: `Duration` doesn't implement `Debug` ``: add `#[derive(Debug, PartialEq)]` above the struct.
- **Comparing decimals with `assert_eq!`.** `left: 0.20000000000000004`, `right: 0.2` fails although the code is right. Check that the difference is smaller than a tolerance.
- **A message value with no `{}` for it.** `assert!(left > 5, "only a few seats left", left);` gives `error: argument never used`, with `help: format specifiers use curly braces, consider adding a format specifier`. Put a `{}` in the message where the value goes.
- **Using `assert_ne!` where you know the answer.** It rules out one value and lets every other through. If you know the answer is 4, write `assert_eq!(..., 4)`.
```

## Words from this lesson

- **assertion**: a line that states something must be true, and panics when it is not.
- **`assert!`**: checks that a `bool` condition is `true`; it prints the condition when it fails.
- **`assert_ne!`**: checks that two values are different, "assert not equal".
- **message**: the text after an assertion's values, written like `println!`, printed when it fails.
- **tolerance**: how far apart two decimals may be and still count as the same answer.
- **`abs()`**: a number's size without its sign, so `-0.5` becomes `0.5`.
