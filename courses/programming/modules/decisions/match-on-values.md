---
id: match-on-values
title: Matching values
summary: "When a decision compares one value against a list of possibilities, `match` says it more clearly than a long `else if` chain. Each arm has a pattern, such as a number, several numbers joined with `|`, a range, or `_` for anything else, and the compiler checks that every possible value has an arm."
minutes: 30
objectives:
  - Choose between blocks by a value with `match` and its arms
  - Write patterns with single values, `|`, ranges with `..=`, and the catch-all `_`
  - Read error E0004 and cover every possible value
  - Say which arm runs when patterns overlap, and why the order of arms matters
sources:
  - title: The Rust Programming Language, The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
  - title: The Rust Reference, match expressions
    url: https://doc.rust-lang.org/reference/expressions/match-expr.html
  - title: The Rust Reference, Range patterns
    url: https://doc.rust-lang.org/reference/patterns.html#range-patterns
resources:
  - title: Rust by Example, match
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match.html
    kind: guide
    note: "A `match` with single values, `|`, ranges and `_`, to edit and run in the browser."
  - title: Error code E0004
    url: https://doc.rust-lang.org/error_codes/E0004.html
    kind: reference
    note: The long explanation of "non-exhaustive patterns", the error a `match` with a missing value gives.
---

## One value, many possible answers

A calendar program turns day numbers into names: 1 is Monday, 2 is Tuesday, and so on. With what you
know, that is a chain: `if day == 1`, `else if day == 2`, `else if day == 3`, seven times over, with
`day ==` written again on every line. The question is always the same, "which of these is it?", and only
the value changes. Most languages have a special tool for that question. Rust's is `match`, and it does
something extra that `else if` cannot: it checks that you have not forgotten any value.

## The idea: one value against a list of patterns

`match` takes one value and a list of **arms**. Each arm starts with a **pattern**, a description of
the values it fits, then `=>`, then the code to run. Rust tries the patterns from the top, and runs the
code of the first one that fits:

```text
     day is 3
        |
        v
   fits 1 ?            no
   fits 2 ?            no
   fits 3 ?            yes  -->  println!("Wednesday")    (the rest are not tried)
   fits 4 ?
   fits 5 ?
   fits 6 or 7 ?
   fits anything ?
```

It is the same ladder as an `else if` chain, written so that each rung shows only what is different
about it.

## `match` in Rust

Make this lesson's project:

```console runnable
$ cd ~/lab/decisions
$ cargo new matching
    Creating binary (application) `matching` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd matching
```

Put this in `src/main.rs`:

```rust
fn main() {
    let day = 3;

    match day {
        1 => println!("Monday"),
        2 => println!("Tuesday"),
        3 => println!("Wednesday"),
        4 => println!("Thursday"),
        5 => println!("Friday"),
        6 | 7 => println!("Weekend!"),
        _ => println!("There is no day {day}."),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/matching`
Wednesday
```

- `match day { ... }` says which value to look at. The arms go inside the curly brackets.
- `3 => println!("Wednesday"),` is one arm: the pattern `3`, the arrow `=>` (an equals sign and a
  greater-than sign, often called a fat arrow), the code, and a comma to end the arm.
- `6 | 7` is an **or-pattern**: `|` between patterns means "this one or that one", so Saturday and Sunday
  share an arm.
- `_` is the **wildcard**: a pattern that fits any value. It is the `match` version of a final `else`, and
  it goes last.

Change `3` to `7`, then to `9`, and run each:

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
Weekend!
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
There is no day 9.
```

## Every value needs an arm

Delete the `_` arm and build again:

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
error[E0004]: non-exhaustive patterns: `i32::MIN..=0_i32` and `8_i32..=i32::MAX` not covered
  --> src/main.rs:4:11
   |
 4 |     match day {
   |           ^^^ patterns `i32::MIN..=0_i32` and `8_i32..=i32::MAX` not covered
   |
   = note: the matched value is of type `i32`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern, a match arm with multiple or-patterns as shown, or multiple match arms
   |
10 ~         6 | 7 => println!("Weekend!"),
11 ~         i32::MIN..=0_i32 | 8_i32..=i32::MAX => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `matching` (bin "matching") due to 1 previous error
```

A `match` must be **exhaustive**: it must have an arm for every value its type can hold. `day` is an
`i32`, which can be anything from about minus two billion to about two billion, and the arms only cover 1
to 7. The error names the missing values exactly:

- `i32::MIN..=0_i32` is every `i32` from the smallest one, `i32::MIN`, up to 0. The `_i32` on the end only
  says the 0 is an `i32`.
- `8_i32..=i32::MAX` is every `i32` from 8 up to the largest one, `i32::MAX`.
- The `help:` shows one arm that would cover them both. `todo!()` in it stands in for code you have not
  written yet; in a real program you would put your own message there, or just use `_`.

Most languages' versions of `match` (often called `switch`) quietly do nothing when no case fits. Rust
refuses to build instead, so a value you forgot about cannot slip through unnoticed.

## Ranges

A pattern can also be a **range**: `21..=80` fits every whole number from 21 to 80, both included. A
phone's battery level is a good use for it. It is a whole number from 0 to 100, so it fits in a `u8`, a
type from [[values-and-types]] that holds 0 to 255. Replace `src/main.rs` with this and run it:

```rust
fn main() {
    let battery: u8 = 64;

    match battery {
        0..=20 => println!("{battery}%: plug in the charger"),
        21..=80 => println!("{battery}%: fine for today"),
        81..=100 => println!("{battery}%: nearly full"),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
error[E0004]: non-exhaustive patterns: `101_u8..=u8::MAX` not covered
 --> src/main.rs:4:11
  |
4 |     match battery {
  |           ^^^^^^^ pattern `101_u8..=u8::MAX` not covered
  |
  = note: the matched value is of type `u8`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
  |
7 ~         81..=100 => println!("{battery}%: nearly full"),
8 ~         101_u8..=u8::MAX => todo!(),
  |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `matching` (bin "matching") due to 1 previous error
```

This time only one stretch is missing, because the compiler knows a `u8` is never below 0: it is 101 to
`u8::MAX`, which is 255. You know a battery never shows 101%, but the type allows it, so the `match`
must say what to do. Add an arm for it:

```rust
fn main() {
    let battery: u8 = 64;

    match battery {
        0..=20 => println!("{battery}%: plug in the charger"),
        21..=80 => println!("{battery}%: fine for today"),
        81..=100 => println!("{battery}%: nearly full"),
        101..=255 => println!("{battery} is not a percentage"),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
64%: fine for today
```

Now every `u8` has an arm, with no `_` needed. With ranges, write `..=`, with the equals sign, so the end
is included. (`1..5`, without it, stops before 5. It is easy to misread, so this course always uses `..=`
in patterns.)

The numbers in a range pattern must be fixed when the program is compiled. A variable will not do, but a
constant from [[variables-and-state]] will. Replace the program with this one:

```rust
const LIMIT: i32 = 50;

fn main() {
    let speed = 70;

    match speed {
        0..=LIMIT => println!("{speed} km/h: fine."),
        _ => println!("{speed} km/h: too fast!"),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
70 km/h: too fast!
```

## The first arm that fits wins

Patterns may overlap, and then the order decides, as in an `else if` chain. Put `_` first and nothing
after it can ever run. Rust warns you. Try it with this program:

```rust
fn main() {
    let day = 3;

    match day {
        _ => println!("Some day"),
        6 | 7 => println!("Weekend!"),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
warning: unreachable pattern
 --> src/main.rs:6:9
  |
5 |         _ => println!("Some day"),
  |         - matches any value
6 |         6 | 7 => println!("Weekend!"),
  |         ^^^^^ no value can reach this
  |
  = note: `#[warn(unreachable_patterns)]` (part of `#[warn(unused)]`) on by default

warning: `matching` (bin "matching") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
Some day
```

The program still builds and runs, but the warning points at the arm that can never run. An arm is
**unreachable** when no value can ever get to it, because the arms above it already catch every value it
would fit.

Overlap is also useful on purpose. Characters, the `char` values from [[values-and-types]], can be
matched too, and a range of them like `'a'..='z'` follows the alphabet. Replace the program with this one:

```rust
fn main() {
    let letter = 'e';

    match letter {
        'a' | 'e' | 'i' | 'o' | 'u' => println!("{letter} is a vowel"),
        'a'..='z' => println!("{letter} is a consonant"),
        _ => println!("{letter} is not a small letter"),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
e is a vowel
```

`'e'` fits both the first and the second arm, and the first wins, so the second arm only ever sees
consonants. With `'k'` the program prints `k is a consonant`, and with `'K'`, a capital, it prints
`K is not a small letter`: to the computer, capitals come before all the small letters, so they are not in
`'a'..='z'`. [[how-computers-store-data]] shows why: every character is stored as a number.

## Bigger arms, and a name for "anything else"

An arm's code can be a whole block in curly brackets, for more than one line; a block arm needs no comma
after its `}`. And instead of `_`, the last arm can use a name: it fits any value too, and gives that
value the name inside the arm. Replace the program with this one:

```rust
fn main() {
    let lift_button = 3;

    match lift_button {
        0 => {
            println!("Going down to the ground floor.");
            println!("Mind the doors.");
        }
        1..=5 => println!("Going up to floor {lift_button}."),
        other => println!("There is no button {other}."),
    }
}
```

```console runnable
$ cargo run
   Compiling matching v0.1.0 (/home/learner/lab/decisions/matching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/matching`
Going up to floor 3.
```

With `lift_button` at 0 it prints both lines of the first arm, and at 9 it prints
`There is no button 9.`.

## `match` or `if`?

Use `match` when you compare **one value** against fixed values and ranges: a day number, a month, a
grade letter, a menu choice. Use `if` when the question is anything else: it involves two variables
(`price <= balance`), or `&&` and `||` across different things. Both are fine for a few ranges; `match`
reads better as they grow, and it checks you covered everything. In [[enums-and-options]] you will see
`match` do much more, on values that are one of several kinds.

## Check yourself

````quiz
id: floor-zero
question: |
  What does this program print?

  ```rust
  fn main() {
      let floor = 0;

      match floor {
          0 => println!("Ground floor: shop"),
          1..=3 => println!("Floor {floor}: offices"),
          4 | 5 => println!("Floor {floor}: restaurant"),
          _ => println!("There is no floor {floor}."),
      }
  }
  ```
options:
  - text: "`Ground floor: shop`"
    correct: true
  - text: "`Floor 0: offices`"
    why: "`1..=3` starts at 1, so it does not fit 0."
  - text: "`There is no floor 0.`"
    why: "The first arm, `0`, fits, so the `_` arm is never tried."
explain: Rust tries the arms from the top and runs the first one whose pattern fits.
````

````quiz
id: floor-four
question: "In the same program, `let floor = 4;`. What does it print?"
options:
  - text: "`Floor 4: restaurant`"
    correct: true
  - text: "`Floor 4: offices`"
    why: "`1..=3` ends at 3."
  - text: "`There is no floor 4.`"
    why: "`4 | 5` fits 4, and it comes before `_`."
explain: "`|` joins patterns: `4 | 5` fits 4 and fits 5."
````

````quiz
id: overlapping-ranges
question: |
  What does this program print?

  ```rust
  fn main() {
      let parcel_kg = 7;

      match parcel_kg {
          0..=10 => println!("small"),
          5..=20 => println!("medium"),
          _ => println!("large"),
      }
  }
  ```
options:
  - text: "`small`"
    correct: true
  - text: "`medium`"
    why: "7 fits `5..=20`, but it fits `0..=10` first."
  - text: "`small`, then `medium`"
    why: A `match` runs one arm only, the first that fits.
  - text: It does not build, because the ranges overlap
    why: Overlapping arms are allowed. The first one that fits wins.
explain: The ranges overlap from 5 to 10, and for those values the first arm always wins.
````

```quiz
id: missing-wildcard
question: "`let month = 4;` and a `match month` with arms for 1 to 12 and no `_`. What happens when you build it?"
options:
  - text: "Error E0004, non-exhaustive patterns: the values below 1 and above 12 are not covered"
    correct: true
  - text: It builds, and does nothing for a month like 13
    why: "That is what a `switch` does in some languages. Rust requires an arm for every value of the type."
  - text: It builds, because `month` is 4 and 4 has an arm
    why: The compiler checks every value the type can hold, not just the one in the program today.
explain: "`month` is an `i32`, so the arms must cover every `i32`. Add `_ => ...` for the rest."
```

```quiz
id: wildcard-first
question: "`match day { _ => println!(\"Some day\"), 6 | 7 => println!(\"Weekend!\"), }` with `day` set to 7. What happens?"
options:
  - text: "It prints `Some day`, and the compiler warns that the `6 | 7` arm is unreachable"
    correct: true
  - text: "It prints `Weekend!`, because it is the more exact pattern"
    why: Rust does not look for the best fit, only the first one, and `_` fits everything.
  - text: It does not build
    why: An unreachable arm is a warning, not an error.
explain: "`_` goes last, because every arm after it is unreachable."
```

````mistakes Mistakes beginners make here
- **No arm for some values.** The compiler names the values you missed:
  ```text
  error[E0004]: non-exhaustive patterns: `i32::MIN..=0_i32` and `8_i32..=i32::MAX` not covered
  ```
  Add a `_` arm, or arms for exactly the values it lists.
- **`=` instead of `=>`.**
  ```text
  error: expected one of `...`, `..=`, `..`, `=>`, `if`, or `|`, found `=`
  help: use a fat arrow to start a match arm
  ```
- **A missing comma between arms.**
  ```text
  error: expected `,` following `match` arm
  help: missing a comma here to end this `match` arm
  ```
  Only an arm whose code is a `{ ... }` block may leave it out.
- **`_` before other arms.** `warning: unreachable pattern`, with `no value can reach this` under the arm
  that can never run. Put `_` last.
- **A variable in a range pattern.** `0..=limit` with `let limit = 50;` gives
  ```text
  error[E0080]: runtime values cannot be referenced in patterns
  ```
  A pattern's numbers must be known when the program is compiled. Use a `const`, or an `if` with `<=`.
- **Ranges that touch.** `0..=5` and then `5..=20` both include 5, and Rust warns
  `multiple patterns overlap on their endpoints`. Start the next range one higher, `6..=20`.
````

## Practice

The checks change the number in the `let` line to try values in every arm, so keep that line.

```task
id: finish-month-days
title: How many days in each month
goal: |
  `~/lab/decisions/month_days` should say how many days each month has (in a year that is not a leap year), but it only has arms for the first three months and does not build. Finish its `match` so that months 1, 3, 5, 7, 8, 10 and 12 print `month 1 has 31 days` with their own number, months 4, 6, 9 and 11 print `month 4 has 30 days` with theirs, month 2 prints `month 2 has 28 days`, and any other number prints `there is no month 13` with that number. For the 4 in the program, that is `month 4 has 30 days`. Keep the line `let month = 4;` and leave no warnings.
hints:
  - "Months with the same number of days can share an arm with `|`: `1 | 3 | 5 | 7 | 8 | 10 | 12 => ...`."
  - "Inside the arm, print the month with `{month}`, since one arm now stands for several months."
  - "The last arm, `_`, covers 0, 13 and every other number."
folder: /home/learner/lab/decisions/month_days
setup: |
  @include shared/match-on-values.sh
checks:
  - name: Month 4 has 30 days
    run: sy-run /home/learner/lab/decisions/month_days
    expect: month 4 has 30 days
  - name: Every month has the right number of days, and other numbers are not months
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/month_days month=1 month=2 month=3 month=4 month=5 month=6 month=7 month=8 month=9 month=10 month=11 month=12 month=0 month=13
    expect: |-
      when month is 1: month 1 has 31 days
      when month is 2: month 2 has 28 days
      when month is 3: month 3 has 31 days
      when month is 4: month 4 has 30 days
      when month is 5: month 5 has 31 days
      when month is 6: month 6 has 30 days
      when month is 7: month 7 has 31 days
      when month is 8: month 8 has 31 days
      when month is 9: month 9 has 30 days
      when month is 10: month 10 has 31 days
      when month is 11: month 11 has 30 days
      when month is 12: month 12 has 31 days
      when month is 0: there is no month 0
      when month is 13: there is no month 13
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/month_days
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/month_days
  cat > src/main.rs <<'RS'
  fn main() {
      let month = 4;

      match month {
          1 | 3 | 5 | 7 | 8 | 10 | 12 => println!("month {month} has 31 days"),
          4 | 6 | 9 | 11 => println!("month {month} has 30 days"),
          2 => println!("month {month} has 28 days"),
          _ => println!("there is no month {month}"),
      }
  }
  RS
  cargo run
```

```task
id: battery-match
title: The battery icon as a match
goal: |
  `~/lab/decisions/battery_icon` picks a battery message with a chain of `if` and `else if`. Rewrite it with one `match` on `battery` and range patterns, and no `if` at all, so that it prints the same message as now for every level: 0 to 10 `empty, charge now`, 11 to 50 `low`, 51 to 99 `good`, 100 `full`, and anything over 100 `not a percentage`, each in the program's own words. Keep the line `let battery: u8 = 64;` and leave no warnings.
hints:
  - "Each `<=` in the chain is the top of a range, and the bottom is one more than the range before it: `0..=10`, `11..=50`, and so on."
  - "`battery` is a `u8`, so the last arm can be `101..=255` or `_`."
folder: /home/learner/lab/decisions/battery_icon
setup: |
  @include shared/match-on-values.sh
checks:
  - name: 64% is good
    run: sy-run /home/learner/lab/decisions/battery_icon
    expect: "64%: good"
  - name: Every level gets the same message as before
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/battery_icon battery=0 battery=10 battery=11 battery=50 battery=51 battery=99 battery=100 battery=101 battery=255
    expect: |-
      when battery is 0: 0%: empty, charge now
      when battery is 10: 10%: empty, charge now
      when battery is 11: 11%: low
      when battery is 50: 50%: low
      when battery is 51: 51%: good
      when battery is 99: 99%: good
      when battery is 100: 100%: full
      when battery is 101: 101 is not a percentage
      when battery is 255: 255 is not a percentage
  - name: The number of lines with match, then with if
    run: |
      grep -c -w match /home/learner/lab/decisions/battery_icon/src/main.rs
      grep -c -w if /home/learner/lab/decisions/battery_icon/src/main.rs
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/battery_icon
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/battery_icon
  cat > src/main.rs <<'RS'
  fn main() {
      let battery: u8 = 64;

      match battery {
          0..=10 => println!("{battery}%: empty, charge now"),
          11..=50 => println!("{battery}%: low"),
          51..=99 => println!("{battery}%: good"),
          100 => println!("{battery}%: full"),
          101..=255 => println!("{battery} is not a percentage"),
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **`match`**: compares one value against a list of patterns and runs the code of the first one that fits.
- **arm**: one line of a `match`: a pattern, `=>`, and the code to run.
- **pattern**: a description of the values an arm fits, such as `3`, `6 | 7`, `21..=80` or `_`.
- **or-pattern**: patterns joined by `|`; it fits a value that fits any of them.
- **range pattern**: `a..=b`, every value from `a` to `b`, both included.
- **wildcard**: `_`, a pattern that fits any value; it goes last.
- **exhaustive**: covering every value the type can hold; a `match` must be.
- **unreachable**: an arm no value can get to, because the arms above it catch everything it would fit.
