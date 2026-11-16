---
id: division-and-remainder
title: Division and remainder
summary: Dividing whole numbers gives a whole number and drops the rest, and `%` gives you the rest. Together they split minutes into hours, find the last digit of a number and wrap a clock past midnight.
minutes: 30
objectives:
  - Predict the result of dividing whole numbers, and of dividing decimals
  - Use `%` to get the remainder, and use it to test, split and wrap numbers
  - Say what happens when a program divides by zero
sources:
  - title: The Rust Programming Language, Numeric Operations
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#numeric-operations
  - title: The Rust Reference, Arithmetic and logical binary operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#arithmetic-and-logical-binary-operators
  - title: Trait std::ops::Rem
    url: https://doc.rust-lang.org/std/ops/trait.Rem.html
resources:
  - title: Primitive type i32, method rem_euclid
    url: https://doc.rust-lang.org/std/primitive.i32.html#method.rem_euclid
    kind: reference
    note: A remainder that is never negative, for when a value can go below zero and must still wrap around.
  - title: Primitive type f64
    url: https://doc.rust-lang.org/std/primitive.f64.html
    kind: reference
    note: What `inf` and `NaN` are, and every method a decimal number has.
---

Seventeen cookies, five friends. Each friend gets three, and two are left over. You did two calculations there, not one: how many each gets, and how many remain. Programs need both all the time, to turn minutes into hours, cents into euros, or a count of days into weeks.

## Two answers to one division

When you divide whole numbers, Rust gives you a whole number. Whatever does not divide evenly is dropped. That is **integer division** (an **integer** is a whole number, the kind of value `i32` and `u8` hold). The part that was dropped is the **remainder**, and the `%` operator gives it to you.

```text
17 cookies shared by 5 friends

friend 1   friend 2   friend 3   friend 4   friend 5   left over
  ooo        ooo        ooo        ooo        ooo         oo

17 / 5  is 3, each friend's share
17 % 5  is 2, what is left over
```

The two always fit back together: 3 shares of 5 is 15, and 15 plus the 2 left over is 17. For any two whole numbers `a` and `b`, `a / b * b + a % b` is `a` again.

`%` has the same precedence as `*` and `/`, so it goes before `+` and `-`. Some languages and books call it **modulo**, or "mod" for short.

Make a project for this lesson's examples, then put this program in its `src/main.rs`:

```console runnable
$ cd ~/lab/expressions-and-operators
$ cargo new division
    Creating binary (application) `division` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd division
```

```rust
fn main() {
    let cookies = 17;
    let friends = 5;
    let each = cookies / friends;
    let left_over = cookies % friends;
    println!("each friend gets {each} cookies");
    println!("{left_over} cookies are left over");
}
```

```console runnable
$ cargo run
   Compiling division v0.1.0 (/home/learner/lab/expressions-and-operators/division)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/division`
each friend gets 3 cookies
2 cookies are left over
```

## Whole numbers and decimals divide differently

The same `/` does two different things, depending on the type of its operands:

```rust
fn main() {
    println!("{}", 7 / 2);
    println!("{}", 7.0 / 2.0);
    println!("{}", 2 / 3);
    println!("{}", 2.0 / 3.0);
    println!("{}", -7 / 2);
    println!("{}", -7 % 2);
}
```

```console runnable
$ cargo run -q
3
3.5
0
0.6666666666666666
-3
-1
```

- `7 / 2` is 3: both operands are integers, so the answer is an integer, and the half is dropped. It is not rounded: 3.5 becomes 3, not 4.
- `7.0 / 2.0` is 3.5: both are decimals, so the answer keeps its fraction.
- `2 / 3` is 0. Two thirds is less than one whole, and the fraction is dropped. This one surprises people most.
- `2.0 / 3.0` is 0.6666666666666666, as close to two thirds as an `f64` can get.
- `-7 / 2` is -3: the fraction is dropped toward zero, so -3.5 becomes -3, not -4. This is called **truncating**: cutting off what comes after the point.
- `-7 % 2` is -1: a remainder takes the sign of the number on the left. -3 times 2 is -6, and -7 is 1 further down.

Integer division is not a mistake in the language: it is what you want when you count whole things. A friend cannot get 3.4 cookies. When you do want the fraction, use decimals on both sides.

## Splitting a number into parts

Division and remainder together split one amount into bigger and smaller units. A runner's lap took 754 seconds. How many minutes is that, and how many seconds over?

```rust
fn main() {
    let lap = 754;
    let minutes = lap / 60;
    let seconds = lap % 60;
    println!("{lap} seconds is {minutes} min {seconds} s");
}
```

```console runnable
$ cargo run -q
754 seconds is 12 min 34 s
```

754 / 60 is 12 whole minutes (12 times 60 is 720), and 754 % 60 is the 34 seconds that did not make another minute.

The same idea takes a number apart digit by digit. Dividing by 10 drops the last digit, and the remainder by 10 is the last digit:

```rust
fn main() {
    let number = 1234;
    println!("last digit: {}", number % 10);
    println!("without the last digit: {}", number / 10);
    println!("tens digit: {}", number / 10 % 10);
    println!("1234 % 2 is {}", number % 2);
    println!("7 % 2 is {}", 7 % 2);
}
```

```console runnable
$ cargo run -q
last digit: 4
without the last digit: 123
tens digit: 3
1234 % 2 is 0
7 % 2 is 1
```

`number / 10 % 10` runs left to right: 1234 / 10 is 123, and 123 % 10 is 3, the tens digit. The last two lines are the most common use of `%` there is: a number's remainder by 2 is 0 when it is **even** and 1 when it is **odd** (for a negative odd number it is -1, as `-7 % 2` showed above). In the next lesson you will turn that into a true or false answer with `==`.

## Wrapping around

A clock goes from 23:00 to 0:00, not to 24:00. A week goes from day 6 back to day 0. Taking the remainder after you add keeps a number inside its range, so it wraps around to the start:

```rust
fn main() {
    let now = 22;
    let later = (now + 5) % 24;
    println!("5 hours after {now}:00 it is {later}:00");

    let today = 5;
    let in_ten_days = (today + 10) % 7;
    println!("10 days after day {today} it is day {in_ten_days}");
}
```

```console runnable
$ cargo run -q
5 hours after 22:00 it is 3:00
10 days after day 5 it is day 1
```

22 + 5 is 27, and 27 % 24 is 3: one full day of 24 hours goes away, and 3 is what is left. The parentheses matter: without them, `now + 5 % 24` would work out `5 % 24` first. For the days, numbered 0 to 6 starting with Monday, day 5 is Saturday; 5 + 10 is 15, and 15 % 7 is 1, a Tuesday.

```text
hours:  20  21  22  23 | 0   1   2   3   4
                ^        a new day   ^
              start              5 hours on

22 + 5 is 27, past the end of the day
27 % 24 is 3, the hour on the clock
```

## Dividing by zero

Nothing can be split into zero groups, so dividing a whole number by zero has no answer. When rustc can see that a division will always be by zero, it refuses to build the program:

```rust
fn main() {
    let total = 270;
    let count = 0;
    println!("average: {}", total / count);
}
```

```console runnable
$ cargo run
   Compiling division v0.1.0 (/home/learner/lab/expressions-and-operators/division)
error: this operation will panic at runtime
 --> src/main.rs:4:29
  |
4 |     println!("average: {}", total / count);
  |                             ^^^^^^^^^^^^^ attempt to divide `270_i32` by zero
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `division` (bin "division") due to 1 previous error
```

"This operation will panic at runtime": to **panic** is what a Rust program does when it hits something it cannot go on from. It stops at once and prints a message saying why. **Runtime** is the time when the program runs, as opposed to when it is compiled. rustc worked out that `count` is 0 on this line every single time, so the program could only ever stop here, and it would rather not build it at all. `270_i32` is how rustc writes the number 270 of type `i32`.

rustc does not catch every case before the program runs. Add one line that prints `count` first:

```rust
fn main() {
    let total = 270;
    let count = 0;
    println!("{count} readings");
    println!("average: {}", total / count);
}
```

```console runnable
$ cargo run
   Compiling division v0.1.0 (/home/learner/lab/expressions-and-operators/division)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/division`
0 readings

thread 'main' (23724) panicked at src/main.rs:5:29:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

This time it builds, and the program panics when it gets to the division. Read the message from the top:

- `0 readings` is the first `println!`, which ran normally.
- `thread 'main' (23724) panicked at src/main.rs:5:29` says where it stopped: file `src/main.rs`, line 5, column 29, the `total / count`. A **thread** is one line of work in a running program; yours has one, called `main`. The number in brackets changes every run.
- `attempt to divide by zero` says why.
- The `note` offers more detail about how the program got there, which [[errors-and-debugging]] shows you how to read.

The second `println!` never printed anything. A panic ends the program right where it happens.

Decimals are different. Dividing an `f64` by zero does not panic: the answer is a special value.

```rust
fn main() {
    println!("{}", 10.0 / 0.0);
    println!("{}", -10.0 / 0.0);
    println!("{}", 0.0 / 0.0);
}
```

```console runnable
$ cargo run -q
inf
-inf
NaN
```

`inf` is **infinity**, bigger than any number, and `-inf` is its negative. `NaN` means "not a number", the answer to 0 divided by 0. Both are a sign that something went wrong earlier, and they spread: anything added to `NaN` is `NaN`. The lesson And, or, not shows how to skip a division when the count is zero.

## Predict the output

Trace each program by hand, then run it to check.

```rust
fn main() {
    println!("{} {}", 23 / 4, 23 % 4);
}
```

```quiz
id: predict-split
question: What does this program print?
options:
  - text: "5 3"
    correct: true
  - text: "5.75 3"
    why: Both operands of `23 / 4` are integers, so the answer is an integer and the .75 is dropped.
  - text: "6 3"
    why: Integer division does not round up; it drops the fraction.
explain: "4 goes into 23 five whole times, making 20, and 3 is left over."
```

```rust
fn main() {
    println!("{}", 7 / 2 * 2);
}
```

```quiz
id: predict-drop-then-multiply
question: What does this program print?
options:
  - text: "6"
    correct: true
  - text: "7"
    why: "That would be true for decimals. Here `7 / 2` is 3, the half is already gone, and 3 * 2 is 6."
  - text: "1"
    why: "That is `7 / (2 * 2)`. `/` and `*` are on the same level, so the left one goes first."
explain: Left to right, 7 / 2 is 3, then 3 * 2 is 6. Integer division loses the remainder for good.
```

```rust
fn main() {
    let now = 20;
    let later = (now + 9) % 24;
    println!("{later}");
}
```

```quiz
id: predict-clock
question: What does this program print?
options:
  - text: "5"
    correct: true
  - text: "29"
    why: "The `% 24` takes away the full day: 29 % 24 is 5."
  - text: "1"
    why: That is 29 / 24, the number of whole days, not what is left over.
explain: "20 + 9 is 29 hours, one full day of 24 and 5 more: 5 in the morning."
```

```rust
fn main() {
    let year = 4071;
    println!("{}", year / 10 % 10);
}
```

```quiz
id: predict-digit
question: What does this program print?
options:
  - text: "7"
    correct: true
  - text: "1"
    why: That is `year % 10`, the last digit. Dividing by 10 first drops the 1.
  - text: "407"
    why: "That is `year / 10` alone. The `% 10` then keeps only its last digit."
explain: "4071 / 10 is 407, and 407 % 10 is 7, the tens digit of 4071."
```

```rust
fn main() {
    println!("{}", -9 / 2);
}
```

```quiz
id: predict-negative
question: What does this program print?
options:
  - text: "-4"
    correct: true
  - text: "-5"
    why: Integer division drops the fraction toward zero, so -4.5 becomes -4, not -5.
  - text: "-4.5"
    why: Both operands are integers, so the answer is an integer.
explain: "-9 / 2 is -4.5 with the fraction cut off toward zero: -4."
```

## Practice

```task
id: film-length
title: Hours and minutes
goal: |
  `~/lab/expressions-and-operators/film_length` should say how long a film is in hours and minutes. Replace the two `0`s with expressions built from `film`, so that the program prints `135 minutes is 2 h 15 min`, with no warnings. The check changes `film` to other lengths and runs it again.
hints:
  - "One hour is 60 minutes. How many whole hours fit in `film` is an integer division."
  - "The minutes that do not make a whole hour are the remainder: `%`."
folder: /home/learner/lab/expressions-and-operators/film_length
setup: |
  @include shared/division.sh
checks:
  - name: The program prints 135 minutes is 2 h 15 min
    run: sy-run /home/learner/lab/expressions-and-operators/film_length
    expect: "135 minutes is 2 h 15 min"
  - name: It works for a 59-minute and a 180-minute film too
    run: |
      p=/home/learner/lab/expressions-and-operators/film_length
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-film-length
      for n in 59 180; do
        mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
        sed -i "s/let film = 135;/let film = $n;/" $d/src/main.rs
        sy-run $d
      done
    expect: |-
      59 minutes is 0 h 59 min
      180 minutes is 3 h 0 min
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/film_length
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/film_length
  cat > src/main.rs <<'RS'
  fn main() {
      // a film's length in minutes
      let film = 135;

      let hours = film / 60;
      let minutes = film % 60;

      println!("{film} minutes is {hours} h {minutes} min");
  }
  RS
  cargo run
```

```task
id: train-arrival
title: Past midnight
goal: |
  `~/lab/expressions-and-operators/arrival` works out when a night train arrives. It leaves at 22:40 and the trip takes 315 minutes, so it arrives at 3:55 the next morning, but the program prints `arrives at 27:55`. Fix the line that works out `hour` so that the hour wraps around after 23, as a clock does, and the program prints `arrives at 3:55`, with no warnings. The check changes the length of the trip and runs it again.
hints:
  - "`total / 60` is the number of hours since midnight on the day the train left, which can be 24 or more."
  - "A day has 24 hours. The remainder by 24 keeps a number of hours between 0 and 23."
folder: /home/learner/lab/expressions-and-operators/arrival
setup: |
  @include shared/division.sh
checks:
  - name: The program prints arrives at 3:55
    run: sy-run /home/learner/lab/expressions-and-operators/arrival
    expect: "arrives at 3:55"
  - name: With trips of 100 and 30 minutes, it prints 0:20 and 23:10
    run: |
      p=/home/learner/lab/expressions-and-operators/arrival
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-arrival
      for n in 100 30; do
        mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
        sed -i "s/let trip = 315;/let trip = $n;/" $d/src/main.rs
        sy-run $d
      done
    expect: |-
      arrives at 0:20
      arrives at 23:10
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/arrival
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/arrival
  cat > src/main.rs <<'RS'
  fn main() {
      // the night train leaves at 22:40, and the trip takes 315 minutes
      let departure_hour = 22;
      let departure_minute = 40;
      let trip = 315;

      // minutes since midnight on the day it leaves, when it arrives
      let total = departure_hour * 60 + departure_minute + trip;

      let hour = total / 60 % 24;
      let minute = total % 60;
      println!("arrives at {hour}:{minute}");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Expecting a fraction from whole numbers.** `7 / 2` is `3` and `2 / 3` is `0`, with no warning, because both operands are integers. Write `7.0 / 2.0` when you want `3.5`.
- **Expecting integer division to round.** `-7 / 2` is `-3` and `7 / 2` is `3`: the fraction is cut off toward zero, never rounded.
- **Reading `%` as percent.** `200 % 15` is `5`, the remainder, not 15 percent of 200. Fifteen percent is `200 * 15 / 100`, which is `30`.
- **Dividing by a zero rustc can see.** `total / count` with `let count = 0;` stops the build with `error: this operation will panic at runtime` and ``attempt to divide `270_i32` by zero``.
- **Dividing by a zero rustc cannot see.** The program builds, then stops with `attempt to divide by zero` at the line of the division. Decimals give `inf` or `NaN` instead, which is no better: the answer is still wrong.
- **Leaving out the parentheses when wrapping.** `now + 5 % 24` works out `5 % 24` first, which is 5, and gives 27. Write `(now + 5) % 24`.
```

## Words from this lesson

- **integer**: a whole number, with no fraction, such as `17` or `-3`.
- **integer division**: dividing integers, which gives an integer and drops the fraction.
- **truncate**: to cut off the fraction of a number, toward zero.
- **remainder**: what is left over after dividing; `%` gives it.
- **modulo**: another name for the remainder operator `%`.
- **even** and **odd**: a whole number whose remainder by 2 is 0, or not 0.
- **panic**: what a Rust program does when it cannot go on: it stops and says why.
- **runtime**: the time while the program runs, as opposed to while it is compiled.
- **thread**: one line of work in a running program; a simple program has one, `main`.
- **infinity** (`inf`) and **NaN**: special `f64` values for results such as 1.0 / 0.0 and 0.0 / 0.0.
