---
id: for-and-ranges
title: For and ranges
summary: "Count through a range of numbers with `for`, which does the counting for you: forwards with `..` and `..=`, backwards with `rev`, in steps with `step_by`, and one loop inside another for tables."
minutes: 30
objectives:
  - Write a range with `..` and `..=` and say exactly which numbers it holds
  - Repeat code once for each number in a range with `for`
  - Count backwards with `rev` and in steps with `step_by`
  - Put one `for` loop inside another to fill a table, and count how many turns it makes
sources:
  - title: The Rust Programming Language, Looping Through a Collection with for
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#looping-through-a-collection-with-for
  - title: Rust by Example, for and range
    url: https://doc.rust-lang.org/rust-by-example/flow_control/for.html
  - title: The Rust Reference, Range expressions
    url: https://doc.rust-lang.org/reference/expressions/range-expr.html
resources:
  - title: Keyword for
    url: https://doc.rust-lang.org/std/keyword.for.html
    kind: reference
    note: The for keyword in the standard library's docs, with ranges and examples.
  - title: Iterator::step_by
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.step_by
    kind: reference
    note: What step_by does, its examples, and why a step of 0 panics.
---

## When you know how many times

A times table has ten lines. A week has seven days. A countdown to midnight has ten seconds. In these jobs you know how many turns you need before the loop starts, and what you want is to do something once **for each** number: for each day from 1 to 7, for each second from 10 down to 1.

You could do that with a `while` loop and a counter, as in the last lesson:

```rust
fn main() {
    let mut day = 1;
    while day < 8 {
        println!("day {} of the week", day);
        day += 1;
    }
}
```

It works, but you had to write three separate pieces: the counter's start, `let mut day = 1`; the end, `day < 8`; and the step, `day += 1`. Forget the step and the loop never ends. Counting is so common that every language has a loop that does it for you.

## The idea: a range and a `for`

A **range** is a run of whole numbers from a start to an end, written with two dots. `1..8` is the numbers 1, 2, 3, 4, 5, 6 and 7: it starts at 1 and stops **before** 8. With an `=` after the dots, `1..=7`, the end is included:

```text
1..8     1  2  3  4  5  6  7  .       the end, 8, is left out
1..=7    1  2  3  4  5  6  7          ..= keeps the end, 7
```

Both hold the same seven numbers. A **`for` loop** takes the numbers of a range one at a time, and runs its body once for each, with a name you choose holding the number of this turn.

## `for` in Rust

Make a project `week` in `~/lab/repetition`, as before, with this program:

```rust
fn main() {
    for day in 1..8 {
        println!("day {} of the week", day);
    }
}
```

```console runnable
$ cd ~/lab/repetition/week
$ cargo run
   Compiling week v0.1.0 (/home/learner/lab/repetition/week)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/week`
day 1 of the week
day 2 of the week
day 3 of the week
day 4 of the week
day 5 of the week
day 6 of the week
day 7 of the week
```

- `for day in 1..8 {` reads as it sounds: for each `day` in the range from 1 to 8, leaving 8 out. `for` and `in` are keywords; `day` is a name you pick.
- `day` is a new variable on each turn. On the first turn it is 1, on the second 2, and so on. You do not write `let`, `mut` or `+= 1`: the `for` loop makes the variable and moves it on.
- When the range runs out, after 7, the loop ends and the program goes on below it.

The same output as the `while` version, from one line instead of three, and with no step to forget.

### Using the number

The loop variable is an ordinary value inside the body, so you can compute with it. The 7 times table, in a project `table`:

```rust
fn main() {
    for n in 1..=10 {
        println!("{} x 7 = {}", n, n * 7);
    }
}
```

```console runnable
$ cd ~/lab/repetition/table
$ cargo run
   Compiling table v0.1.0 (/home/learner/lab/repetition/table)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/table`
1 x 7 = 7
2 x 7 = 14
3 x 7 = 21
4 x 7 = 28
5 x 7 = 35
6 x 7 = 42
7 x 7 = 49
8 x 7 = 56
9 x 7 = 63
10 x 7 = 70
```

`1..=10` says "1 to 10" the way a person would. `1..11` holds the same numbers, but `..=` makes the last one easy to see. Use `..=` when you think of the end as included, and `..` when you think of it as a limit you stop before.

### Not using the number

Sometimes you only want something done a number of times, and the turn's number does not matter. Name the variable `_`, an underscore, which means "a value I do not need". In a project `cheer`:

```rust
fn main() {
    for _ in 0..3 {
        println!("Hip hip, hooray!");
    }
}
```

```console runnable
$ cd ~/lab/repetition/cheer
$ cargo run
   Compiling cheer v0.1.0 (/home/learner/lab/repetition/cheer)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/cheer`
Hip hip, hooray!
Hip hip, hooray!
Hip hip, hooray!
```

`0..3` has three numbers, 0, 1 and 2, so the body runs three times. If you write `for n in 0..3` and never use `n`, rustc warns you with warning: unused variable: `n`, and suggests the underscore.

## Backwards and in steps

A range counts up by one. Two methods change that. A method, as in [[values-and-types]], is an action you ask a value to do, written after it with a dot and brackets: `(1..=5).rev()` asks the range `1..=5` to `rev`, reverse itself. The brackets around the range are needed, so that `.rev()` applies to the whole range and not just to the `5`.

- **`rev()`** gives the same numbers in reverse order.
- **`step_by(n)`** takes the first number, then every `n`th one after it.

Here they are side by side, in a project `ranges`. `print!`, from [[values-and-types]], is `println!` without the line break at the end, so each loop prints its numbers on one line, and the empty `println!()` after it ends that line:

```rust
fn main() {
    for n in 1..5 {
        print!("{} ", n);
    }
    println!();

    for n in 1..=5 {
        print!("{} ", n);
    }
    println!();

    for n in (1..=5).rev() {
        print!("{} ", n);
    }
    println!();

    for n in (0..=20).step_by(5) {
        print!("{} ", n);
    }
    println!();

    for n in (0..=20).rev().step_by(5) {
        print!("{} ", n);
    }
    println!();
}
```

```console runnable
$ cd ~/lab/repetition/ranges
$ cargo run
   Compiling ranges v0.1.0 (/home/learner/lab/repetition/ranges)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/ranges`
1 2 3 4 
1 2 3 4 5 
5 4 3 2 1 
0 5 10 15 20 
20 15 10 5 0
```

- `1..5` stops before 5; `1..=5` includes it.
- `(1..=5).rev()` is 5 down to 1. To count down, write the range from small to large and reverse it.
- `(0..=20).step_by(5)` starts at 0 and takes every fifth number: 0, 5, 10, 15, 20.
- `(0..=20).rev().step_by(5)` reverses first, then steps: 20, 15, 10, 5, 0. Methods run left to right.

### A timetable with `step_by`

A bus leaves at 7:00 and then every 15 minutes. In a project `bus`:

```rust
fn main() {
    // a bus leaves at 7:00 and then every 15 minutes until 8:00
    for minute in (0..60).step_by(15) {
        println!("7:{:02}", minute);
    }
    println!("8:00");
}
```

```console runnable
$ cd ~/lab/repetition/bus
$ cargo run
   Compiling bus v0.1.0 (/home/learner/lab/repetition/bus)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/bus`
7:00
7:15
7:30
7:45
8:00
```

`{:02}` is the zero padding from [[values-and-types]]: it prints the number at least two characters wide, filling the space in front with zeros, so 0 prints as `00` and the times look right. `0..60` stops before 60, because 7:60 is not a time: the 8:00 bus is printed after the loop.

### A range that is empty

A range whose start is not below its end holds no numbers at all, and a `for` over it runs zero times. That is not an error, so nothing warns you. In a project `empty`:

```rust
fn main() {
    let first = 12;
    let last = 9;

    println!("before the loop");
    for seat in first..=last {
        println!("seat {}", seat);
    }
    println!("after the loop");
}
```

```console runnable
$ cd ~/lab/repetition/empty
$ cargo run
   Compiling empty v0.1.0 (/home/learner/lab/repetition/empty)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/empty`
before the loop
after the loop
```

A range can start and end at variables, as here, which is how a program loops over seats or days it only knows when it runs. `12..=9` counts up from 12 and is already past 9, so it is empty. To go from 12 down to 9, write `(9..=12).rev()`.

## A loop inside a loop

The body of a `for` can hold anything, including another `for`. The inner loop then runs **all** its turns for **each** turn of the outer one. A multiplication grid, in a project `grid`:

```rust
fn main() {
    for row in 1..=5 {
        for column in 1..=5 {
            print!("{:>4}", row * column);
        }
        println!();
    }
}
```

```console runnable
$ cd ~/lab/repetition/grid
$ cargo run
   Compiling grid v0.1.0 (/home/learner/lab/repetition/grid)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/grid`
   1   2   3   4   5
   2   4   6   8  10
   3   6   9  12  15
   4   8  12  16  20
   5  10  15  20  25
```

- The outer loop takes `row` from 1 to 5. For each row, the inner loop takes `column` from 1 to 5 and prints one product.
- `{:>4}` from [[values-and-types]] prints each number right-aligned in four characters, so the columns line up.
- `println!()` comes after the inner loop but inside the outer one, so it ends each row.
- The inner body ran 5 times for each of the 5 rows: 25 turns, 25 numbers.

```figure repetition-nested-loop-grid
The inner loop sweeps a whole row, column 1 to 5, before the outer loop moves `row` on to the next one.
```

To count the turns of nested loops, multiply: the outer loop's turns times the inner loop's.

## Which loop to use

You have now met all three of Rust's loops. Each fits a different kind of job:

| loop | use it when | example |
| --- | --- | --- |
| `for` | you go through numbers you know before the loop starts | each day from 1 to 7 |
| `while` | you repeat while a condition holds, checked first | ride while the card has 3 |
| `loop` | you repeat until something happens, or need a value out | heat until the water boils |

Most loops in real programs are `for` loops, because counting is the most common job and `for` is the hardest to get wrong. In [[lists]] the same `for` goes through the items of a list.

## Predict the output

Write the numbers of each range down before you answer.

```rust
fn main() {
    for i in 2..6 {
        print!("{} ", i);
    }
    println!();
}
```

```quiz
id: predict-range
question: What does the program above print?
options:
  - text: "`2 3 4 5`"
    correct: true
    why: "The range starts at 2 and stops before 6."
  - text: "`2 3 4 5 6`"
    why: "`..` leaves the end out. `2..=6` would include 6."
  - text: "`3 4 5`"
    why: "The start of a range is included."
  - text: "`2`, `3`, `4` and `5` on four lines"
    why: "`print!` does not end the line, so they all go on one line."
explain: "`a..b` holds the numbers from `a` up to, but not including, `b`."
```

```rust
fn main() {
    for n in (1..=10).rev().step_by(3) {
        print!("{} ", n);
    }
    println!();
}
```

```quiz
id: predict-rev-step
question: What does the program above print?
options:
  - text: "`10 7 4 1`"
    correct: true
    why: "Reversed, the range is 10 down to 1, and every third of those is 10, 7, 4 and 1."
  - text: "`1 4 7 10`"
    why: "That is stepping first and never reversing. Here `rev` comes first, so it counts down."
  - text: "`10 4 1`"
    why: "`step_by(3)` takes one number, then skips two: 10, then 7, then 4, then 1."
  - text: "`9 6 3`"
    why: "Stepping starts at the first number of the reversed range, 10."
explain: "Methods run left to right: `rev` turns the range around, then `step_by(3)` takes every third number."
```

```rust
fn main() {
    let mut lines = 0;

    for hour in 1..=3 {
        for quarter in 0..4 {
            println!("{}:{:02}", hour, quarter * 15);
            lines += 1;
        }
    }

    println!("{} lines", lines);
}
```

```quiz
id: predict-nested
question: "What are the last two lines the program above prints?"
options:
  - text: "`3:45`, then `12 lines`"
    correct: true
    why: "3 hours times 4 quarters is 12 turns, and the last turn is hour 3, quarter 3, which is 45 minutes."
  - text: "`3:60`, then `12 lines`"
    why: "`0..4` stops before 4, so the last quarter is 3, and 3 x 15 is 45."
  - text: "`4:00`, then `16 lines`"
    why: "`1..=3` ends at 3, and the inner loop has 4 turns: 3 x 4 is 12."
  - text: "`3:45`, then `7 lines`"
    why: "The inner loop runs all 4 of its turns for each of the 3 outer turns. Multiply, do not add."
explain: "Nested loops make the outer turns times the inner turns: 3 x 4 = 12 lines of times, from `1:00` to `3:45`."
```

```quiz
id: empty-range
question: "`for seat in 12..=9 { println!(\"seat {}\", seat); }` What happens?"
options:
  - text: Nothing is printed, and there is no error
    correct: true
  - text: "It prints `seat 12`, `seat 11`, `seat 10` and `seat 9`"
    why: "A range never counts down by itself. That needs `(9..=12).rev()`."
  - text: rustc refuses to build it
    why: "An empty range is allowed, because its ends are often variables only known when the program runs."
explain: "A range whose start is past its end is empty, and a `for` over it runs zero times."
```

```quiz
id: range-count
question: "How many times does the body of `for _ in 5..=9 { ... }` run?"
options:
  - text: "5"
    correct: true
    why: "5, 6, 7, 8 and 9."
  - text: "4"
    why: "That is `5..9`, which leaves the 9 out."
  - text: "9"
    why: "The range starts at 5, not 1."
explain: "`a..b` runs `b - a` times; `a..=b` runs one more, `b - a + 1`."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet.

```task
id: eight-times
title: The whole 8 times table
goal: |
  `~/lab/repetition/eight_times` should print the 8 times table from `8 x 1 = 8` to `8 x 10 = 80`, one line each. It stops one line short, at `8 x 9 = 72`. Fix its range so that it prints all ten lines, with no warnings.
hints:
  - "Which numbers does `1..10` hold? Write them down."
  - "`..=` includes the end of the range."
folder: /home/learner/lab/repetition/eight_times
setup: |
  @include shared/for.sh
checks:
  - name: The program prints the 8 times table from 1 to 10
    run: timeout 10 sy-run /home/learner/lab/repetition/eight_times | head -n 20
    expect: |-
      8 x 1 = 8
      8 x 2 = 16
      8 x 3 = 24
      8 x 4 = 32
      8 x 5 = 40
      8 x 6 = 48
      8 x 7 = 56
      8 x 8 = 64
      8 x 9 = 72
      8 x 10 = 80
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/eight_times
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/eight_times
  cat > src/main.rs <<'RS'
  fn main() {
      // the 8 times table, from 8 x 1 up to 8 x 10
      for n in 1..=10 {
          println!("8 x {} = {}", n, 8 * n);
      }
  }
  RS
  cargo run
```

```task
id: new-year-for
title: A countdown with for
goal: |
  `~/lab/repetition/new_year` counts down from 10 to 1 with a `while` loop and a `mut` variable, then prints `Happy New Year!`. Rewrite it with a `for` loop over a range, with no `while` and no `mut` left, so that it still prints `10` down to `1`, one per line, then `Happy New Year!`, with no warnings.
hints:
  - "A range counts up. Write it from 1 to 10 and reverse it."
  - "`(1..=10).rev()` needs the brackets around the range."
folder: /home/learner/lab/repetition/new_year
setup: |
  @include shared/for.sh
checks:
  - name: The program counts down from 10 to 1, then wishes a happy new year
    run: timeout 10 sy-run /home/learner/lab/repetition/new_year | head -n 20
    expect: |-
      10
      9
      8
      7
      6
      5
      4
      3
      2
      1
      Happy New Year!
  - name: src/main.rs has a for loop, and no while or mut
    run: |
      grep -c -E '^[[:space:]]*for ' /home/learner/lab/repetition/new_year/src/main.rs
      grep -c -w -E 'while|mut' /home/learner/lab/repetition/new_year/src/main.rs
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/new_year
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/new_year
  cat > src/main.rs <<'RS'
  fn main() {
      for seconds in (1..=10).rev() {
          println!("{}", seconds);
      }

      println!("Happy New Year!");
  }
  RS
  cargo run
```

```task
id: train-times
title: A train timetable
goal: |
  `~/lab/repetition/trains` prints a heading for a timetable, `Trains from 9:00 to 10:00:`, and nothing else. A train leaves at 9:00 and then every 12 minutes. Add a `for` loop with `step_by` that prints every departure before 10:00, one per line under the heading: `9:00`, `9:12`, `9:24`, `9:36` and `9:48`, with no warnings.
hints:
  - "The minutes go from 0 up to, but not including, 60, in steps of 12."
  - "`{:02}` prints 0 as `00`, as the bus timetable did."
folder: /home/learner/lab/repetition/trains
setup: |
  @include shared/for.sh
checks:
  - name: The program prints the heading and the five departures
    run: timeout 10 sy-run /home/learner/lab/repetition/trains | head -n 20
    expect: |-
      Trains from 9:00 to 10:00:
      9:00
      9:12
      9:24
      9:36
      9:48
  - name: src/main.rs has a for loop with step_by
    run: grep -c -E 'for .* in .*step_by' /home/learner/lab/repetition/trains/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/trains
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/trains
  cat > src/main.rs <<'RS'
  fn main() {
      // a train leaves at 9:00 and then every 12 minutes, until the last one before 10:00
      println!("Trains from 9:00 to 10:00:");
      for minute in (0..60).step_by(12) {
          println!("9:{:02}", minute);
      }
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **`..` when you meant `..=`.** `1..10` stops at 9. The program builds and runs, and the last line is missing. Say the range's last number out loud before you trust it.
- **A method on a range without brackets.** `for n in 1..=5.rev()` asks the number 5 to reverse itself:

  ```text
  error[E0689]: can't call method `rev` on type `{integer}`
  ...
  help: you must surround the range in parentheses to call its `rev` function
    |
  2 |     for n in (1..=5).rev() {
    |              +     +
  ```

  Write `(1..=5).rev()`.
- **Changing the loop variable.** `for n in 1..=10 { ...; n += 1; }` gives error[E0384]: cannot assign twice to immutable variable `n`. Even with `for mut n`, it does not skip anything: the next turn takes the next number from the range, whatever you did to `n`. To skip numbers, use `step_by`.
- **Counting down with a backwards range.** `for n in 10..1` is empty and prints nothing, with no error. Write `(1..10).rev()`, or `(1..=10).rev()` to include 10.
- **A step of 0.** `(0..60).step_by(0)` builds, then panics as it runs with assertion failed: step != 0, because it would never move on.
- **A loop variable you do not use.** warning: unused variable: `n`. Name it `_` instead.
````

## Words from this lesson

- **range**: a run of whole numbers from a start to an end. `a..b` leaves `b` out; `a..=b` includes it.
- **`for` loop**: a loop that runs its body once for each number of a range (and, in [[lists]], each item of a list), with a new variable holding the number of this turn.
- **loop variable**: the name after `for`, which holds a different number on each turn.
- **`_`**: a name for a value you do not need, such as a loop variable you never use.
- **`rev()`**: gives a range's numbers in reverse order.
- **`step_by(n)`**: takes a range's first number and then every `n`th one after it.
- **empty range**: a range whose start is not below its end; a `for` over it runs zero times.
- **nested loops**: a loop inside the body of another; the inner one runs all its turns for each turn of the outer one.
