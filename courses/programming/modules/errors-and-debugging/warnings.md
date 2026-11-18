---
id: warnings
title: Warnings
summary: "A warning is the compiler saying that your program builds, but something in it looks like a mistake. This lesson reads the warnings beginners see most, shows two that were real bugs, and fixes each one at its cause instead of hiding it."
minutes: 30
objectives:
  - Tell a warning from an error, and read a warning's parts, including the lint it names
  - Say what the common warnings usually mean about a program
  - Fix a warning by fixing its cause, and mark a name that is unused on purpose with `_`
sources:
  - title: The rustc book, Lints
    url: https://doc.rust-lang.org/rustc/lints/index.html
  - title: The rustc book, Warn-by-default lints
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html
resources:
  - title: The rustc book, Lint levels
    url: https://doc.rust-lang.org/rustc/lints/levels.html
    kind: reference
    note: "How a lint can be set to allow, warn or deny, and why code you read may contain `#[allow(...)]`."
  - title: Clippy
    url: https://doc.rust-lang.org/clippy/
    kind: tool
    note: Hundreds of extra lints on top of rustc's; the course uses it in the module on organizing code.
---

## The program ran, so why care?

A shop's sale takes a quarter off every price. The program for it builds and runs, but before its output Cargo prints a few lines marked `warning`:

```rust
fn main() {
    let price = 80;
    let discounted = price - price / 4;
    println!("you pay {}", price);
}
```

```console
$ cargo run
   Compiling sale v0.1.0 (/home/learner/lab/errors-and-debugging/sale)
warning: unused variable: `discounted`
 --> src/main.rs:3:9
  |
3 |     let discounted = price - price / 4;
  |         ^^^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_discounted`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `sale` (bin "sale") generated 1 warning (run `cargo fix --bin "sale" -p sale` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
     Running `target/debug/sale`
you pay 80
```

The customer pays 80, the full price. The program computed the sale price and then printed the wrong variable, and the warning said so before the program even ran: `discounted` is made and never used. A **warning** is a message from the compiler about code that builds but probably is not what you meant. An error stops the build; a warning lets it go on, and the program runs with the mistake in it.

| | Error | Warning |
| --- | --- | --- |
| First word | `error` | `warning` |
| Is a program made? | no | yes |
| What it means | this cannot work | this works, but looks wrong |

Print the variable that holds the answer, and both the warning and the bug are gone:

```rust
fn main() {
    let price = 80;
    let discounted = price - price / 4;
    println!("you pay {}", discounted);
}
```

```console
$ cargo run
   Compiling sale v0.1.0 (/home/learner/lab/errors-and-debugging/sale)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/sale`
you pay 60
```

## The parts of a warning

A warning has the same parts as an error, which the last lesson took apart: a message, a location, your code with a label, and often a help. Two lines are new:

- **`` = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default ``**. Each kind of warning comes from a **lint**, a rule the compiler checks your code against. The rustc book puts it this way: "The Rust compiler contains a number of lints, and when it compiles your code, it will also run the lints." This note names the lint that fired, `unused_variables`, and says it is one of the lints that are **on by default**, checked unless someone switches it off. `unused_variables` is part of a bigger group of lints, `unused`.
- **`generated 1 warning (run cargo fix ...)`**: Cargo's count of the warnings in the package. `cargo fix` would apply the help lines for you. Read them yourself first: in the sale program, the help would rename `discounted` to `_discounted`, and the warning would go, with the customer still paying 80.

## The warnings you will see most

This bus program has seven warnings. It builds, and every warning points at something:

```rust
const LAST_BUS: u32 = 23;

fn minutesLeft(hour: u32) -> u32 {
    (LAST_BUS - hour) * 60
}

fn platform(hour: u32) -> u32 {
    if hour >= 0 {
        return 1;
    }
    println!("never printed");
    2
}

fn main() {
    let mut hour = 20;
    let mut fare = 3;
    fare = 4;
    println!("{} minutes until the last bus", minutesLeft(hour));
    while true {
        println!("waiting");
        break;
    }
}
```

```console
$ cargo build
   Compiling bus v0.1.0 (/home/learner/lab/errors-and-debugging/bus)
warning: denote infinite loops with `loop { ... }`
  --> src/main.rs:20:5
   |
20 |     while true {
   |     ^^^^^^^^^^ help: use `loop`
   |
   = note: `#[warn(while_true)]` on by default

warning: variable does not need to be mutable
  --> src/main.rs:16:9
   |
16 |     let mut hour = 20;
   |         ----^^^^
   |         |
   |         help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: variable `fare` is assigned to, but never used
  --> src/main.rs:17:9
   |
17 |     let mut fare = 3;
   |         ^^^^^^^^
   |
   = note: consider using `_fare` instead
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `fare` is never read
  --> src/main.rs:18:5
   |
18 |     fare = 4;
   |     ^^^^^^^^
   |
   = help: maybe it is overwritten before being read?
   = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: function `platform` is never used
 --> src/main.rs:7:4
  |
7 | fn platform(hour: u32) -> u32 {
  |    ^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: function `minutesLeft` should have a snake case name
 --> src/main.rs:3:4
  |
3 | fn minutesLeft(hour: u32) -> u32 {
  |    ^^^^^^^^^^^ help: convert the identifier to snake case: `minutes_left`
  |
  = note: `#[warn(non_snake_case)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: comparison is useless due to type limits
 --> src/main.rs:8:8
  |
8 |     if hour >= 0 {
  |        ^^^^^^^^^
  |
  = note: `#[warn(unused_comparisons)]` on by default

warning: `bus` (bin "bus") generated 7 warnings (run `cargo fix --bin "bus" -p bus` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
```

`cargo build` compiles the program without running it, which is all you need to see warnings. What each one usually means, and how to fix it:

| rustc says | It usually means | Fix it by |
| --- | --- | --- |
| `unused variable` | a value was computed and then forgotten, or a name was misspelled where it is used | using it, or deleting the line |
| `variable does not need to be mutable` | nothing changes the variable, or a line that should change it is missing | removing `mut`, or writing the missing change |
| `value assigned to ... is never read` | a value is replaced before anything looks at it | deleting the first value, or using it before it is replaced |
| `function ... is never used` | **dead code**: code that nothing runs, often a function you forgot to call | calling it where it was meant to be used, or deleting it |
| `should have a snake case name` | the name breaks Rust's style; **snake case** is lowercase words joined by `_`, like `minutes_left` | renaming it, in its definition and at every use |
| `comparison is useless due to type limits` | the comparison always gives the same answer: a `u32` is never below 0 | using a type that can hold what you are testing, or removing the test |
| `denote infinite loops with loop` | a `while true`, which is what `loop` is for | writing `loop` |

The `-` and `^` labels work as in errors. Under `let mut hour` the `^^^^` marks `hour`, and the `----` marks the `mut` that the help says to remove.

## Two warnings that were bugs

A useless comparison is never harmless, because it means a test in your program cannot do its job. This function is meant to say whether a temperature is below freezing:

```rust
fn is_freezing(celsius: u32) -> bool {
    celsius < 0
}

fn main() {
    println!("5 degrees: freezing? {}", is_freezing(5));
}
```

```console
$ cargo run
   Compiling ice v0.1.0 (/home/learner/lab/errors-and-debugging/ice)
warning: comparison is useless due to type limits
 --> src/main.rs:2:5
  |
2 |     celsius < 0
  |     ^^^^^^^^^^^
  |
  = note: `#[warn(unused_comparisons)]` on by default

warning: `ice` (bin "ice") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/ice`
5 degrees: freezing? false
```

The answer for 5 degrees is right, but it is right by accident: a `u32` has no negative numbers, as [[values-and-types]] showed, so `celsius < 0` is false for every possible `celsius`. The fix is the type, `i32`, which can hold a temperature of -3.

The second is a loop that cannot end:

```rust
fn main() {
    let mut pages = 0;
    loop {
        pages = pages + 50;
        if pages == 200 {
            println!("finished the book");
        }
    }
    println!("read {} pages", pages);
}
```

```console
$ cargo build
   Compiling reading v0.1.0 (/home/learner/lab/errors-and-debugging/reading)
warning: unreachable statement
 --> src/main.rs:9:5
  |
3 | /     loop {
4 | |         pages = pages + 50;
5 | |         if pages == 200 {
6 | |             println!("finished the book");
7 | |         }
8 | |     }
  | |_____- any code following this expression is unreachable
9 |       println!("read {} pages", pages);
  |       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unreachable statement
  |
  = note: `#[warn(unreachable_code)]` (part of `#[warn(unused)]`) on by default

warning: `reading` (bin "reading") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
```

**Unreachable** code is code no path through the program can get to. The label on the left is a long bracket, `/`, `|` and `|_____`, around lines 3 to 8: the whole `loop`, which has no `break`, so nothing after it can run. This is the runaway loop from [[repetition]], found before you ran it. Add `break;` after the `println!` inside the `if`, and the program prints `finished the book` and then `read 200 pages`.

## Unused on purpose

Sometimes a name really is not needed. A loop that repeats something three times does not care which turn it is on:

```rust
fn main() {
    for lap in 1..=3 {
        println!("one more lap");
    }
}
```

```console
$ cargo run
   Compiling laps v0.1.0 (/home/learner/lab/errors-and-debugging/laps)
warning: unused variable: `lap`
 --> src/main.rs:2:9
  |
2 |     for lap in 1..=3 {
  |         ^^^ help: if this is intentional, prefix it with an underscore: `_lap`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `laps` (bin "laps") generated 1 warning (run `cargo fix --bin "laps" -p laps` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/laps`
one more lap
one more lap
one more lap
```

Here the help is the right fix. A name that starts with `_` tells rustc, and anyone reading, that it is unused on purpose; `_` alone means "no name at all". With `for _ in 1..=3`, the program builds with no warning:

```console
$ cargo run
   Compiling laps v0.1.0 (/home/learner/lab/errors-and-debugging/laps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/laps`
one more lap
one more lap
one more lap
```

Use `_` only after you have asked whether the name should have been used. In the sale program it should have been.

## Warnings do not go away by themselves

Run the sale program a second time without changing it, and Cargo does not compile it again, but it still shows the warning:

```console
$ cargo run
warning: unused variable: `discounted`
 --> src/main.rs:3:9
  |
3 |     let discounted = price - price / 4;
  |         ^^^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_discounted`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `sale` (bin "sale") generated 1 warning (run `cargo fix --bin "sale" -p sale` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/sale`
you pay 80
```

Cargo keeps the warnings it got and prints them on every run until the code changes. A program with no warnings is easy to keep that way: a new warning stands out at once, and it is usually about the line you just wrote. Programmers who leave twenty old warnings in place stop seeing the twenty-first.

You may see code with lines like `#[allow(unused_variables)]` above a function. That switches a lint off, and the warning disappears whether or not the code is right. In this course, fix the cause instead.

## Check yourself

```quiz
id: warning-or-error
question: "`cargo run` prints two warnings and no errors. What happens next?"
options:
  - text: The program is built and runs
    correct: true
  - text: The build stops until the warnings are fixed
    why: "Only errors stop the build. A warning lets the program be made, mistakes and all."
  - text: Cargo fixes the warnings and then runs the program
    why: "Cargo only prints them. `cargo fix` would apply the helps, but only if you run it."
explain: "That is why a warning is easy to ignore, and why it is worth reading."
```

```quiz
id: predict-sale
question: "In the sale program at the top of this lesson, `price` is 80 and `discounted` is 60. What does it print?"
options:
  - text: "`you pay 80`"
    correct: true
  - text: "`you pay 60`"
    why: "The `println!` prints `price`, not `discounted`. That is what the warning was about."
  - text: Nothing; the warning stops it
    why: "A warning never stops the build."
explain: "The warning `unused variable: discounted` pointed at the bug before the program ran."
```

```quiz
id: predict-pages
question: "What happens when you run the `pages` program above, with the `unreachable statement` warning?"
options:
  - text: "It prints `finished the book` once, then keeps adding until `pages` is too big for its type and panics"
    correct: true
  - text: "It prints `finished the book`, then `read 200 pages`"
    why: "The `loop` has no `break`, so the last line can never run. That is what `unreachable statement` means."
  - text: "It prints `finished the book` over and over"
    why: "`pages == 200` is true on one turn only; after that `pages` is 250, 300 and so on."
explain: "Run, it prints `finished the book`, and a moment later `attempt to add with overflow`, as in [[expressions-and-operators]]."
```

```quiz
id: useless-comparison
question: "`fn is_freezing(celsius: u32) -> bool { celsius < 0 }` gets `comparison is useless due to type limits`. For which `celsius` does it return `true`?"
options:
  - text: None at all
    correct: true
  - text: Any number below 0
    why: "A `u32` cannot hold a number below 0, so there is no such argument."
  - text: Only 0
    why: "`0 < 0` is false."
explain: "The function always says `false`. Change the type to `i32` so it can be given a temperature below zero."
```

```quiz
id: unused-mut
question: "`let mut lamps = 5;` and then only `println!(\"{}\", lamps);`. Which warning do you get?"
options:
  - text: "variable does not need to be mutable"
    correct: true
  - text: "unused variable: `lamps`"
    why: "`lamps` is used: it is printed. It is just never changed."
  - text: None
    why: "rustc notices that the `mut` is never needed and says so."
explain: "Remove the `mut`, or, if something should change `lamps`, write that change."
```

```quiz
id: underscore
question: "When is it right to follow the help `prefix it with an underscore`?"
options:
  - text: When the program really has no use for that name, such as the counter of a loop that only repeats
    correct: true
  - text: Always; it is the quickest way to a build with no warnings
    why: "In the sale program, `_discounted` would hide the bug and keep the customer paying 80."
  - text: Never; an underscore is an error in Rust
    why: "`_` and names that start with `_` are allowed. They say that a value is unused on purpose."
explain: "First ask whether the name should have been used. Only if not, write `_`."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes the lesson's packages in `~/lab/errors-and-debugging`, `savings` and `water`, if they are not there yet.

```task
id: two-warnings-one-bug
title: Two warnings, one bug
goal: |
  `~/lab/errors-and-debugging/savings` should show a savings account growing by 5% a year, starting from 1000, but it prints `1000` three times. It has two warnings. Read both, find the bug they point at, and fix the program so that it prints `after year 1: 1050`, `after year 2: 1102` and `after year 3: 1157`, with no warnings.
hints:
  - "Following both helps would silence the warnings and keep the bug. Ask why `balance` never needs to be `mut`."
  - "`new_balance` is the new value of the balance. Nothing ever puts it into `balance`."
  - "`balance = balance + interest;` changes the balance each year; then `new_balance` is not needed."
folder: /home/learner/lab/errors-and-debugging/savings
setup: |
  @include shared/warnings.sh
checks:
  - name: The balance grows each year
    run: sy-run /home/learner/lab/errors-and-debugging/savings
    expect: |-
      after year 1: 1050
      after year 2: 1102
      after year 3: 1157
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/savings
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/savings
  cat > src/main.rs <<'RS'
  fn main() {
      let mut balance = 1000;
      for year in 1..=3 {
          let interest = balance * 5 / 100;
          balance = balance + interest;
          println!("after year {}: {}", year, balance);
      }
  }
  RS
  cargo run
```

```task
id: clean-build
title: A clean build
goal: |
  `~/lab/errors-and-debugging/water` counts glasses of water towards a goal of 8 and prints the right lines, but it has five warnings. Fix each one at its cause, so that the build has no warnings and the program prints exactly what it prints now: `2 glasses so far, 6 to go`, then the same for 4, 6 and 8 glasses, then `goal reached`. Do not switch lints off with `allow`.
hints:
  - "Run `cargo build` and take the warnings one at a time."
  - "A function that nothing calls and a variable that nothing reads are leftovers: delete them."
  - "A renamed function must be renamed where it is called too."
folder: /home/learner/lab/errors-and-debugging/water
setup: |
  @include shared/warnings.sh
checks:
  - name: The program prints the same lines as before
    run: sy-run /home/learner/lab/errors-and-debugging/water
    expect: |-
      2 glasses so far, 6 to go
      4 glasses so far, 4 to go
      6 glasses so far, 2 to go
      8 glasses so far, 0 to go
      goal reached
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/water
    expect: no warnings
  - name: No lint is switched off and no while true is left
    run: |
      f=/home/learner/lab/errors-and-debugging/water/src/main.rs
      echo "allow: $(grep -c 'allow' $f), while true: $(grep -c 'while true' $f)"
    expect: "allow: 0, while true: 0"
solution: |
  cd /home/learner/lab/errors-and-debugging/water
  cat > src/main.rs <<'RS'
  const GOAL: u32 = 8;

  fn glasses_left(drunk: u32) -> u32 {
      GOAL - drunk
  }

  fn main() {
      let mut drunk = 0;
      loop {
          drunk = drunk + 2;
          println!("{} glasses so far, {} to go", drunk, glasses_left(drunk));
          if drunk >= GOAL {
              break;
          }
      }
      println!("goal reached");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Ignoring warnings because the program runs.** `` warning: unused variable: `discounted` `` was the whole bug in the sale program: the right value was computed and never printed.
- **Following the help without asking why.** `help: if this is intentional, prefix it with an underscore` and `` help: remove this `mut` `` both make the warning go. In the savings task, doing both keeps the bug.
- **Renaming in one place only.** After `` help: convert the identifier to snake case: `minutes_left` ``, every call still says `minutesLeft`, and the build stops with `` error[E0425]: cannot find function `minutesLeft` in this scope ``, with a help that names `minutes_left`. Rename the definition and every use.
- **Switching a lint off.** `#[allow(unused_variables)]` makes the warning disappear and leaves the code exactly as wrong as it was.
- **Thinking a warning is about style only.** `comparison is useless due to type limits` and `unreachable statement` are about what the program does: a test that cannot be true, and code that can never run.
```

## Words from this lesson

- **warning**: a message about code that builds but probably is not what you meant; the program is still made.
- **lint**: a rule the compiler checks your code against; each warning names the lint that fired.
- **on by default**: a lint that is checked unless someone switches it off.
- **dead code**: code that nothing in the program ever runs, such as a function nobody calls.
- **snake case**: Rust's style for names of variables and functions, lowercase words joined by `_`.
- **unreachable**: code that no path through the program can get to.
- **`_` prefix**: a name starting with `_`, or `_` alone, marks a value as unused on purpose.
