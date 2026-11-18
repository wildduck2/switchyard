---
id: counting-and-adding-up
title: Counting and adding up
summary: "Keep a counter and a running total across the turns of a loop: start them before the loop, change them inside it, and use them after it. Count only what matches a condition, multiply instead of add, and work out an average."
minutes: 30
objectives:
  - Keep a counter that goes up by one each time something happens in a loop
  - Keep a running total, and a running product, across a loop's turns
  - Say why the variable has to be made before the loop, and what goes wrong when it is made inside
  - Combine a count and a total into an average
sources:
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
  - title: Rust by Example, for and range
    url: https://doc.rust-lang.org/rust-by-example/flow_control/for.html
  - title: The Rust Programming Language, Integer Overflow
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#integer-overflow
resources:
  - title: Error code E0381
    url: https://doc.rust-lang.org/error_codes/E0381.html
    kind: reference
    note: Why Rust refuses to read a variable that may not have a value yet.
  - title: CS50x, Week 1 notes
    url: https://cs50.harvard.edu/x/notes/1/
    kind: guide
    note: Harvard's first programming week, with loops that count and add up in C, the same ideas in another language.
---

## The questions a loop can answer

At the end of a day a shop owner wants two numbers: how many customers came in, and how much they paid in all. Nobody can answer either by looking at one sale. You have to go through all of them and keep track as you go: one more customer, a little more money.

That is what most loops in real programs are for. They go through a lot of things and boil them down to one answer: a **count** (how many) or a **total** (how much).

## The idea: a variable that remembers between turns

A loop's turns do not remember anything by themselves. To carry an answer from one turn to the next, you keep it in a variable made **before** the loop. It has three parts, and every counting or adding loop has all three:

```text
  1. before the loop    let mut total = 0;        start from nothing
  2. inside the loop    total += this turn's value    add a little on each turn
  3. after the loop     println!(... total)        use the answer
```

A variable used like this is called an **accumulator**, from "accumulate", to pile up. A **counter** is an accumulator that goes up by one each time: `count += 1`. A **running total** adds each turn's value: `total += value`.

## Adding up with a `for` loop

The most famous total in programming: add up all the numbers from 1 to 100. In a project `hundred` in `~/lab/repetition`:

```rust
fn main() {
    let mut total = 0;

    for n in 1..=100 {
        total += n;
    }

    println!("1 + 2 + ... + 100 = {}", total);
}
```

```console runnable
$ cd ~/lab/repetition/hundred
$ cargo run
   Compiling hundred v0.1.0 (/home/learner/lab/repetition/hundred)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/hundred`
1 + 2 + ... + 100 = 5050
```

- **Before:** `let mut total = 0;` starts at 0, because adding nothing up gives 0. It needs `mut`, since the loop changes it.
- **Inside:** `total += n;` adds this turn's number. On turn 1 `total` becomes 1, on turn 2 it becomes 3, on turn 3 it becomes 6.
- **After:** `println!` uses the finished total, once, when the loop is done.

The first few turns as a state table:

| turn | `n` | `total` after the turn |
| --- | --- | --- |
| before | | 0 |
| 1 | 1 | 1 |
| 2 | 2 | 3 |
| 3 | 3 | 6 |
| 4 | 4 | 10 |
| ... | ... | ... |
| 100 | 100 | 5050 |

## A running total you can watch

When you print the total **inside** the loop, you see it grow turn by turn. Someone saves 5 in a jar in week 1, 10 in week 2, and 5 more each week after that. In a project `jar`:

```rust
fn main() {
    // put 5 in a jar in week 1, 10 in week 2, and 5 more each week after that
    let mut saved = 0;

    for week in 1..=10 {
        let put_in = week * 5;
        saved += put_in;
        println!("week {:>2}: put in {:>2}, saved {:>3}", week, put_in, saved);
    }
}
```

```console runnable
$ cd ~/lab/repetition/jar
$ cargo run
   Compiling jar v0.1.0 (/home/learner/lab/repetition/jar)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/jar`
week  1: put in  5, saved   5
week  2: put in 10, saved  15
week  3: put in 15, saved  30
week  4: put in 20, saved  50
week  5: put in 25, saved  75
week  6: put in 30, saved 105
week  7: put in 35, saved 140
week  8: put in 40, saved 180
week  9: put in 45, saved 225
week 10: put in 50, saved 275
```

`put_in` is made with `let` inside the loop, so it is a new variable on every turn: it only has to hold this week's amount. `saved` is made before the loop, so the same variable lives through all ten turns and keeps growing. That difference, made inside versus made before, is the whole idea of this lesson.

```figure repetition-accumulator-across-turns
`saved` is one box that lives through every turn and keeps growing, while `put_in` is a new box on each turn and is gone when the turn ends.
```

## Counting only what matches

A counter usually counts only some turns: the ones where an `if` says yes. Here is a thermometer log for one week, the lowest temperature of each day. A `match` from [[decisions]] turns the day's number into its reading; in [[lists]] you will keep readings in a list instead. The program counts the days with frost, below 0 degrees, and adds up all the readings to get an average. In a project `frost`:

```rust
fn main() {
    let mut frosty_days = 0;
    let mut total = 0;

    for day in 1..=7 {
        // the lowest temperature of each day of one week, in degrees
        let low = match day {
            1 => 3,
            2 => -2,
            3 => -5,
            4 => 1,
            5 => -1,
            6 => 4,
            _ => 7,
        };

        total += low;
        if low < 0 {
            frosty_days += 1;
        }
        println!("day {}: low {}, total so far {}, frosty days so far {}", day, low, total, frosty_days);
    }

    println!("Frost on {} of 7 days.", frosty_days);
    println!("The average low is {}.", total / 7);
}
```

```console runnable
$ cd ~/lab/repetition/frost
$ cargo run
   Compiling frost v0.1.0 (/home/learner/lab/repetition/frost)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/frost`
day 1: low 3, total so far 3, frosty days so far 0
day 2: low -2, total so far 1, frosty days so far 1
day 3: low -5, total so far -4, frosty days so far 2
day 4: low 1, total so far -3, frosty days so far 2
day 5: low -1, total so far -4, frosty days so far 3
day 6: low 4, total so far 0, frosty days so far 3
day 7: low 7, total so far 7, frosty days so far 3
Frost on 3 of 7 days.
The average low is 1.
```

- Two accumulators share one loop. `total += low;` runs on every turn; `frosty_days += 1;` runs only when `low < 0`.
- Adding a negative number makes the total smaller, so on day 3 the total drops to -4.
- An **average** is a total divided by how many values went into it: 7 / 7 is 1. Both numbers are whole numbers, so `/` is whole-number division from [[expressions-and-operators]] and drops any fraction: a total of 10 over 7 days would give 1 as well.

## Multiplying instead of adding

Some answers pile up by multiplying. How many different orders can 10 people stand in a queue? The first place can be any of the 10, the second any of the 9 left, and so on: 10 x 9 x 8 x ... x 1. A running **product** works like a running total with two changes: it multiplies, and it starts at **1**, because multiplying by 1 changes nothing, the way adding 0 changes nothing. In a project `lineup`:

```rust
fn main() {
    // how many different orders can 10 people stand in a queue?
    let mut ways = 1;

    for people in 1..=10 {
        ways *= people;
        println!("people: {:>2}, orders: {}", people, ways);
    }
}
```

```console runnable
$ cd ~/lab/repetition/lineup
$ cargo run
   Compiling lineup v0.1.0 (/home/learner/lab/repetition/lineup)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/lineup`
people:  1, orders: 1
people:  2, orders: 2
people:  3, orders: 6
people:  4, orders: 24
people:  5, orders: 120
people:  6, orders: 720
people:  7, orders: 5040
people:  8, orders: 40320
people:  9, orders: 362880
people: 10, orders: 3628800
```

Products grow fast. Change both `10`s to `13` and run it again:

```console
$ cargo run
   Compiling lineup v0.1.0 (/home/learner/lab/repetition/lineup)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/lineup`
people:  1, orders: 1
people:  2, orders: 2
people:  3, orders: 6
people:  4, orders: 24
people:  5, orders: 120
people:  6, orders: 720
people:  7, orders: 5040
people:  8, orders: 40320
people:  9, orders: 362880
people: 10, orders: 3628800
people: 11, orders: 39916800
people: 12, orders: 479001600

thread 'main' (43733) panicked at src/main.rs:6:9:
attempt to multiply with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

This is overflow, from [[expressions-and-operators]]. `ways` has the type Rust picks for a whole number when you do not say, `i32`, which holds numbers up to 2,147,483,647, and 13 x 479,001,600 is more than that. Instead of carrying on with a wrong answer, the program panics: it stops at once with a message, and the message names the line, `src/main.rs:6`. When an accumulator might get big, give it a bigger type: with `let mut ways: u64 = 1;` the program gets all the way to `people: 13, orders: 6227020800`.

## Predict the output

```rust
fn main() {
    let mut total = 0;

    for n in 1..=6 {
        if n % 2 == 0 {
            total += n;
        }
    }

    println!("{}", total);
}
```

```quiz
id: predict-even-total
question: What does the program above print?
options:
  - text: "`12`"
    correct: true
    why: "Only the even numbers are added: 2 + 4 + 6 is 12."
  - text: "`21`"
    why: "That is 1 + 2 + ... + 6. The `if` lets only even numbers through."
  - text: "`3`"
    why: "That would be a counter, `total += 1`. This adds `n` itself."
  - text: "`6`"
    why: "`total` keeps what earlier turns added; it is not replaced by the last even number."
explain: "`n % 2 == 0` is true for 2, 4 and 6, so the total is 2 + 4 + 6 = 12."
```

```rust
fn main() {
    let mut total = 0;

    for n in 1..=4 {
        total += n;
        print!("{} ", total);
    }
    println!();
}
```

```quiz
id: predict-running-total
question: What does the program above print?
options:
  - text: "`1 3 6 10`"
    correct: true
    why: "The total after each turn: 1, then 1 + 2, then 1 + 2 + 3, then 1 + 2 + 3 + 4."
  - text: "`1 2 3 4`"
    why: "It prints `total`, not `n`."
  - text: "`10`"
    why: "The `print!` is inside the loop, so it runs on every turn."
  - text: "`0 1 3 6`"
    why: "`total += n` runs before the `print!` on each turn."
explain: "Printing inside the loop shows the running total as it grows."
```

```rust
fn main() {
    for day in 1..=3 {
        let mut steps = 0;
        steps += day * 1000;
        println!("day {}: {} steps", day, steps);
    }
}
```

```quiz
id: predict-reset-inside
question: What does the program above print?
options:
  - text: "`day 1: 1000 steps`, `day 2: 2000 steps`, `day 3: 3000 steps`"
    correct: true
    why: "`steps` is made again at 0 on every turn, so it only ever holds that day's steps."
  - text: "`day 1: 1000 steps`, `day 2: 3000 steps`, `day 3: 6000 steps`"
    why: "That would be a running total, which needs `steps` made once, before the loop."
  - text: "It does not build, because `steps` is made three times"
    why: "Each turn of the body is a fresh start, and a fresh `let` there is allowed."
explain: "A variable made inside the loop starts again on every turn. To pile up across turns, make it before the loop."
```

```rust
fn main() {
    let mut count = 0;

    for year in 2020..=2030 {
        if year % 4 == 0 {
            count += 1;
        }
    }

    println!("{}", count);
}
```

```quiz
id: predict-count-years
question: What does the program above print?
options:
  - text: "`3`"
    correct: true
    why: "2020, 2024 and 2028 divide by 4. 2032 is past the end of the range."
  - text: "`2`"
    why: "The range includes 2020, its start."
  - text: "`11`"
    why: "11 is how many years the range holds. The counter only goes up when the `if` is true."
  - text: "`6072`"
    why: "That would be adding the years. A counter adds 1."
explain: "A counter goes up by one for each turn that matches: three years here."
```

```quiz
id: product-start
question: "A loop multiplies `ways *= people` for `people` from 1 to 10. What must `ways` start at?"
options:
  - text: "1"
    correct: true
  - text: "0"
    why: "0 times anything is 0, so the answer would be 0 whatever the loop did. Try it: it prints 0."
  - text: "10"
    why: "Starting at 10 would multiply in an extra 10, giving ten times the right answer."
explain: "Start an accumulator at the value that changes nothing: 0 for adding, 1 for multiplying."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet.

```task
id: theatre-seats
title: Seats in a theatre
goal: |
  In a theatre, row 1 has 20 seats and every row has 2 more than the row in front of it. `~/lab/repetition/theatre` should add up the seats in all 12 rows and print `12 rows, 372 seats in all`, but it prints `12 rows, 42 seats in all`, the seats of the last row only. Fix the line that is meant to add each row's seats to the total. Keep the line `let rows = 12;` as it is: a check changes it to try your program on a smaller theatre. No warnings.
hints:
  - "42 is the number of seats in row 12. Which line puts a row's seats into `seats_in_all`, and does it add or replace?"
  - "`seats_in_all = seats;` replaces the total with this row's seats. `+=` adds to it."
folder: /home/learner/lab/repetition/theatre
setup: |
  @include shared/totals.sh
checks:
  - name: The program adds up the seats in all 12 rows
    run: timeout 10 sy-run /home/learner/lab/repetition/theatre | head -n 20
    expect: 12 rows, 372 seats in all
  - name: It adds up a theatre of 3 rows too
    run: |
      rm -rf /tmp/repetition-theatre
      cp -r /home/learner/lab/repetition/theatre /tmp/repetition-theatre
      sed -i 's/let rows = 12;/let rows = 3;/' /tmp/repetition-theatre/src/main.rs
      timeout 10 sy-run /tmp/repetition-theatre | head -n 20
    expect: 3 rows, 66 seats in all
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/theatre
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/theatre
  cat > src/main.rs <<'RS'
  fn main() {
      // row 1 of a theatre has 20 seats, and each row has 2 more than the row in front of it
      let rows = 12;
      let mut seats_in_all = 0;

      for row in 1..=rows {
          let seats = 20 + (row - 1) * 2;
          seats_in_all += seats;
      }

      println!("{} rows, {} seats in all", rows, seats_in_all);
  }
  RS
  cargo run
```

```task
id: count-leap-years
title: Count the leap years
goal: |
  `~/lab/repetition/leap_years` goes through every year from 1900 to 2100 and already knows which ones are leap years: the `if` is true for them. It should count them and print `49 leap years from 1900 to 2100`, but the counter never goes up, so it prints 0. Make it count. Keep the line `let last = 2100;` as it is: a check changes it to count a shorter stretch of years. No warnings.
hints:
  - "The `TODO` comment is where the counting belongs: inside the `if`, so it only runs for leap years."
  - "A counter goes up by one: `leap_years += 1;`."
folder: /home/learner/lab/repetition/leap_years
setup: |
  @include shared/totals.sh
checks:
  - name: The program counts 49 leap years from 1900 to 2100
    run: timeout 10 sy-run /home/learner/lab/repetition/leap_years | head -n 20
    expect: 49 leap years from 1900 to 2100
  - name: It counts the leap years from 1900 to 2000 too
    run: |
      rm -rf /tmp/repetition-leap-years
      cp -r /home/learner/lab/repetition/leap_years /tmp/repetition-leap-years
      sed -i 's/let last = 2100;/let last = 2000;/' /tmp/repetition-leap-years/src/main.rs
      timeout 10 sy-run /tmp/repetition-leap-years | head -n 20
    expect: 25 leap years from 1900 to 2000
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/leap_years
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/leap_years
  cat > src/main.rs <<'RS'
  fn main() {
      let first = 1900;
      let last = 2100;
      let mut leap_years = 0;

      for year in first..=last {
          if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
              leap_years += 1;
          }
      }

      println!("{} leap years from {} to {}", leap_years, first, last);
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Making the accumulator inside the loop.** It starts again on every turn, and it does not exist after the loop either. `println!` after the loop then fails:

  ```text
  error[E0425]: cannot find value `total` in this scope
   --> src/main.rs:7:40
    |
  7 |     println!("1 + 2 + ... + 100 = {}", total);
    |                                        ^^^^^
    |
  help: the binding `total` is available in a different scope in the same function
  ```

  A variable made inside a pair of braces lives only until the closing `}`; [[functions]] explains this fully. Make it before the loop.
- **Setting the total back to 0 inside the loop.** With `let mut total = 0;` before the loop and `total = 0;` inside it, the program builds without a word and adds up only the last turn: the 1 to 100 program printed `1 + 2 + ... + 100 = 100`.
- **No starting value.** `let mut total: i32;` with no `= 0` gives error[E0381]: used binding `total` is possibly-uninitialized, with "if the `for` loop runs 0 times, `total` is not initialized". Rust never lets you read a variable that might not have a value.
- **Replacing instead of adding.** `total = value;` keeps only the last value. Adding is `total += value;`.
- **A product that starts at 0.** `let mut ways = 0;` makes every product 0. Start a product at 1.
- **A total that outgrows its type.** In a debug build that panics with attempt to multiply with overflow, or attempt to add with overflow. Give the accumulator a bigger type, such as `u64`.
````

## Words from this lesson

- **count**: how many things there are, or how many matched a condition.
- **total**: what you get when you add a set of values together.
- **accumulator**: a variable made before a loop that piles up an answer across its turns.
- **counter**: an accumulator that goes up by one each time something happens: `count += 1`.
- **running total**: an accumulator that adds each turn's value: `total += value`.
- **running product**: an accumulator that multiplies each turn's value in, starting at 1.
- **average**: a total divided by how many values went into it.
