---
id: edge-cases
title: Edge cases
summary: "Bugs hide at the edges: an empty list, a single item, zero, a negative number, the exact score where a grade changes. Sort a function's inputs into groups it treats alike, test one ordinary value from each group and the values on both sides of every line between groups, and add the empty and the extreme ones."
minutes: 35
objectives:
  - Say what an edge case is, and why a function that passes ordinary tests can still be wrong
  - Split a function's inputs into groups it treats alike, and find the boundaries between them
  - Pick the edge cases for numbers, lists and text, and write a test for each
sources:
  - title: How to Design Programs, Designing with Itemizations
    url: https://htdp.org/2023-8-14/Book/part_one.html#%28part._sec~3adesign-itemization%29
  - title: The Rust Programming Language, How to Write Tests
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html
resources:
  - title: Rustlings, the tests exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/17_tests
    kind: lab
    note: Small programs whose tests you fix or finish, for more practice.
  - title: Exercism's Rust track
    url: https://exercism.org/tracks/rust
    kind: lab
    note: "Practice problems that come with their tests; reading them is a lesson in edge cases."
---

## The ordinary case is the easy one

Write a function that finds the warmest reading of the day, test it on a normal day, and it works. Then winter comes, every reading is below zero, and your thermometer says the warmest was 0 degrees. The mistake was there all along. The test only asked about a normal day, and the mistake shows up only at an **edge case**: an input at the edge of what a function handles, or at the point where its answer changes. This lesson is about finding those inputs before your users do.

## A function that passes its test

```rust
// the warmest reading of the day, or None when there are no readings
fn warmest(readings: &[i32]) -> Option<i32> {
    if readings.is_empty() {
        return None;
    }
    let mut best = 0;
    for reading in readings {
        if *reading > best {
            best = *reading;
        }
    }
    Some(best)
}

fn main() {
    println!("{:?}", warmest(&[12, 18, 15]));
}

#[test]
fn an_ordinary_day() {
    assert_eq!(warmest(&[12, 18, 15]), Some(18));
}
```

`cargo test` says `1 passed`. Now think like someone trying to break it. What lists could the readings be?

- no readings at all: an empty list;
- exactly one reading;
- the warmest reading first, or last, where loops often go wrong;
- every reading below zero.

Each of those becomes a test:

```rust
#[test]
fn no_readings_give_none() {
    assert_eq!(warmest(&[]), None);
}

#[test]
fn one_reading_is_the_warmest() {
    assert_eq!(warmest(&[7]), Some(7));
}

#[test]
fn the_warmest_can_be_first() {
    assert_eq!(warmest(&[20, 3, 5]), Some(20));
}

#[test]
fn the_warmest_can_be_last() {
    assert_eq!(warmest(&[3, 5, 20]), Some(20));
}

#[test]
fn a_day_below_freezing() {
    assert_eq!(warmest(&[-5, -2, -9]), Some(-2));
}
```

```console
$ cargo test
   Compiling readings v0.1.0 (/home/learner/lab/testing/readings)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/readings-ebead04ca5ac1a38)

running 6 tests
test an_ordinary_day ... ok
test a_day_below_freezing ... FAILED
test no_readings_give_none ... ok
test one_reading_is_the_warmest ... ok
test the_warmest_can_be_first ... ok
test the_warmest_can_be_last ... ok

failures:

---- a_day_below_freezing stdout ----

thread 'a_day_below_freezing' (752182) panicked at src/main.rs:46:5:
assertion `left == right` failed
  left: Some(0)
 right: Some(-2)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    a_day_below_freezing

test result: FAILED. 5 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin readings`
```

`Some(0)`: the function started its search with `best = 0`, a reading nobody took, and no reading below zero ever beat it. Starting from the first real reading, `let mut best = readings[0];`, fixes it, and the empty-list check above that line makes sure there is a first reading. All six pass. Five of the six tests passed on the broken function; only the one that went looking for trouble found it.

## Groups and boundaries

Most functions treat their inputs in a few **groups**: inputs the function handles the same way, so that if it is right for one of them it is very likely right for all. Testers call them equivalence classes. A shop that delivers free on orders of 5000 cents or more has two groups, and one **boundary**, the place where one group ends and the next begins:

```text
 order total (cents):   0 .................. 4999 | 5000 ..................
 delivery costs:                 499              |          0
                                                  |
 tests:                 0       2500         4999 | 5000       12000
                       edge    ordinary      edge | edge      ordinary
```

One ordinary value from each group checks the rule; the values on both sides of the boundary check that the line is in the right place. Mistakes such as `>` for `>=` live exactly there, because they move the line by one:

```rust
// delivery is free on orders of 5000 cents or more, and 499 cents below that
fn delivery(order_total: u32) -> u32 {
    if order_total > 5000 {
        0
    } else {
        499
    }
}

fn main() {
    println!("{}", delivery(2500));
}

#[test]
fn a_small_order_pays_for_delivery() {
    assert_eq!(delivery(2500), 499);
}

#[test]
fn a_big_order_travels_free() {
    assert_eq!(delivery(12000), 0);
}

#[test]
fn just_below_the_line_pays() {
    assert_eq!(delivery(4999), 499);
}

#[test]
fn exactly_on_the_line_travels_free() {
    assert_eq!(delivery(5000), 0);
}
```

```console
$ cargo test
   Compiling delivery v0.1.0 (/home/learner/lab/testing/delivery)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running unittests src/main.rs (target/debug/deps/delivery-96c754c045a99075)

running 4 tests
test a_big_order_travels_free ... ok
test a_small_order_pays_for_delivery ... ok
test just_below_the_line_pays ... ok
test exactly_on_the_line_travels_free ... FAILED

failures:

---- exactly_on_the_line_travels_free stdout ----

thread 'exactly_on_the_line_travels_free' (755083) panicked at src/main.rs:31:5:
assertion `left == right` failed
  left: 499
 right: 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    exactly_on_the_line_travels_free

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin delivery`
```

The two ordinary tests and the one just below the line pass; only the order of exactly 5000 cents catches the `>`. This is the off-by-one mistake from [[repetition]], in a condition instead of a loop.

## Where edges hide

Before you decide your tests are done, go down this list for every input your function takes:

| Kind of input | The edges to try |
| --- | --- |
| A whole number | 0; 1; a negative number, if the type allows one; each boundary and the value on each side of it; a very large value, which may overflow |
| A list | empty; one item; every item the same; the answer first; the answer last; the answer appearing twice |
| Text | the empty string `""`; one character; spaces at the start or end; capital letters; a letter such as `é` that takes more than one byte, from [[text]] |
| An `Option` or `Result` | the `None` or `Err` path as well as the `Some` or `Ok` one |
| A decimal | 0.0; a negative value; values that do not divide exactly |

Not every row applies to every function, and the spec decides what the right answer is. An empty list has no warmest reading, so `warmest` says `None`; an empty class might have an average of 0, or no average at all. When the spec does not say, that is a question to answer before you write the code, as [[problem-solving]] taught: decide, then write the test that records the decision.

## How many tests are enough

Each test should be able to catch a mistake that the others would miss. Ten tests of ordinary days catch no more than one does; the six above each probe a different way the loop could go wrong. A good set has one ordinary value per group, the values on both sides of every boundary, and the edges from the table that apply.

Even then, tests can only show that the cases you tried work. As the computer scientist Edsger Dijkstra wrote in 1970, "Program testing can be used to show the presence of bugs, but never to show their absence!" Choosing the cases well is how you make that gap small.

## Check yourself

```rust
// how many students passed; a pass is 50 or more
fn passes(scores: &[u32]) -> u32 {
    let mut count = 0;
    for score in scores {
        if *score > 50 {
            count += 1;
        }
    }
    count
}

fn main() {
    println!("{}", passes(&[30, 65, 80]));
}

#[test]
fn some_students_pass() {
    assert_eq!(passes(&[30, 65, 80]), 2);
}

#[test]
fn scores_around_the_pass_mark() {
    assert_eq!(passes(&[49, 50, 51]), 2);
}

#[test]
fn an_empty_class() {
    assert_eq!(passes(&[]), 0);
}
```

```quiz
id: predict-pass-mark
question: What does `cargo test` report for the program above?
options:
  - text: "`scores_around_the_pass_mark` fails with `left: 1` and `right: 2`; the other two pass"
    correct: true
  - text: "All three pass"
    why: "A score of exactly 50 is a pass by the rule, but `50 > 50` is false, so it is not counted."
  - text: "`an_empty_class` fails, because the list is empty"
    why: "The loop runs zero times on an empty list, and `count` stays 0, which is what the test expects."
explain: "Only 51 is counted in `[49, 50, 51]`. The boundary test caught the `>` that should be `>=`; the ordinary test did not."
```

```rust
fn average(scores: &[u32]) -> u32 {
    let mut total = 0;
    for score in scores {
        total += score;
    }
    total / scores.len() as u32
}

fn main() {
    println!("{}", average(&[70, 80, 90]));
}

#[test]
fn three_scores() {
    assert_eq!(average(&[70, 80, 90]), 80);
}

#[test]
fn no_scores_average_zero() {
    assert_eq!(average(&[]), 0);
}
```

```quiz
id: predict-empty-average
question: What does the failure report say for `no_scores_average_zero`?
options:
  - text: "It panicked at `src/main.rs:6:5` with `attempt to divide by zero`"
    correct: true
  - text: "`assertion `left == right` failed` with `left: 0` and `right: 0`"
    why: "The assertion never ran. `average` panicked first, dividing by a length of 0."
  - text: "Nothing; it passes, because the total of no scores is 0"
    why: "The total is 0, but it is divided by `scores.len()`, which is also 0."
explain: "An empty list makes the length 0, and dividing by zero panics. The spec says the answer is 0, so the function must check for an empty list before it divides."
```

```quiz
id: pick-the-boundaries
question: "A parking fee is free for up to 30 minutes and charged after that. Which minutes best test the boundary?"
options:
  - text: "30 and 31"
    correct: true
  - text: "15 and 120"
    why: "Those are ordinary values, one from each group. They check the rule, not where its line is."
  - text: "0 and 1000"
    why: "Both are edges worth a test, but neither is near the line between free and paid."
explain: "30 is the last free minute and 31 the first paid one; a `<` for `<=` moves the line and only those two catch it."
```

```quiz
id: text-edges
question: "`first_word(sentence)` gives the first word of a sentence. Which of these are edge cases worth a test? Pick every one that is."
options:
  - text: "`\"\"`, the empty string"
    correct: true
    why: "There is no word at all; the spec must say what the answer is."
  - text: "`\"hello\"`, one word and no spaces"
    correct: true
    why: "A loop that looks for the space after the first word may never find one."
  - text: "`\"  hello world\"`, spaces before the first word"
    correct: true
    why: "A function that stops at the first space would find an empty word."
  - text: "`\"the cat sat\"`"
    why: "This is the ordinary case: worth one test, but not an edge."
explain: "Empty input, the smallest input, and odd spacing are the edges for text. The ordinary sentence is the one test most people write first."
```

## Practice

**Prepare the sandbox for this task** makes `letter_grades` and `rain_streak` in `~/lab/testing`, if they are not there yet.

```task
id: grade-boundaries
title: Test every boundary
goal: |
  `~/lab/testing/letter_grades` has a function `letter` that turns a score from 0 to 100 into a letter: A for 90 to 100, B for 80 to 89, C for 70 to 79, D for 60 to 69 and F below 60. It is right. Write tests that would catch a mistake at any of its boundaries: for each line between two letters, test the lowest score of the higher letter and the score just below it. At least 4 tests, all passing. Do not change the function.

  The checks swap `letter` for versions with one mistake each and run your tests: they must fail on every one.
hints:
  - "There are four lines: between F and D, D and C, C and B, and B and A. 90 must be an A and 89 a B."
  - "A test may hold several assertions: `assert_eq!(letter(90), 'A');` and `assert_eq!(letter(89), 'B');` go well in a test named for the A boundary."
folder: /home/learner/lab/testing/letter_grades
setup: |
  @include shared/edges.sh
checks:
  - name: cargo test runs at least 4 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/letter_grades 4
    expect: ok
  - name: Your tests fail when 90 gets a B
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score > 90 { 'A' } else if score >= 80 { 'B' } else if score >= 70 { 'C' } else if score >= 60 { 'D' } else { 'F' }
      }
      RS
    expect: caught
  - name: Your tests fail when 89 gets an A
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score >= 89 { 'A' } else if score >= 80 { 'B' } else if score >= 70 { 'C' } else if score >= 60 { 'D' } else { 'F' }
      }
      RS
    expect: caught
  - name: Your tests fail when 80 gets a C
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score >= 90 { 'A' } else if score > 80 { 'B' } else if score >= 70 { 'C' } else if score >= 60 { 'D' } else { 'F' }
      }
      RS
    expect: caught
  - name: Your tests fail when 70 gets a D
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score >= 90 { 'A' } else if score >= 80 { 'B' } else if score > 70 { 'C' } else if score >= 60 { 'D' } else { 'F' }
      }
      RS
    expect: caught
  - name: Your tests fail when 60 gets an F
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score >= 90 { 'A' } else if score >= 80 { 'B' } else if score >= 70 { 'C' } else if score > 60 { 'D' } else { 'F' }
      }
      RS
    expect: caught
  - name: Your tests fail when 59 gets a D
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/letter_grades letter <<'RS'
      fn letter(score: u32) -> char {
          if score >= 90 { 'A' } else if score >= 80 { 'B' } else if score >= 70 { 'C' } else if score >= 59 { 'D' } else { 'F' }
      }
      RS
    expect: caught
solution: |
  cd /home/learner/lab/testing/letter_grades
  grep -q 'fn an_a_starts_at_90(' src/main.rs || cat >> src/main.rs <<'RS'

  #[test]
  fn an_a_starts_at_90() {
      assert_eq!(letter(90), 'A');
      assert_eq!(letter(89), 'B');
  }

  #[test]
  fn a_b_starts_at_80() {
      assert_eq!(letter(80), 'B');
      assert_eq!(letter(79), 'C');
  }

  #[test]
  fn a_c_starts_at_70() {
      assert_eq!(letter(70), 'C');
      assert_eq!(letter(69), 'D');
  }

  #[test]
  fn a_d_starts_at_60() {
      assert_eq!(letter(60), 'D');
      assert_eq!(letter(59), 'F');
  }

  #[test]
  fn the_ends_of_the_scale() {
      assert_eq!(letter(100), 'A');
      assert_eq!(letter(0), 'F');
  }
  RS
  cargo test
```

```task
id: rain-streak-edges
title: The streak at the end
goal: |
  `~/lab/testing/rain_streak` has a function `longest_streak` that finds the most days in a row that it rained, and two tests of ordinary months that pass. It still has a mistake. Add one test for each of these edges of a list, so that `cargo test` runs at least 7 tests:

  - no days at all, which is a streak of 0;
  - a single rainy day, which is a streak of 1;
  - a streak at the very start of the list;
  - a streak at the very end of the list;
  - every day rainy.

  Some of them fail. Then fix `longest_streak` so that every test passes, with no warnings.

  The checks also run your tests on two broken versions of the function, the one you were given and one that skips the first day, and your tests must fail on both.
hints:
  - "`assert_eq!(longest_streak(&[false, true, true]), 2);` is a streak at the end. Which of your tests fail, and what do they have in common?"
  - "The function only checks a streak when a dry day ends it. A streak that lasts to the last day is never checked. Checking `current` against `longest` each time it grows fixes that."
folder: /home/learner/lab/testing/rain_streak
setup: |
  @include shared/edges.sh
checks:
  - name: cargo test runs at least 7 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/rain_streak 7
    expect: ok
  - name: longest_streak is right at both ends and in the middle
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/rain_streak <<'RS'
      #[test]
      fn grade_edges() {
          assert_eq!(longest_streak(&[]), 0);
          assert_eq!(longest_streak(&[true]), 1);
          assert_eq!(longest_streak(&[false]), 0);
          assert_eq!(longest_streak(&[true, true, false, true]), 2);
          assert_eq!(longest_streak(&[true, false, true, true, true]), 3);
          assert_eq!(longest_streak(&[true, true, true, true]), 4);
          assert_eq!(longest_streak(&[false, true, false, true, true, false, true]), 2);
      }
      RS
    expect: ok
  - name: Your tests fail on the version you were given, which misses a streak at the end
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/rain_streak longest_streak <<'RS'
      fn longest_streak(rainy: &[bool]) -> u32 {
          let mut longest = 0;
          let mut current = 0;
          for day in rainy {
              if *day {
                  current += 1;
              } else {
                  if current > longest {
                      longest = current;
                  }
                  current = 0;
              }
          }
          longest
      }
      RS
    expect: caught
  - name: Your tests fail on a version that skips the first day
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/rain_streak longest_streak <<'RS'
      fn longest_streak(rainy: &[bool]) -> u32 {
          let mut longest = 0;
          let mut current = 0;
          for day in &rainy[1..] {
              if *day {
                  current += 1;
                  if current > longest {
                      longest = current;
                  }
              } else {
                  current = 0;
              }
          }
          longest
      }
      RS
    expect: caught
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/rain_streak
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/rain_streak
  cat > src/main.rs <<'RS'
  // the most days in a row that it rained; true means it rained that day
  fn longest_streak(rainy: &[bool]) -> u32 {
      let mut longest = 0;
      let mut current = 0;
      for day in rainy {
          if *day {
              current += 1;
              if current > longest {
                  longest = current;
              }
          } else {
              current = 0;
          }
      }
      longest
  }

  fn main() {
      let june = [false, true, true, false, true, false, false];
      println!("longest rainy streak in June: {} days", longest_streak(&june));
  }

  #[test]
  fn two_rainy_days_in_the_middle() {
      assert_eq!(longest_streak(&[false, true, true, false, true, false]), 2);
  }

  #[test]
  fn no_rain_means_no_streak() {
      assert_eq!(longest_streak(&[false, false, false]), 0);
  }

  #[test]
  fn no_days_mean_no_streak() {
      assert_eq!(longest_streak(&[]), 0);
  }

  #[test]
  fn one_rainy_day_is_a_streak_of_one() {
      assert_eq!(longest_streak(&[true]), 1);
  }

  #[test]
  fn a_streak_at_the_start() {
      assert_eq!(longest_streak(&[true, true, true, false, true]), 3);
  }

  #[test]
  fn a_streak_at_the_end() {
      assert_eq!(longest_streak(&[true, false, true, true]), 2);
  }

  #[test]
  fn every_day_rainy() {
      assert_eq!(longest_streak(&[true, true, true, true, true]), 5);
  }
  RS
  cargo test
```

```mistakes Common mistakes
- **Testing only ordinary values.** `warmest(&[12, 18, 15])` passed on a function that was wrong for every winter day. Go down the table of edges for each input.
- **Testing near a boundary but not on it.** Tests at 2500 and 12000 both passed with `> 5000`; only 5000 itself caught it. Test the value on each side of the line.
- **An empty list that panics.** `total / scores.len() as u32` on an empty list stops with `attempt to divide by zero`, and `&rainy[1..]` on one with `range start index 1 out of range for slice of length 0`. Decide what an empty input should give, and test it.
- **Starting a search from a made-up value.** `let mut best = 0;` is a reading nobody took, and below zero it wins. Start from the first real item, after checking there is one.
- **Writing the expected answer by running the code.** Copying what the function returns into the test makes the test agree with the bug. Work the answer out by hand, from the spec.
```

## Words from this lesson

- **edge case**: an input at the edge of what a function handles, or where its answer changes, such as an empty list or the exact pass mark.
- **group**: inputs a function treats the same way, so one test can stand for them all; testers call them equivalence classes.
- **boundary**: the place where one group of inputs ends and the next begins, such as between 4999 and 5000.
- **off by one**: a mistake that moves a boundary or a count by one, such as `>` written for `>=`.
