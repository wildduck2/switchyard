---
id: examples-first
title: Examples first
summary: "Before writing a function, work some examples by hand: an input, the output it should give, and how you got it. Ordinary examples show what the problem means; awkward ones, at the edges and limits, show where it is easy to get wrong. Then put them in the program, so that every run says which ones the code gets right."
minutes: 35
objectives:
  - Work examples of a problem by hand, writing down the working as well as the answer
  - Pick the awkward examples, at zero, at each edge and either side of it, and at the limit
  - Put examples in a program that prints ok or WRONG for each, and use what it prints to fix the code
  - Round a division up when a problem counts each part as a whole
sources:
  - title: How to Design Programs, Part I, How to Design Programs
    url: https://htdp.org/2026-5-28/Book/part_one.html
  - title: Off-by-one error (Wikipedia)
    url: https://en.wikipedia.org/wiki/Off-by-one_error
  - title: The standard library, u32::div_ceil
    url: https://doc.rust-lang.org/std/primitive.u32.html#method.div_ceil
resources:
  - title: Leap year (Wikipedia)
    url: https://en.wikipedia.org/wiki/Leap_year
    kind: article
    note: "Where the calendar's rule comes from, and why 1900 was not a leap year but 2000 was: the awkward examples of this lesson's first task."
  - title: Exercism, Leap in Rust
    url: https://exercism.org/tracks/rust/exercises/leap
    kind: lab
    note: The same problem as a practice exercise, with its own set of examples, once you have done the task here.
---

## The sign at the car park

A car park has a sign at the gate: "First 30 minutes free. Then £1.50 for each hour or part of an hour. No more than £12 a day." The owner wants a program that works out the charge from the minutes a car was parked.

You understand the problem: one input, the minutes, a `u32`; one output, the charge in pence, a `u32`. It is tempting to start typing. Before you do, work some **examples**: pick an input, work out by hand what the output should be, and write down how you got it. If you cannot work an example by hand, you are not ready to write the code, because the code is only a way to do the same working faster.

## A table of examples

Write the examples as a table with three columns: the input, the **working**, which is how you got the answer, and the **expected output**, the answer itself. Start with an ordinary example or two, to see what the rule means:

| Minutes | Working | Expected, in pence |
| --- | --- | --- |
| 90 | 30 free, then 60 minutes: exactly 1 hour, £1.50 | 150 |
| 200 | 30 free, then 170 minutes: 2 whole hours and part of a third, so 3 to pay for, £4.50 | 450 |

The working is the useful part. Writing "170 minutes is 2 hours and 50 minutes, so 3 started hours" is where you notice that the rule rounds up, which is easy to miss when you only read the sign.

## The awkward examples

Ordinary examples show what the problem means. **Awkward examples** show where it is easy to get wrong. They are the edge cases from [[lists]]: inputs at the edge of what the function accepts, where bugs hide. Look for them in the same places every time:

- **Nothing**: zero, the empty list, the empty text. A car that leaves at once was parked for 0 minutes.
- **The edges, and either side of each**: wherever the rule changes. The free time ends at 30, so try a time inside it, such as 20, then 30 and 31. An hour is 60 minutes, so try exactly 90, which is 30 and 1 hour, and 91.
- **The limit**: the **cap**, the most the charge can ever be, £12, and an input big enough to reach it.
- **The impossible**: an input the type should refuse. A `u32` cannot be negative, so there is no "-5 minutes" to worry about.

With those added, the table is:

| Minutes | Working | Expected, in pence |
| --- | --- | --- |
| 0 | inside the free 30 minutes | 0 |
| 20 | inside the free 30 minutes | 0 |
| 30 | "first 30 minutes free": the 30th minute is free too | 0 |
| 31 | 1 minute past the free time: part of an hour | 150 |
| 90 | 60 minutes past: exactly 1 hour | 150 |
| 91 | 61 minutes past: 1 hour and part of another | 300 |
| 200 | 170 minutes past: 2 hours and part of another | 450 |
| 600 | 570 minutes past: 9 hours and part of another, £15, but no more than £12 | 1200 |

Working the awkward ones answered two questions the sign leaves to a careful reader: minute 30 is still free, because the free time is the "first 30 minutes", and the cap is reached after 8 hours to pay for, so every longer stay costs the same £12.

## Examples in the program

Now put the table into the program, so that every run checks the code against it. The examples become an array of tuples, each an input and its expected output, and `main` runs the function on each one and says whether it agrees. The project for this lesson's programs is `~/lab/problem-solving/parking`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new parking && cd parking
```

Here is a first try at the function, written the way the sign reads, with the examples under it:

```rust
// The car park's sign: "First 30 minutes free. Then £1.50 for each hour or
// part of an hour. No more than £12 a day."
fn parking_charge(minutes: u32) -> u32 {
    (minutes - 30) / 60 * 150
}

fn main() {
    // (minutes parked, the charge in pence worked out by hand)
    let examples = [(0, 0), (20, 0), (30, 0), (31, 150), (90, 150), (91, 300), (200, 450), (600, 1200)];
    for (minutes, expected) in examples {
        let got = parking_charge(minutes);
        if got == expected {
            println!("ok     {minutes} minutes: {got}");
        } else {
            println!("WRONG  {minutes} minutes: got {got}, expected {expected}");
        }
    }
}
```

```console
$ cargo run
   Compiling parking v0.1.0 (/home/learner/lab/problem-solving/parking)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/parking`

thread 'main' (518428) panicked at src/main.rs:4:5:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The first example, 0 minutes, stopped the program at once: `0 - 30` is below what a `u32` can hold, the overflow from [[expressions-and-operators]]. Without that example, the first person to find this would be a driver at the gate.
- `for (minutes, expected) in examples` takes each tuple apart into its two numbers, and `got` is what the function says.
- Every line printed starts with `ok` or `WRONG`, so a wrong answer stands out, and says what it got and what it should have been.

Fix the free time first, the first thing the examples complained about. Replace the function with this one, and leave `main` as it is:

```rust
fn parking_charge(minutes: u32) -> u32 {
    if minutes <= 30 {
        return 0;
    }
    (minutes - 30) / 60 * 150
}
```

```console
$ cargo run
   Compiling parking v0.1.0 (/home/learner/lab/problem-solving/parking)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/parking`
ok     0 minutes: 0
ok     20 minutes: 0
ok     30 minutes: 0
WRONG  31 minutes: got 0, expected 150
ok     90 minutes: 150
WRONG  91 minutes: got 150, expected 300
WRONG  200 minutes: got 300, expected 450
WRONG  600 minutes: got 1350, expected 1200
```

The `WRONG` lines tell a story. 31, 91 and 200 minutes are each one hour short: integer division drops the part hour, and the sign charges for it. 90 is right only because 60 divides exactly. And 600 is over the cap. Two ordinary examples would not have shown either: 90 passes, and so does any exact number of hours.

## Rounding up

"Each hour or part of an hour" means rounding up, as the last lesson's table said: 61 minutes is 2 hours. Integer division rounds down, so divide, then add one hour when anything is left over. With `charged` as the minutes after the free 30:

```rust
let mut hours = charged / 60;
if charged % 60 > 0 {
    hours += 1;
}
```

`charged % 60` is the minutes past the last whole hour, and anything more than 0 is a part hour. The standard library has the same thing ready-made, **`div_ceil`**, "divide and round up", as in `charged.div_ceil(60)`, which you will see in other people's code. With the rounding and the cap, the function is:

```rust
// The car park's sign: "First 30 minutes free. Then £1.50 for each hour or
// part of an hour. No more than £12 a day."
fn parking_charge(minutes: u32) -> u32 {
    if minutes <= 30 {
        return 0;
    }
    let charged = minutes - 30;
    let mut hours = charged / 60;
    if charged % 60 > 0 {
        hours += 1;
    }
    let charge = hours * 150;
    if charge > 1200 { 1200 } else { charge }
}
```

```console
$ cargo run
   Compiling parking v0.1.0 (/home/learner/lab/problem-solving/parking)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/parking`
ok     0 minutes: 0
ok     20 minutes: 0
ok     30 minutes: 0
ok     31 minutes: 150
ok     90 minutes: 150
ok     91 minutes: 300
ok     200 minutes: 450
ok     600 minutes: 1200
```

Every example agrees. That does not prove the function is right for every number of minutes, but every edge you could think of has been tried, and each one found or ruled out a mistake. The last line, `if charge > 1200 { 1200 } else { charge }`, is an `if` used for its value, as in [[decisions]]: the smaller of the charge and the cap.

## Work them by hand, really

There is a tempting shortcut: write the function, run it, and copy what it prints into the expected column. Examples made that way check nothing. They say only that the program still does what it did, right or wrong. The 1350 for 600 minutes would have gone into the table and stayed there.

An example is worth having because you worked it out without the code. When the code and your working disagree, one of them is wrong, and you go and find out which. Sometimes it is your working; that is worth knowing too, because it means you misread the problem.

````quiz
id: predict-exact-hours
question: |
  With the second version of `parking_charge`, the one that handles the free time but does not round up, what does this print?

  ```rust
  fn main() {
      let examples = [(150, 300), (151, 450)];
      for (minutes, expected) in examples {
          let got = parking_charge(minutes);
          if got == expected {
              println!("ok     {minutes} minutes: {got}");
          } else {
              println!("WRONG  {minutes} minutes: got {got}, expected {expected}");
          }
      }
  }
  ```
shuffle: false
options:
  - text: "`ok     150 minutes: 300`, then `WRONG  151 minutes: got 300, expected 450`"
    correct: true
  - text: "`ok` for both"
    why: "151 minutes is 121 past the free time: 2 hours and 1 minute, so 3 started hours. Integer division gives 2."
  - text: "`WRONG` for both"
    why: "150 minutes is exactly 2 hours past the free time, and integer division is right when nothing is left over."
explain: "A version that rounds down is right on every exact hour and wrong one minute later. Examples either side of the edge catch it; examples on the hour do not."
````

````quiz
id: predict-round-up
question: |
  What does this print?

  ```rust
  fn main() {
      for charged in [59, 60, 61, 120] {
          let mut hours = charged / 60;
          if charged % 60 > 0 {
              hours += 1;
          }
          print!("{hours} ");
      }
      println!();
  }
  ```
shuffle: false
options:
  - text: "`1 1 2 2`"
    correct: true
  - text: "`0 1 1 2`"
    why: "That is plain integer division, which rounds down. The `if` adds an hour whenever something is left over."
  - text: "`1 2 2 3`"
    why: "60 % 60 is 0, so nothing is added for 60 or 120: they are exact hours."
explain: "59 is 0 with 59 left, so 1. 60 is exactly 1. 61 is 1 with 1 left, so 2. 120 is exactly 2."
````

````quiz
id: predict-cap
question: |
  With the finished `parking_charge`, what does this print?

  ```rust
  fn main() {
      println!("{} {} {}", parking_charge(450), parking_charge(510), parking_charge(511));
  }
  ```
shuffle: false
options:
  - text: "`1050 1200 1200`"
    correct: true
  - text: "`1050 1200 1350`"
    why: "511 minutes is 9 started hours, 1350 pence, and the last line caps it at 1200."
  - text: "`1200 1200 1200`"
    why: "450 minutes is 420 past the free time, exactly 7 hours: 1050 pence, under the cap."
explain: "420 minutes is 7 hours, 1050. 480 is 8 hours, exactly 1200. 481 is 9 started hours, 1350, capped at 1200."
````

```quiz
id: copied-examples
question: "You write a function, run it, and copy each output it prints into the examples' expected column. What do those examples check?"
options:
  - text: Only that the function still gives the answers it gave that day, right or wrong
    correct: true
  - text: That the function is right for those inputs
    why: "The answers came from the function itself. If it was wrong, the wrong answers are now in the table."
  - text: Nothing at all, and they stop the program building
    why: They build and run; they just cannot find a mistake that was there when you copied them.
explain: An example is only a check when its answer was worked out without the code being checked.
```

```quiz
id: pick-the-edges
question: "A shop's rule: \"10% off orders of £20 or more.\" Which three orders, in pence, are the best examples to find a mistake at the edge?"
options:
  - text: "1999, 2000 and 2001"
    correct: true
  - text: "500, 2500 and 10000"
    why: "All three are far from the edge, so a `>` written where `>=` was meant gives the same answers for them."
  - text: "2000, 4000 and 6000"
    why: "They are all at or above the edge. Nothing tries the order just under it."
explain: "The edge is £20, and the rule says \"or more\", so £20 itself gets the discount. Try it, and one either side."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/problem-solving`, if they are not there: the library `leap_years` and the program `parcel_post`.

```task
id: leap-years
title: Leap years, examples first
goal: |
  `~/lab/problem-solving/leap_years` has the calendar's rule in a comment. `is_leap_year` was written from its first few words, and `days_in_february` is not written yet. Before you change anything, work these years by hand, on paper, with the working: 2024, 2023, 1900, 2000, 2100 and 2400. Which of them does `year % 4 == 0` get wrong? Then fix `is_leap_year` so that it follows the whole rule, and write `days_in_february`, which gives 29 in a leap year and 28 otherwise.
hints:
  - "1900 divides by 4 and by 100 but not by 400, so it is not a leap year. 2000 divides by 400, so it is."
  - "Check the most special case first: a year that divides by 400 is a leap year. Then a year that divides by 100 is not. Then a year that divides by 4 is. Every other year is not."
  - "`days_in_february` can call `is_leap_year` and use an `if` for its value."
folder: /home/learner/lab/problem-solving/leap_years
setup: |
  @include shared/examples.sh
checks:
  - name: is_leap_year follows the rule for ordinary years and for centuries
    run: |
      sy-test /home/learner/lab/problem-solving/leap_years <<'RS'
      use leap_years::is_leap_year;
      #[test]
      fn leap() { for year in [4, 1996, 2000, 2020, 2024, 2400, 1600] { assert!(is_leap_year(year), "{year} is a leap year"); } }
      #[test]
      fn not_leap() { for year in [1, 1900, 2019, 2023, 2100, 2200, 2300, 1800] { assert!(!is_leap_year(year), "{year} is not a leap year"); } }
      RS
    expect: ok
  - name: February has 29 days in a leap year and 28 in other years
    run: |
      sy-test /home/learner/lab/problem-solving/leap_years <<'RS'
      use leap_years::days_in_february;
      #[test]
      fn february() { assert_eq!(days_in_february(2024), 29); assert_eq!(days_in_february(2000), 29); assert_eq!(days_in_february(2023), 28); assert_eq!(days_in_february(1900), 28); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/leap_years
  cat > src/lib.rs <<'RS'
  // The calendar's rule: a year is a leap year if it divides by 4, except a year
  // that divides by 100, which is not, unless it also divides by 400, which is.

  // Whether `year` is a leap year.
  pub fn is_leap_year(year: u32) -> bool {
      if year % 400 == 0 {
          true
      } else if year % 100 == 0 {
          false
      } else {
          year % 4 == 0
      }
  }

  // How many days February has in `year`: 29 in a leap year, 28 otherwise.
  pub fn days_in_february(year: u32) -> u32 {
      if is_leap_year(year) { 29 } else { 28 }
  }
  RS
  cargo build
```

````task
id: parcel-post
title: Work the postage by hand
goal: |
  `~/lab/problem-solving/parcel_post` has a price list in a comment, a `postage` function, and six examples whose expected prices are all 0 for now. First work each price by hand, in pence, and put your answer in place of its 0. Then run the program, read the `WRONG` lines, and fix `postage` until every example says `ok`. When you are done, it prints, with no warnings:

  ```text
  ok     1500 g: 450
  ok     2000 g: 450
  ok     2001 g: 570
  ok     3000 g: 570
  ok     3001 g: 690
  ok     10000 g: 1410
  ```

  Those are the answers, so check your working against them, not the other way round.
hints:
  - "Up to 2000 g is the base price. Above it, the extra grams are `grams - 2000`, and each 1000 of them, or part of 1000, adds 120."
  - "The program panics on its first example: `1500 - 2000` does not fit in a `u32`. Handle up to 2000 g first, with an early `return`."
  - "Round the extra kilograms up: divide by 1000, and add one when `extra % 1000 > 0`."
folder: /home/learner/lab/problem-solving/parcel_post
setup: |
  @include shared/examples.sh
checks:
  - name: Every example prints ok, with the right price
    run: sy-run /home/learner/lab/problem-solving/parcel_post
    expect: |-
      ok     1500 g: 450
      ok     2000 g: 450
      ok     2001 g: 570
      ok     3000 g: 570
      ok     3001 g: 690
      ok     10000 g: 1410
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/problem-solving/parcel_post
    expect: no warnings
solution: |
  cd /home/learner/lab/problem-solving/parcel_post
  cat > src/main.rs <<'RS'
  // The price list: "Parcels up to 2 kg cost £4.50. Each extra kilogram, or part
  // of one, costs £1.20 more."
  fn postage(grams: u32) -> u32 {
      if grams <= 2000 {
          return 450;
      }
      let extra = grams - 2000;
      let mut kilograms = extra / 1000;
      if extra % 1000 > 0 {
          kilograms += 1;
      }
      450 + kilograms * 120
  }

  fn main() {
      // (weight in grams, the price in pence you worked out by hand)
      let examples = [(1500, 450), (2000, 450), (2001, 570), (3000, 570), (3001, 690), (10000, 1410)];
      for (grams, expected) in examples {
          let got = postage(grams);
          if got == expected {
              println!("ok     {grams} g: {got}");
          } else {
              println!("WRONG  {grams} g: got {got}, expected {expected}");
          }
      }
  }
  RS
  cargo run
````

````mistakes
- **Only ordinary examples.** 90 minutes passed with the version that rounded down; 91 did not. Put an example on each edge and one either side of it.
- **Copying the expected answers from the program.** They then check nothing. Work them out by hand, before or without running the code.
- **Writing an expected answer in other units.** The charge is in pence, and an example written as £1.50 does not build, because the other answers are whole numbers:

  ```console
  $ cargo run
     Compiling parking v0.1.0 (/home/learner/lab/problem-solving/parking)
  error[E0308]: mismatched types
    --> src/main.rs:18:52
     |
  18 |     let examples = [(0, 0), (20, 0), (30, 0), (31, 1.50), (90, 150), (91, 300), (200, 450), (600, 1200)];
     |                                                    ^^^^ expected integer, found floating-point number

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `parking` (bin "parking") due to 1 previous error
  ```

- **A missing comma between two examples.** Two tuples side by side look to Rust like a call, the first one "called" with the second as its argument:

  ```console
  $ cargo run
     Compiling parking v0.1.0 (/home/learner/lab/problem-solving/parking)
  error[E0618]: expected function, found `({integer}, {integer})`
    --> src/main.rs:18:21
     |
  18 |     let examples = [(0, 0) (20, 0), (30, 0), (31, 150), (90, 150), (91, 300), (200, 450), (600, 1200)];
     |                     ^^^^^^- help: consider separating array elements with a comma: `,`

  For more information about this error, try `rustc --explain E0618`.
  error: could not compile `parking` (bin "parking") due to 1 previous error
  ```

- **Subtracting before checking.** `minutes - 30` on a `u32` panics for anything under 30. Handle the small inputs first, with an early `return`, so the subtraction only runs when it fits.
- **Rounding down where the problem says "or part of".** Integer division drops the remainder. Add one when the remainder, `%`, is more than 0, or use `div_ceil`.
````

## Words from this lesson

- **example**: an input and the output it should give, worked out by hand.
- **working**: how you got an example's answer, written down next to it.
- **expected output**: the answer an example says the code should give.
- **awkward example**: an example at an edge, a limit or zero, where code is most likely to be wrong; an edge case.
- **edge**: a value where a rule changes, such as the 30th minute of free parking.
- **cap**: the most a value is allowed to be, such as £12 a day.
- **`div_ceil`**: the standard library's division that rounds up, as in `charged.div_ceil(60)`.
