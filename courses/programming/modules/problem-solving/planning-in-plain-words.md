---
id: planning-in-plain-words
title: Planning in plain words
summary: "Between the examples and the code comes a plan: the steps in plain words, in order, exact enough to follow with a pencil. Check the plan by hand on the examples, where a wrong step costs nothing to fix, then turn each step into a line or two of Rust and keep the plan as comments."
minutes: 35
objectives:
  - Write a plan as numbered steps in plain words, exact enough for someone else to follow by hand
  - Check a plan by tracing it on an example in a state table before writing code
  - Turn each step of a plan into code, using the plan words that match let, if, for and return
  - Keep the plan in the code as comments, so that each part of the code says which step it is
sources:
  - title: CS50x 2026, Lecture 0 notes, Pseudocode
    url: https://cs50.harvard.edu/x/notes/0/
  - title: Pseudocode (Wikipedia)
    url: https://en.wikipedia.org/wiki/Pseudocode
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
resources:
  - title: Rust by Example, Flow of Control
    url: https://doc.rust-lang.org/rust-by-example/flow_control.html
    kind: guide
    note: "Every Rust form a plan step turns into, `if`, `loop`, `while` and `for`, each with a short runnable example."
  - title: Exercism, Raindrops in Rust
    url: https://exercism.org/tracks/rust/exercises/raindrops
    kind: lab
    note: A small problem to plan in plain words before coding, with tests that check your answer.
---

## Between the examples and the code

A weather station writes down the rain each day, in millimetres. A gardener wants to know the longest spell of dry days in a row last month, to decide whether the garden needs a water butt. You understand the problem: a list of `u32` readings goes in, a count of days comes out, and an empty list gives 0. You have worked examples: `[0, 0, 3, 0, 0, 0, 1]` has a **run** of 2 dry days, which means 2 in a row with no wet day between them, then a run of 3, so the answer is 3.

And still the function body is empty, and it is not obvious what the first line should be. The step that fills the gap is a **plan**: the steps of the solution in plain words, in order. People who program for a living do this all the time, on paper, on a whiteboard or in comments, because it is much easier to think about the steps without also thinking about semicolons and types.

## How would you do it by hand?

The best plans come from asking how you would solve one example yourself, with a pencil, and then writing down what you did. With your finger on `[0, 0, 3, 0, 0, 0, 1]`, you would count the dry days as you go, start counting again from 0 at each wet day, and keep in mind the longest count you have seen. Written down, that is the plan:

```text
1. Start with the current run and the longest run both at 0.
2. For each day's rainfall, in order:
   a. If it was dry, add one to the current run.
      Otherwise the run is broken: set the current run back to 0.
   b. If the current run is longer than the longest run,
      the longest run becomes the current run.
3. The answer is the longest run.
```

A plan written in steps like this, between plain words and code, is often called **pseudocode**: "human-readable instructions that often describe the steps of an algorithm", as Harvard's CS50 course puts it. An algorithm, as in [[what-programming-is]], is a set of exact steps that solves a problem. Pseudocode has no rules; it only has to be exact enough that someone else could follow it with a pencil and get the right answer, without guessing.

## Exact enough to follow

Here is a plan that is not exact enough:

```text
1. Find the longest run of dry days.
```

It is the problem again, in other words. A plan step must say what to do, not what to achieve. Signs that a step is too vague:

- It says "find", "work out" or "handle" without saying how.
- Two people following it could do different things.
- You cannot follow it by hand on an example without inventing steps of your own.

Every step of a good plan is one of three shapes, the same three every program is made of:

- **Do this, then that**: steps in order, a **sequence**. "Start with both at 0."
- **If this, do that, otherwise that**: a **choice**. "If it was dry, add one; otherwise set it back to 0."
- **For each, or until**: a **repetition**. "For each day's rainfall, in order."

## Check the plan before the code

A plan can be wrong, and a wrong plan is cheapest to fix before it is code. Trace it by hand on an example, with a state table as in [[variables-and-state]]: one row each time round the loop, and one column for each thing the plan remembers. On `[0, 0, 3, 0, 0, 0, 1]`:

| Day | Rain | After step a: current | After step b: longest |
| --- | --- | --- | --- |
| start | | 0 | 0 |
| 1 | 0 | 1 | 1 |
| 2 | 0 | 2 | 2 |
| 3 | 3 | 0 | 2 |
| 4 | 0 | 1 | 2 |
| 5 | 0 | 2 | 2 |
| 6 | 0 | 3 | 3 |
| 7 | 1 | 0 | 3 |

The longest run at the end is 3, the answer the example expects. Trace the awkward examples too: with `[]`, step 2 never runs, and the answer is the 0 from step 1, which is right.

## From plan words to Rust

Each kind of plan step has a Rust form you already know:

| The plan says | In Rust |
| --- | --- |
| start with x at 0 | `let mut x = 0;` |
| for each item in the list, in order | `for item in list { ... }` |
| if ..., otherwise ... | `if ... { ... } else { ... }` |
| add one to x | `x += 1;` |
| x becomes y | `x = y;` |
| repeat until ... | `while !... { ... }`, or `loop` with `break` |
| the first one that ..., stop looking | `return` inside the loop |
| the answer is x | `x` as the last line, or `return x;` |

Now turn the plan into code, one step at a time, and keep each step as a comment above its code. The project for this lesson's programs is `~/lab/problem-solving/rainfall`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new rainfall && cd rainfall
```

```rust
// The longest run of dry days in a row: days with 0 mm of rain.
fn longest_dry_run(rainfall: &[u32]) -> u32 {
    // 1. Start with the current run and the longest run at 0.
    let mut current = 0;
    let mut longest = 0;
    // 2. For each day's rainfall, in order:
    for mm in rainfall {
        // a. If it was dry, add one to the current run.
        //    Otherwise the run is broken: set it back to 0.
        if *mm == 0 {
            current += 1;
        } else {
            current = 0;
        }
        // b. If the current run is longer than the longest, it is the new longest.
        if current > longest {
            longest = current;
        }
    }
    // 3. The answer is the longest run.
    longest
}

fn check(rainfall: &[u32], expected: u32) {
    let got = longest_dry_run(rainfall);
    if got == expected {
        println!("ok     {rainfall:?}: {got}");
    } else {
        println!("WRONG  {rainfall:?}: got {got}, expected {expected}");
    }
}

fn main() {
    check(&[0, 0, 3, 0, 0, 0, 1], 3);
    check(&[], 0);
    check(&[5, 2], 0);
    check(&[4, 0, 0, 0], 3);
}
```

```console
$ cargo run
   Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/rainfall`
ok     [0, 0, 3, 0, 0, 0, 1]: 3
ok     []: 0
ok     [5, 2]: 0
ok     [4, 0, 0, 0]: 3
```

- Step 1 is two `let mut` lines: both numbers change later, so both need `mut`.
- Step 2 is the `for` loop. `rainfall` is a slice, as in [[lists]], so each `mm` is a reference to a reading, and `*mm` is the reading itself.
- Step a is the `if` and `else`, step b the second `if`, and step 3 is `longest` on the last line, the value the function gives back.
- `check` is the examples table from the last lesson as a function: it runs `longest_dry_run` on one example and prints `ok` or `WRONG`. `&[]` is an empty slice, the "nothing" example.

The comments are the plan. Someone reading the code later sees what each part is for, and when the code and a comment disagree, one of them has a bug.

## A plan that looked right

Here is a plan that many people write first. It says: when a wet day ends a run, check whether that run was the longest:

```text
2. For each day's rainfall, in order:
   a. If it was dry, add one to the current run.
   b. Otherwise a run has ended: if it was longer than the longest,
      it is the new longest. Then set the current run back to 0.
```

In code, with the same `check` and `main`:

```rust
// The longest run of dry days in a row: days with 0 mm of rain.
fn longest_dry_run(rainfall: &[u32]) -> u32 {
    let mut current = 0;
    let mut longest = 0;
    for mm in rainfall {
        if *mm == 0 {
            current += 1;
        } else {
            // a wet day ends the run: is it the longest so far?
            if current > longest {
                longest = current;
            }
            current = 0;
        }
    }
    longest
}
```

```console
$ cargo run
   Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/rainfall`
ok     [0, 0, 3, 0, 0, 0, 1]: 3
ok     []: 0
ok     [5, 2]: 0
WRONG  [4, 0, 0, 0]: got 0, expected 3
```

A run that lasts to the end of the month is never ended by a wet day, so it is never counted. The first example passed only because it happens to end with a wet day. Tracing the plan on `[4, 0, 0, 0]` with a pencil would have shown the same thing in a minute: the longest column never changes from 0. That is why the last lesson's awkward examples matter here too: a run at the very end is an edge.

```figure problem-solving-dry-run-two-plans
Both plans count the same current run, but the second only compares it with the longest on a wet day, and none comes after the run of 3.
```

## The first one that

Some plans stop early. A station's timetable lists the day's departures in time order, in minutes after midnight, and a passenger wants the next train from now. The plan: look at each departure in order, and the first that leaves at or after now is the answer. If none does, the last train has gone:

```rust
// The first train leaving at or after `now`, both in minutes after midnight.
// `departures` is in time order. None when the last train has gone.
fn next_train(departures: &[u32], now: u32) -> Option<u32> {
    // 1. For each departure, in order:
    for time in departures {
        //    a. if it leaves at or after now, it is the answer: stop looking.
        if *time >= now {
            return Some(*time);
        }
    }
    // 2. If none did, the last train has gone.
    None
}

fn main() {
    // 06:10, 07:10, 08:10, 16:55 and 23:15
    let timetable = [370, 430, 490, 1015, 1395];
    for now in [0, 430, 431, 1400] {
        println!("{now}: {:?}", next_train(&timetable, now));
    }
}
```

```console
$ cargo run
   Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/rainfall`
0: Some(370)
430: Some(430)
431: Some(490)
1400: None
```

"The first one that ..., stop looking" became a `return` inside the loop, as in the searches of [[enums-and-options]]: the function ends the moment it finds the answer. Step 2 runs only when the loop finished without returning, so `None` is right there. The examples include the edge: at 430, the 07:10 train is leaving now, and "at or after" says it counts.

````quiz
id: predict-dry-run
question: |
  With the first `longest_dry_run`, the one that passed every example, what does this print?

  ```rust
  fn main() {
      println!("{}", longest_dry_run(&[0, 2, 0, 0, 4, 0]));
  }
  ```
options:
  - text: "`2`"
    correct: true
  - text: "`4`"
    why: "There are four dry days, but not in a row: the 2 mm and 4 mm days break them into runs of 1, 2 and 1."
  - text: "`1`"
    why: "The run of days 3 and 4 is 2 long, and step b keeps the longest."
explain: "Trace it: current goes 1, 0, 1, 2, 0, 1, and longest goes 1, 1, 1, 2, 2, 2."
````

````quiz
id: predict-wrong-plan
question: |
  With the second `longest_dry_run`, the one that only checks the longest when a wet day ends a run, what does this print?

  ```rust
  fn main() {
      println!("{} {}", longest_dry_run(&[1, 0, 0]), longest_dry_run(&[0, 0, 1]));
  }
  ```
options:
  - text: "`0 2`"
    correct: true
  - text: "`2 2`"
    why: "In `[1, 0, 0]` the run of 2 is at the end, and no wet day comes after it to check it."
  - text: "`0 0`"
    why: "In `[0, 0, 1]` the wet day on day 3 ends the run of 2, so that one is counted."
  - text: "`2 0`"
    why: "It is the other way round: only a run followed by a wet day is ever checked."
explain: "The same two days of dry weather give different answers depending on whether rain follows them: the sign of a step in the wrong place."
````

````quiz
id: predict-after-not-at
question: |
  Someone changes `>=` to `>` in `next_train`, so that step a reads `if *time > now`. With the same timetable, what does this print?

  ```rust
  fn main() {
      // 06:10, 07:10, 08:10, 16:55 and 23:15
      let timetable = [370, 430, 490, 1015, 1395];
      for now in [430, 1395] {
          println!("{now}: {:?}", next_train(&timetable, now));
      }
  }
  ```
options:
  - text: "`430: Some(490)`, then `1395: None`"
    correct: true
  - text: "`430: Some(430)`, then `1395: Some(1395)`"
    why: "That is what `>=` gives. With `>`, a train leaving at exactly `now` does not count."
  - text: "`430: Some(490)`, then `1395: Some(1395)`"
    why: "1395 is not greater than 1395, and no train comes after it, so the loop ends and step 2 gives `None`."
explain: "With `>`, the passenger standing on the platform at 23:15 is told the last train has gone while it is still there. The edge is where `>` and `>=` differ."
````

```quiz
id: vague-step
question: "Which of these plan steps is too vague to follow by hand?"
options:
  - text: "Sort out the readings that are wrong."
    correct: true
  - text: "For each reading, in order, if it is below -50, leave it out."
    why: "Two people following this would do the same thing: it says which readings and what to do with them."
  - text: "Start with the total at 0."
    why: "This is exact: one value, one starting number."
explain: "\"Sort out\" and \"wrong\" do not say what to do or which readings. A step should say how, not only what to achieve."
```

```quiz
id: trace-a-plan
question: "Plan: \"1. Start with the total at 0 and the count at 0. 2. For each mark: if it is 50 or more, add it to the total and add one to the count. 3. The answer is the total divided by the count.\" Traced on the marks 40, 60 and 80, what is the answer?"
options:
  - text: "70"
    correct: true
  - text: "60"
    why: "That is the average of all three. The plan only adds marks of 50 or more, so 40 is left out."
  - text: "140"
    why: "That is the total. Step 3 divides it by the count, which is 2."
explain: "The total goes 0, 60, 140 and the count 0, 1, 2, so 140 / 2 is 70. And the trace shows a gap: with no marks of 50 or more, step 3 divides by 0."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their library packages in `~/lab/problem-solving`, if they are not there: `bank_balance` and `temperature_rise`.

```task
id: lowest-balance
title: Code from a plan
goal: |
  `~/lab/problem-solving/bank_balance` has a function, `lowest_balance`, whose plan is already written as comments inside it, followed by a `todo!`. Trace the plan by hand on one example first: opening at 100 pence, then the changes -30, +50, -200 and +10. Which balance is the lowest? Then turn each step into code under its comment, and replace the `todo!`.
hints:
  - "Step 1 is two `let mut` lines: the balance and the lowest so far, both starting at `opening`."
  - "Step 2 is a `for change in changes` loop, and each `change` is a reference: `*change` is the number."
  - "The trace goes 100, 70, 120, -80, -70, so the lowest is -80."
folder: /home/learner/lab/problem-solving/bank_balance
setup: |
  @include shared/planning.sh
checks:
  - name: The lowest balance over a month of payments in and out
    run: |
      sy-test /home/learner/lab/problem-solving/bank_balance <<'RS'
      use bank_balance::lowest_balance;
      #[test]
      fn month() { assert_eq!(lowest_balance(100, &[-30, 50, -200, 10]), -80); assert_eq!(lowest_balance(500, &[-100, -100, 300, -600]), 0); }
      RS
    expect: ok
  - name: The opening balance counts, with no changes or only money in
    run: |
      sy-test /home/learner/lab/problem-solving/bank_balance <<'RS'
      use bank_balance::lowest_balance;
      #[test]
      fn opening() { assert_eq!(lowest_balance(50, &[]), 50); assert_eq!(lowest_balance(0, &[10, 20]), 0); assert_eq!(lowest_balance(10, &[-10]), 0); assert_eq!(lowest_balance(-5, &[-1, -1]), -7); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/bank_balance
  cat > src/lib.rs <<'RS'
  // The lowest a bank account's balance goes during a month. The month starts at
  // `opening` pence, and `changes` are the payments in (positive) and out
  // (negative), in the order they happened. The opening balance counts too.
  pub fn lowest_balance(opening: i32, changes: &[i32]) -> i32 {
      // 1. Start with the balance at the opening balance, and the lowest so far
      //    at the opening balance too.
      let mut balance = opening;
      let mut lowest = opening;
      // 2. For each change, in order:
      for change in changes {
          //    a. add the change to the balance;
          balance += *change;
          //    b. if the balance is now lower than the lowest so far, it is the new
          //       lowest so far.
          if balance < lowest {
              lowest = balance;
          }
      }
      // 3. The answer is the lowest so far.
      lowest
  }
  RS
  cargo build
```

```task
id: biggest-rise
title: Plan it, then code it
goal: |
  `~/lab/problem-solving/temperature_rise` has a spec in a comment and an empty `biggest_rise`. This time the plan is yours. Inside the function, write the plan first as numbered comments, one step to a line, `// 1. ...`, `// 2. ...`, at least three of them. Trace it by hand on `[3, 5, 4, 10]`, whose biggest rise is 6, and on `[10, 8, 7]`, whose biggest rise is -1. Then write the code under each step and remove the `todo!`.
hints:
  - "Deal with the gap first: fewer than two readings means `return None;`."
  - "Start the best rise at the first change, `readings[1] - readings[0]`, not at 0: with readings that only fall, 0 would be a rise that never happened."
  - "Then for each `i` in `1..readings.len() - 1`, the change is `readings[i + 1] - readings[i]`; keep it when it is bigger than the best. The answer is `Some(best)`."
folder: /home/learner/lab/problem-solving/temperature_rise
setup: |
  @include shared/planning.sh
checks:
  - name: The biggest rise from one day to the next
    run: |
      sy-test /home/learner/lab/problem-solving/temperature_rise <<'RS'
      use temperature_rise::biggest_rise;
      #[test]
      fn rises() { assert_eq!(biggest_rise(&[3, 5, 4, 10]), Some(6)); assert_eq!(biggest_rise(&[-5, -1, -8, 0]), Some(8)); assert_eq!(biggest_rise(&[2, 2]), Some(0)); }
      RS
    expect: ok
  - name: Readings that only fall give a negative rise, and fewer than two give None
    run: |
      sy-test /home/learner/lab/problem-solving/temperature_rise <<'RS'
      use temperature_rise::biggest_rise;
      #[test]
      fn falling() { assert_eq!(biggest_rise(&[10, 8, 7]), Some(-1)); assert_eq!(biggest_rise(&[0, -3]), Some(-3)); }
      #[test]
      fn too_few() { assert_eq!(biggest_rise(&[5]), None); assert_eq!(biggest_rise(&[]), None); }
      RS
    expect: ok
  - name: The plan is in src/lib.rs as at least three numbered comments
    run: grep -c -E '^[[:space:]]*// *[0-9]+\.' /home/learner/lab/problem-solving/temperature_rise/src/lib.rs
    match: '[3-9]|[1-9][0-9]+'
solution: |
  cd /home/learner/lab/problem-solving/temperature_rise
  cat > src/lib.rs <<'RS'
  // A weather station's readings, one a day, in whole degrees. The biggest rise
  // from one day to the next is the largest `readings[i + 1] - readings[i]`. When
  // every day was colder than the one before, it is a negative number. Fewer than
  // two readings have no day-to-day change at all: None.
  pub fn biggest_rise(readings: &[i32]) -> Option<i32> {
      // 1. With fewer than two readings there is no change: the answer is None.
      if readings.len() < 2 {
          return None;
      }
      // 2. Start with the best rise at the first change, from day 1 to day 2.
      let mut best = readings[1] - readings[0];
      // 3. For each later day, work out its change from the day before, and keep
      //    it as the best when it is bigger.
      for i in 1..readings.len() - 1 {
          let change = readings[i + 1] - readings[i];
          if change > best {
              best = change;
          }
      }
      // 4. The answer is the best rise.
      Some(best)
  }
  RS
  cargo build
```

````mistakes
- **A plan that restates the problem.** "Find the longest run" is not a step. Each step says what to do: start with, for each, if, add, the answer is.
- **Skipping the trace.** The plan that only counted runs ended by rain looked right and passed the first example. A minute with a pencil on `[4, 0, 0, 0]` finds it.
- **Starting a "best so far" at 0.** For readings that can be negative, 0 may be better than every real value, and the answer comes out as a value that never happened. Start it at the first real value.
- **A step that changes a value, from a `let` without `mut`.** "Set the current run back to 0" changes `current`, so it needs `mut`:

  ```console
  $ cargo run
     Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
  error[E0384]: cannot assign twice to immutable variable `current`
    --> src/main.rs:11:13
     |
   4 |     let current = 0;
     |         ------- first assignment to `current`
  ...
  11 |             current += 1;
     |             ^^^^^^^^^^^^ cannot assign twice to immutable variable
     |
  help: consider making this binding mutable
     |
   4 |     let mut current = 0;
     |         +++

  error[E0384]: cannot assign twice to immutable variable `current`
    --> src/main.rs:13:13
     |
   4 |     let current = 0;
     |         ------- first assignment to `current`
  ...
  13 |             current = 0;
     |             ^^^^^^^^^^^ cannot assign twice to immutable variable
     |
  help: consider making this binding mutable
     |
   4 |     let mut current = 0;
     |         +++

  For more information about this error, try `rustc --explain E0384`.
  error: could not compile `rainfall` (bin "rainfall") due to 2 previous errors
  ```

- **Leaving a step out.** With step b's comment kept and its code forgotten, the program builds, but the warnings say a value is never used, which is the compiler noticing the missing step:

  ```console
  $ cargo run
     Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
  warning: variable does not need to be mutable
   --> src/main.rs:5:9
    |
  5 |     let mut longest = 0;
    |         ----^^^^^^^
    |         |
    |         help: remove this `mut`
    |
    = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

  warning: variable `current` is assigned to, but never used
   --> src/main.rs:4:9
    |
  4 |     let mut current = 0;
    |         ^^^^^^^^^^^
    |
    = note: consider using `_current` instead
    = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

  warning: value assigned to `current` is never read
    --> src/main.rs:13:13
     |
  11 |             current += 1;
     |             ------------ `current` is overwritten here before the previous value is read
  12 |         } else {
  13 |             current = 0;
     |             ^^^^^^^^^^^ this value is reassigned later and never used
     |
     = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

  warning: value assigned to `current` is never read
    --> src/main.rs:11:13
     |
  11 |             current += 1;
     |             ^^^^^^^^^^^^
     |
     = help: maybe it is overwritten before being read?

  warning: `rainfall` (bin "rainfall") generated 4 warnings (run `cargo fix --bin "rainfall" -p rainfall` to apply 1 suggestion)
      Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
       Running `target/debug/rainfall`
  WRONG  [0, 0, 3, 0, 0, 0, 1]: got 0, expected 3
  ok     []: 0
  ok     [5, 2]: 0
  WRONG  [4, 0, 0, 0]: got 0, expected 3
  ```

  Do not take the first help, "remove this `mut`": `longest` should change, and the step that changes it is missing.
- **Writing "the answer is" without the type around it.** When the function returns an `Option`, the answer is `Some(...)`, and the item from the loop is a reference that needs a `*`:

  ```console
  $ cargo run
     Compiling rainfall v0.1.0 (/home/learner/lab/problem-solving/rainfall)
  error[E0308]: mismatched types
   --> src/main.rs:8:20
    |
  3 | fn next_train(departures: &[u32], now: u32) -> Option<u32> {
    |                                                ----------- expected `Option<u32>` because of return type
  ...
  8 |             return time;
    |                    ^^^^ expected `Option<u32>`, found `&u32`
    |
    = note:   expected enum `Option<u32>`
            found reference `&u32`

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `rainfall` (bin "rainfall") due to 1 previous error
  ```

  `return Some(*time);` is the step as the signature wants it.
````

## Words from this lesson

- **plan**: the steps of a solution in plain words, in order, written before the code.
- **run**: values in a row with nothing different between them, such as dry days one after another.
- **pseudocode**: a plan written in steps between plain words and code, with no fixed rules.
- **sequence**: steps done one after another, in order.
- **choice**: a step that does one thing or another depending on a condition; in Rust, `if` or `match`.
- **repetition**: a step done for each item, or until something happens; in Rust, `for`, `while` or `loop`.
