---
id: constants
title: Values that never change
summary: "Some values are fixed facts: 60 minutes in an hour, a 21-day loan period. A constant, made with `const`, gives such a value a name in capital letters, always with its type, and the compiler works it out before the program ever runs."
minutes: 25
objectives:
  - Name a fixed value with `const`, with its type and an UPPER_SNAKE_CASE name
  - Replace a magic number with a constant, so that changing it takes one edit
  - Tell a constant from an immutable `let` variable
sources:
  - title: The Rust Programming Language, Declaring Constants
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html#declaring-constants
  - title: The Rust Reference, Constant items
    url: https://doc.rust-lang.org/reference/items/constant-items.html
  - title: Rust by Example, Constants
    url: https://doc.rust-lang.org/rust-by-example/custom_types/constants.html
  - title: Rust error codes, E0435
    url: https://doc.rust-lang.org/error_codes/E0435.html
resources:
  - title: The const keyword
    url: https://doc.rust-lang.org/std/keyword.const.html
    kind: reference
    note: The standard library's page on `const`, and the other things the keyword is used for later on.
  - title: The Rust Reference, Constant evaluation
    url: https://doc.rust-lang.org/reference/const_eval.html
    kind: reference
    note: Exactly which sums and operations the compiler can work out for a constant.
---

A train timetable program turns hours into minutes, again and again, with the number 60. A library program adds a
21-day loan period to every date. These numbers are facts that never change while the program runs, and a reader
who meets a bare `60` or `21` has to guess what it means. This lesson gives such values names.

## Magic numbers

A number written straight into the code, whose meaning you have to guess, is called a **magic number**:

```rust
fn main() {
    let hours = 2;
    let minutes = 35;
    println!("The trip takes {} minutes", hours * 60 + minutes);
}
```

You can probably tell that `60` is minutes per hour. But in a bigger program, is `60` minutes per hour, seconds per
minute, or the speed limit? And if the same number appears on ten lines and one day has to change, you must find
all ten and not miss one. A name fixes both problems.

## `const`: a name for a fixed value

A **constant** is a name for a value that never changes, for the whole time the program runs. You make one with the
keyword `const`:

```rust
const MINUTES_PER_HOUR: u32 = 60;
```

- `const` instead of `let`.
- The name is in **UPPER_SNAKE_CASE**: capital letters, with underscores between words. That is Rust's style for
  constants, so a reader can tell a constant from a variable at a glance.
- `: u32` is the type, and for a constant it is required. Rust does not infer a constant's type.
- `= 60;` is the value, as with `let`.

A constant can go outside `main`, at the top of the file, where every part of the program can use it. Make a project
and try it:

```sh runnable
mkdir -p ~/lab/variables-and-state
cd ~/lab/variables-and-state
cargo new fixed_values
cd fixed_values
```

```rust
const MINUTES_PER_HOUR: u32 = 60;

fn main() {
    let hours = 2;
    let minutes = 35;
    let trip_minutes = hours * MINUTES_PER_HOUR + minutes;
    println!("An hour has {MINUTES_PER_HOUR} minutes");
    println!("The trip takes {trip_minutes} minutes");
}
```

```console
$ cargo run
   Compiling fixed_values v0.1.0 (/home/learner/lab/variables-and-state/fixed_values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/fixed_values`
An hour has 60 minutes
The trip takes 155 minutes
```

- Line 1 makes the constant, before `main`.
- `hours * MINUTES_PER_HOUR + minutes` uses it like a variable: 2 times 60 is 120, plus 35 is 155. The
  multiplication happens before the addition, as in school maths; [[expressions-and-operators]] has the full rules.
- `{MINUTES_PER_HOUR}` prints a constant the same way `{trip_minutes}` prints a variable.

Now the line says what it means: hours times minutes per hour. If the program ever needed a different value, you
would change one line, the `const` line, and every use would follow.

## Constants made from other constants

The value of a constant can be a calculation, and can use constants made before it. The compiler works it out
once, when it builds the program:

```rust
const SECONDS_PER_MINUTE: u32 = 60;
const SECONDS_PER_HOUR: u32 = 60 * SECONDS_PER_MINUTE;
const SECONDS_PER_DAY: u32 = 24 * SECONDS_PER_HOUR;

fn main() {
    println!("An hour: {SECONDS_PER_HOUR} seconds");
    println!("A day: {SECONDS_PER_DAY} seconds");
}
```

```console
$ cargo run
   Compiling fixed_values v0.1.0 (/home/learner/lab/variables-and-state/fixed_values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/fixed_values`
An hour: 3600 seconds
A day: 86400 seconds
```

`24 * SECONDS_PER_HOUR` is easier to check than `86400`: anyone can see it is 24 hours. Let the compiler do the
sum.

## Worked out before the program runs

Two moments matter in a program's life. **Compile time** is when `cargo` turns your source code into a program.
**Run time** is when that program runs. A constant's value is worked out at compile time, so it can only use
values that are known then: numbers you wrote, and other constants. A variable's value is only known at run time,
so a constant cannot use one:

```rust
fn main() {
    let guests = 6;
    const CHAIRS: u32 = guests + 2;
    println!("Chairs: {CHAIRS}");
}
```

```console
$ cargo run
   Compiling fixed_values v0.1.0 (/home/learner/lab/variables-and-state/fixed_values)
error[E0435]: attempt to use a non-constant value in a constant
 --> src/main.rs:3:25
  |
3 |     const CHAIRS: u32 = guests + 2;
  |                         ^^^^^^ non-constant value
  |
help: consider using `let` instead of `const`
  |
3 -     const CHAIRS: u32 = guests + 2;
3 +     let CHAIRS: u32 = guests + 2;
  |

warning: unused variable: `guests`
 --> src/main.rs:2:9
  |
2 |     let guests = 6;
  |         ^^^^^^ help: if this is intentional, prefix it with an underscore: `_guests`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0435`.
warning: `fixed_values` (bin "fixed_values") generated 1 warning
error: could not compile `fixed_values` (bin "fixed_values") due to 1 previous error; 1 warning emitted
```

(This example also shows that a constant can be made inside `main`; it can then be used only there.) The help is
right: the number of chairs depends on the guests, so it is a variable, made with `let`. Name it `chairs`, though,
in small letters, or you get the snake_case warning from the lesson Giving a value a name. The extra warning
says `guests` is unused only because the line that uses it failed.

Because the compiler works constants out, it also checks them. A day does not fit in a `u16`, whose largest value is
65535, and the program does not build:

```rust
const SECONDS_PER_DAY: u16 = 24 * 60 * 60;

fn main() {
    println!("A day: {SECONDS_PER_DAY} seconds");
}
```

```console
$ cargo run
   Compiling fixed_values v0.1.0 (/home/learner/lab/variables-and-state/fixed_values)
error[E0080]: attempt to compute `1440_u16 * 60_u16`, which would overflow
 --> src/main.rs:1:30
  |
1 | const SECONDS_PER_DAY: u16 = 24 * 60 * 60;
  |                              ^^^^^^^^^^^^ evaluation of `SECONDS_PER_DAY` failed here

note: erroneous constant encountered
 --> src/main.rs:4:23
  |
4 |     println!("A day: {SECONDS_PER_DAY} seconds");
  |                       ^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0080`.
error: could not compile `fixed_values` (bin "fixed_values") due to 1 previous error
```

**Overflow** means a number too big for its type. The compiler got as far as 24 times 60, 1440, then found that
1440 times 60 would not fit. [[expressions-and-operators]] shows what happens when this happens at run time instead.
The fix is a bigger type, `u32`.

## A constant never changes

A constant is not a variable at all, so it can never be given a new value, not even with `mut`. Trying to change one
fails:

```rust
const LOAN_DAYS: u32 = 21;

fn main() {
    LOAN_DAYS = 28;
    println!("Loan period: {LOAN_DAYS} days");
}
```

```console
$ cargo run
   Compiling fixed_values v0.1.0 (/home/learner/lab/variables-and-state/fixed_values)
error[E0070]: invalid left-hand side of assignment
 --> src/main.rs:4:15
  |
4 |     LOAN_DAYS = 28;
  |     --------- ^
  |     |
  |     cannot assign to this expression

For more information about this error, try `rustc --explain E0070`.
error: could not compile `fixed_values` (bin "fixed_values") due to 1 previous error
```

E0070 is the same error as `balance + 25 = balance;` in the lesson on changing a value: the left of `=` must be a
variable, and a constant is a value with a name, not a box. To change the loan period, change the `const` line.

## A constant or a `let`?

| | `const` | `let` without `mut` |
| --- | --- | --- |
| Can it change? | never | no, but it can be shadowed |
| Type | must be written | worked out from the value |
| Value known | at compile time: numbers and other constants | at run time: may use variables |
| Where | anywhere, usually at the top of the file | inside a function, such as `main` |
| Name style | `UPPER_SNAKE_CASE` | `snake_case` |

Use a constant for a fact about the world the program lives in: minutes per hour, a loan period, a tax rate, the
number of seats in a train car. Use `let` for values the program works out as it runs.

## Check yourself

```rust
const SEATS_PER_CAR: u32 = 64;

fn main() {
    let cars = 3;
    let booked = 150;
    let seats = cars * SEATS_PER_CAR;
    let free = seats - booked;
    println!("{seats} seats, {free} free");
}
```

```quiz
id: predict-train-seats
question: What does the program above print?
options:
  - text: "`192 seats, 42 free`"
    correct: true
  - text: "`64 seats, 86 free`"
    why: "`seats` is 3 cars times 64 seats, not one car's."
  - text: "`192 seats, 150 free`"
    why: "`free` is the seats minus the 150 booked."
explain: "3 times 64 is 192, and 192 minus 150 is 42."
```

```rust
const LITRES_PER_CAN: u32 = 5;

fn main() {
    let cans = 3;
    let litres = cans * LITRES_PER_CAN;
    let litres = litres + LITRES_PER_CAN;
    println!("{litres}");
}
```

```quiz
id: predict-paint-cans
question: What does the program above print?
options:
  - text: "`20`"
    correct: true
  - text: "`15`"
    why: "The second `let litres` shadows the first, adding one more can's 5 litres."
  - text: "`10`"
    why: "The first `litres` is 3 times 5, which is 15, before the 5 is added."
  - text: It does not build, because a constant is used twice
    why: A constant can be used as often as you like. It is never changed, only read.
explain: "15, then a new `litres` of 15 + 5, which is 20."
```

```quiz
id: const-needs-type
question: "`const MINUTES_PER_HOUR = 60;` What does the compiler say?"
options:
  - text: "``error: missing type for `const` item``, with a help that adds a type"
    correct: true
  - text: Nothing; it infers `i32`, as `let` would
    why: "`let` infers types, `const` never does. The type must be written: `const MINUTES_PER_HOUR: u32 = 60;`."
  - text: A warning that the name should be in small letters
    why: "Capital letters are the right style for a constant. Small letters would get a warning."
explain: "A constant always has its type written: `const NAME: TYPE = value;`."
```

```quiz
id: const-from-variable
question: "Inside `main`, `let guests = 6;` and then `const CHAIRS: u32 = guests + 2;`. Why does this not build?"
options:
  - text: A constant is worked out at compile time, and a variable's value is only known at run time
    correct: true
  - text: A constant cannot be made inside `main`
    why: It can, and is then used only inside `main`. The problem is the variable in its value.
  - text: "`+` is not allowed in a constant"
    why: "Sums of numbers and constants are fine, like `60 * SECONDS_PER_MINUTE`."
explain: "Error E0435, \"attempt to use a non-constant value in a constant\". The help suggests `let`."
```

```quiz
id: const-or-let
question: Which of these should be constants?
options:
  - text: The number of days in a week
    correct: true
  - text: A shop's sales tax rate, written into the program
    correct: true
  - text: The total of one customer's shopping basket
    why: Each basket has its own total, worked out while the program runs. That is a variable.
  - text: The number of steps walked so far today
    why: It changes as the day goes on, so it is a `mut` variable.
explain: A constant is a fixed fact the program is built with; a variable is something the program works out or counts.
```

## Practice

```task
id: fix-loan-period
title: A proper constant
goal: |
  `~/lab/variables-and-state/loan_period` works out when a library book is due back, but its constant does not build. Fix the constant: give it a type and Rust's name style for constants, and change the line that uses it to match, so that it prints, with no warnings:

  ```text
  Borrowed on day 3 of the month
  Due back on day 24
  ```
hints:
  - "The first error asks for a type. A loan period is a whole number of days that is never negative."
  - "Once it builds, the warning gives the constant's name in capital letters. Use that name on both lines."
folder: /home/learner/lab/variables-and-state/loan_period
setup: |
  @include shared/constants.sh
checks:
  - name: The program prints the due date
    run: sy-run /home/learner/lab/variables-and-state/loan_period
    expect: |-
      Borrowed on day 3 of the month
      Due back on day 24
  - name: src/main.rs has one constant, with an UPPER_SNAKE_CASE name and a type
    run: grep -c -E '^const [A-Z][A-Z0-9_]*:' /home/learner/lab/variables-and-state/loan_period/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/loan_period
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/loan_period
  cat > src/main.rs <<'RS'
  const LOAN_DAYS: u32 = 21;

  fn main() {
      let borrowed_on = 3;
      let due_on = borrowed_on + LOAN_DAYS;
      println!("Borrowed on day {borrowed_on} of the month");
      println!("Due back on day {due_on}");
  }
  RS
  cargo run
```

```task
id: no-magic-numbers
title: Raise the fee in one place
goal: |
  `~/lab/variables-and-state/late_fees` writes the library's late fee, 25 cents a day, on three lines. The library is raising it to 30. Put the fee in one constant at the top of the file (`FEE_PER_DAY`, say), set it to 30, and use it on all three lines, so that no `25` or `30` is left outside the `const` line. It should then print, with no warnings:

  ```text
  Late fee: 30 cents a day
  First book: 90 cents
  Second book: 150 cents
  ```
hints:
  - "`const FEE_PER_DAY: u32 = 30;` goes above `fn main() {`."
  - "In the first `println!`, write `{FEE_PER_DAY}` where the number was. In the other two, multiply by `FEE_PER_DAY` instead of 25."
folder: /home/learner/lab/variables-and-state/late_fees
setup: |
  @include shared/constants.sh
checks:
  - name: The program prints the new fees
    run: sy-run /home/learner/lab/variables-and-state/late_fees
    expect: |-
      Late fee: 30 cents a day
      First book: 90 cents
      Second book: 150 cents
  - name: src/main.rs sets the fee in one const line, and nowhere else
    run: |
      grep -c -E '^const [A-Z][A-Z0-9_]*: [a-z0-9]+ = 30;' /home/learner/lab/variables-and-state/late_fees/src/main.rs
      grep -v '^const' /home/learner/lab/variables-and-state/late_fees/src/main.rs | grep -c -w -E '25|30'
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/late_fees
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/late_fees
  cat > src/main.rs <<'RS'
  const FEE_PER_DAY: u32 = 30;

  fn main() {
      let first_book_days_late = 3;
      let second_book_days_late = 5;
      println!("Late fee: {FEE_PER_DAY} cents a day");
      println!("First book: {} cents", first_book_days_late * FEE_PER_DAY);
      println!("Second book: {} cents", second_book_days_late * FEE_PER_DAY);
  }
  RS
  cargo run
```

## Mistakes to watch for

```mistakes
- **No type on a constant.** `const MINUTES_PER_HOUR = 60;` is ``error: missing type for `const` item``, with ``help: provide a type for the constant: `: i32` ``. Write the type yourself, and pick the one that fits, such as `u32` for a count.
- **A constant in small letters.** `const minutes_per_hour: u32 = 60;` builds, with ``warning: constant `minutes_per_hour` should have an upper case name``. Rename it `MINUTES_PER_HOUR`, everywhere it is used.
- **`const mut`.** `const mut MINUTES_PER_HOUR: u32 = 60;` is `error: const globals cannot be mutable`. A constant never changes. The help suggests a `static`, something else that [the Rust course](#/learn/rust/common-concepts/variables-and-mutability) covers; if the value must change, it is a `let mut` variable.
- **A variable in a constant's value.** `const CHAIRS: u32 = guests + 2;` is `error[E0435]: attempt to use a non-constant value in a constant`. A value that depends on a variable is a variable too: `let chairs = guests + 2;`.
- **Changing a constant.** `LOAN_DAYS = 28;` is `error[E0070]: invalid left-hand side of assignment`. Change the `const` line instead.
- **A constant too big for its type.** `const SECONDS_PER_DAY: u16 = 24 * 60 * 60;` is ``error[E0080]: attempt to compute `1440_u16 * 60_u16`, which would overflow``. Pick a type with room for the value, such as `u32`.
```

## Words from this lesson

- **constant**: a name for a value that never changes while the program runs, made with `const`.
- **`const`**: the keyword that makes a constant: `const NAME: TYPE = value;`.
- **magic number**: a number written straight into the code, whose meaning a reader has to guess.
- **UPPER_SNAKE_CASE**: capital letters with underscores between words, the style for constant names.
- **compile time**: when the compiler turns the source code into a program; constants are worked out then.
- **run time**: when the program runs; variables get their values then.
- **overflow**: a number too big (or too small) for its type.
