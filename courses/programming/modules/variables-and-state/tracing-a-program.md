---
id: tracing-a-program
title: Tracing a program by hand
summary: "Tracing means running a program in your head, one line at a time, and writing down every variable's value as it changes. A state table makes that easy, and it finds bugs the compiler cannot see, such as a swap that loses a value."
minutes: 35
objectives:
  - Trace a program line by line in a state table, and predict exactly what it prints
  - Swap two variables with a temporary variable, and say why the obvious way loses a value
  - Find a line in the wrong place by tracing, when the program builds but prints the wrong thing
sources:
  - title: Trace table (Wikipedia)
    url: https://en.wikipedia.org/wiki/Trace_table
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: The Rust Reference, Statements
    url: https://doc.rust-lang.org/reference/statements.html
resources:
  - title: CS50x, Lecture 1 notes
    url: https://cs50.harvard.edu/x/notes/1/
    kind: guide
    note: Harvard's first-week notes on variables and step-by-step programs, in C, for the same ideas in another language.
  - title: Rust Playground
    url: https://play.rust-lang.org/
    kind: tool
    note: Runs a Rust program in the browser, handy for checking a trace you did on paper when you are away from the sandbox.
---

Before you run a program, you can work out what it will do with nothing but a pencil. Programmers do this all the
time: to check a program before they trust it, and to find out why a program printed the wrong thing. Doing it is
called **tracing**, and it is the most useful skill this module teaches.

## The state table

To trace a program, you play the computer. You go through the lines in order, and after each one you write down
the program's state, the value of every variable. A **state table** (also called a trace table) keeps it tidy:
one row for each line the program runs, one column for each variable, and a last column for what the line prints.

Make a project for this lesson's examples:

```sh runnable
mkdir -p ~/lab/variables-and-state
cd ~/lab/variables-and-state
cargo new state_tables
cd state_tables
```

Here is a car park, counting the cars that come and go. Lines are numbered from `fn main() {`, line 1:

```rust
fn main() {
    let spaces = 40;
    let mut parked = 25;
    println!("Parked: {parked}");
    parked += 6;
    parked -= 4;
    let free = spaces - parked;
    println!("Parked: {parked}, free: {free}");
}
```

Trace it before you run it:

| Line | Code | `spaces` | `parked` | `free` | Printed |
| --- | --- | --- | --- | --- | --- |
| 2 | `let spaces = 40;` | 40 | | | |
| 3 | `let mut parked = 25;` | 40 | 25 | | |
| 4 | `println!("Parked: {parked}");` | 40 | 25 | | `Parked: 25` |
| 5 | `parked += 6;` | 40 | 31 | | |
| 6 | `parked -= 4;` | 40 | 27 | | |
| 7 | `let free = spaces - parked;` | 40 | 27 | 13 | |
| 8 | `println!("Parked: {parked}, free: {free}");` | 40 | 27 | 13 | `Parked: 27, free: 13` |

Each row is a picture of every box after that line has run. A column starts at the `let` that makes the variable;
before that, the cell is empty, because the variable does not exist yet. The trace says the program prints two
lines, and running it agrees:

```console
$ cargo run
   Compiling state_tables v0.1.0 (/home/learner/lab/variables-and-state/state_tables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/state_tables`
Parked: 25
Parked: 27, free: 13
```

## The rules for tracing

Everything from this module fits in six rules:

1. Start at the first line inside `main` and go down one line at a time.
2. A `let` adds a column for its name, holding the value on the right.
3. An assignment (`=`, `+=`, `-=`) first works out the right side with the values in the row above, then writes the
   result in that variable's column. The old value is gone.
4. A `println!` writes exactly what it prints in the last column, with each `{name}` replaced by the value in that
   row.
5. A `let` with a name that already has a column is shadowing: add a new column with the same name, and mark the old
   one hidden.
6. At a block's `}`, the columns made inside that block end, and any column they hid is back.

On paper, you need not copy every value into every row. Write a value only when it changes, and cross out the one
before; the newest value in a column is the variable's value now.

## A trace with shadowing and a block

```rust
fn main() {
    let score = 3;
    let score = score * 10;
    {
        let bonus = 5;
        let score = score + bonus;
        println!("With the bonus: {score}");
    }
    println!("Without it: {score}");
}
```

There are three variables named `score` here, so the table has three `score` columns:

| Line | Code | `score` 1 | `score` 2 | `bonus` | `score` 3 | Printed |
| --- | --- | --- | --- | --- | --- | --- |
| 2 | `let score = 3;` | 3 | | | | |
| 3 | `let score = score * 10;` | hidden | 30 | | | |
| 4 | `{` | hidden | 30 | | | |
| 5 | `let bonus = 5;` | hidden | 30 | 5 | | |
| 6 | `let score = score + bonus;` | hidden | hidden | 5 | 35 | |
| 7 | `println!("With the bonus: {score}");` | hidden | hidden | 5 | 35 | `With the bonus: 35` |
| 8 | `}` | hidden | 30 | gone | gone | |
| 9 | `println!("Without it: {score}");` | hidden | 30 | | | `Without it: 30` |

- Line 3 reads `score` on the right before the new `score` exists, so it uses the 3, and makes a new column of 30.
- Line 6 does the same inside the block: 30 plus 5 makes a third `score`, 35.
- Line 8, the `}`, ends `bonus` and the third `score`. The newest `score` left is the 30.

```console
$ cargo run
   Compiling state_tables v0.1.0 (/home/learner/lab/variables-and-state/state_tables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/state_tables`
With the bonus: 35
Without it: 30
```

## The swap: a bug the compiler lets through

A classic job is to **swap** two variables: give each one the other's value. Two cups, `left` with tea and `right`
with coffee, should end up the other way round. The obvious way looks right:

```rust
fn main() {
    let mut left = "tea";
    let mut right = "coffee";
    left = right;
    right = left;
    println!("left: {left}, right: {right}");
}
```

Trace it:

| Line | Code | `left` | `right` | Printed |
| --- | --- | --- | --- | --- |
| 2 | `let mut left = "tea";` | tea | | |
| 3 | `let mut right = "coffee";` | tea | coffee | |
| 4 | `left = right;` | coffee | coffee | |
| 5 | `right = left;` | coffee | coffee | |
| 6 | `println!(...)` | coffee | coffee | `left: coffee, right: coffee` |

The trace shows the problem on line 4: putting the coffee in `left` overwrote the tea, and nothing else held it. By
line 5, there is no tea left to give to `right`. The program builds, and the compiler even notices that something
is off:

```console
$ cargo run
   Compiling state_tables v0.1.0 (/home/learner/lab/variables-and-state/state_tables)
warning: value assigned to `left` is never read
 --> src/main.rs:2:20
  |
2 |     let mut left = "tea";
  |                    ^^^^^ this value is reassigned later and never used
3 |     let mut right = "coffee";
4 |     left = right;
  |     ------------ `left` is overwritten here before the previous value is read
  |
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: `state_tables` (bin "state_tables") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/state_tables`
left: coffee, right: coffee
```

The warning is the trace in the compiler's words: the `"tea"` on line 2 is overwritten on line 4 before anything
reads it. A program that builds but does the wrong thing has a **bug**, a mistake in what it does rather than in how
it is written. The compiler catches some bugs, as here, but many it cannot, which is why you trace.

You would swap two real cups with a third, empty one. A program does the same with a **temporary variable**, a
variable that holds a value for a moment so it is not lost:

```rust
fn main() {
    let mut left = "tea";
    let mut right = "coffee";
    let held = left;
    left = right;
    right = held;
    println!("left: {left}, right: {right}");
}
```

| Line | Code | `left` | `right` | `held` | Printed |
| --- | --- | --- | --- | --- | --- |
| 2 | `let mut left = "tea";` | tea | | | |
| 3 | `let mut right = "coffee";` | tea | coffee | | |
| 4 | `let held = left;` | tea | coffee | tea | |
| 5 | `left = right;` | coffee | coffee | tea | |
| 6 | `right = held;` | coffee | tea | tea | |
| 7 | `println!(...)` | coffee | tea | tea | `left: coffee, right: tea` |

```console
$ cargo run
   Compiling state_tables v0.1.0 (/home/learner/lab/variables-and-state/state_tables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/state_tables`
left: coffee, right: tea
```

`held` keeps the tea safe while `left` is overwritten, and gives it to `right` on line 6. The order of the three
lines matters: save the value that is about to be overwritten, first.

```figure variables-and-state-swap-with-held
With two cups the first assignment overwrites the tea before anything saves it, while with `held` the tea waits in a third cup until `right` can take it.
```

## Copies do not follow

One more thing the table makes plain: `let held = left;` put a copy of the value in `held`. When `left` changed on
line 5, `held` did not. A variable never follows another variable; it holds the value it was given until a line in
its own column changes it.

Tracing is how you will understand every program from here on. In [[decisions]], some lines are skipped, and in
[[repetition]], some lines run many times; the state table works the same way, with more rows.

## Check yourself

Draw a state table for each program on paper, then pick the answer.

```rust
fn main() {
    let mut home = 2;
    let mut away = 7;
    home = home + away;
    away = home - away;
    home = home - away;
    println!("{home} {away}");
}
```

```quiz
id: predict-arithmetic-swap
question: What does the program above print?
options:
  - text: "`7 2`"
    correct: true
  - text: "`2 7`"
    why: "Line 4 makes `home` 9. Then `away` is 9 - 7, which is 2, and `home` is 9 - 2, which is 7."
  - text: "`9 2`"
    why: "That is the row after line 5. Line 6 changes `home` once more."
  - text: "`0 0`"
    why: "Each line uses the values from the row above, not the starting values."
explain: "home: 2, away: 7; then home: 9; then away: 2; then home: 7. The sums swap two scores entered the wrong way round, without a temporary variable."
```

```rust
fn main() {
    let mut water = 10;
    let poured = 3;
    water -= poured;
    let water = water * 2;
    println!("{water} {poured}");
}
```

```quiz
id: predict-water
question: What does the program above print?
options:
  - text: "`14 3`"
    correct: true
  - text: "`20 3`"
    why: "Line 4 takes 3 away first, so the `water` that line 5 doubles is 7."
  - text: "`14 0`"
    why: "`water -= poured` reads `poured`; it does not change it."
explain: "water: 10, then 7; a new `water` of 7 times 2, which is 14; `poured` stays 3."
```

```rust
fn main() {
    let mut points = 1;
    let bonus = points;
    points += bonus;
    let bonus = points + bonus;
    points += 1;
    println!("{points} {bonus}");
}
```

```quiz
id: predict-points-and-bonus
question: What does the program above print?
options:
  - text: "`3 3`"
    correct: true
  - text: "`3 4`"
    why: "Line 5 makes the second `bonus` from the row above line 5: points is 2 and bonus is 1, so 3. The change to `points` on line 6 comes after."
  - text: "`2 3`"
    why: "Line 6 adds 1 to `points` after the second `bonus` is made."
  - text: "`3 1`"
    why: "The second `bonus`, made on line 5, hides the first one."
explain: "points: 1; bonus: 1; points: 2; a new bonus: 2 + 1 = 3; points: 3."
```

```rust
fn main() {
    let mut total = 5;
    {
        let total = total + 10;
        println!("{total}");
    }
    total += 1;
    println!("{total}");
}
```

```quiz
id: predict-block-total
question: What does the program above print?
options:
  - text: "`15`, then `6` on the next line"
    correct: true
  - text: "`15`, then `16` on the next line"
    why: "The 15 was a new `total` inside the block. It ends at the `}`, and the outer `total` is still 5."
  - text: "`15`, then `5` on the next line"
    why: "Line 7 adds 1 to the outer `total` after the block."
explain: "The inner `total` (15) hides the outer one (5) until the `}`. Then the outer one becomes 6."
```

```rust
fn main() {
    let mut tank = 50;
    let mut used = 0;
    tank -= 12;
    used += 12;
    tank += 30;
    println!("{tank} {used}");
}
```

```quiz
id: state-row-after-line-5
question: In a state table for the program above, what is the row after line 5?
options:
  - text: "`tank` is 38, `used` is 12"
    correct: true
  - text: "`tank` is 50, `used` is 12"
    why: "Line 4 already took 12 from `tank`; a row shows every variable as it is after that line."
  - text: "`tank` is 68, `used` is 12"
    why: "That is after line 6. Line 5 changes only `used`."
explain: "After line 4, tank is 38; line 5 changes used to 12 and leaves tank alone."
```

```quiz
id: predict-tank
question: And what does the same program print?
options:
  - text: "`68 12`"
    correct: true
  - text: "`38 12`"
    why: "Line 6 adds 30 to `tank` after the row you just traced."
  - text: "`80 12`"
    why: "`tank` was 38, not 50, when line 6 added 30."
explain: "50, then 38, then 68. The last row is what the `println!` sees."
```

## Practice

```task
id: fix-shift-swap
title: Swap the shifts
goal: |
  In `~/lab/variables-and-state/shift_swap`, Amara works on Monday and Jonas on Tuesday, and the two swap their shifts. The program is meant to print the rota before and after, but after the swap both days show Jonas. Trace it, then fix the swap with a temporary variable, without writing either name a second time, so that it prints, with no warnings:

  ```text
  Before: Monday Amara, Tuesday Jonas
  After: Monday Jonas, Tuesday Amara
  ```
hints:
  - "Draw the state table: on which line is Amara's name lost, before anything has kept it?"
  - "Before `monday` is overwritten, keep its value: `let held = monday;`. Then give `tuesday` the held value."
folder: /home/learner/lab/variables-and-state/shift_swap
setup: |
  @include shared/tracing.sh
checks:
  - name: The program prints the rota before and after the swap
    run: sy-run /home/learner/lab/variables-and-state/shift_swap
    expect: |-
      Before: Monday Amara, Tuesday Jonas
      After: Monday Jonas, Tuesday Amara
  - name: Each name is written in quotes once, so the swap moves the values
    run: |
      grep -c '"Amara"' /home/learner/lab/variables-and-state/shift_swap/src/main.rs
      grep -c '"Jonas"' /home/learner/lab/variables-and-state/shift_swap/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/shift_swap
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/shift_swap
  cat > src/main.rs <<'RS'
  fn main() {
      let mut monday = "Amara";
      let mut tuesday = "Jonas";
      println!("Before: Monday {monday}, Tuesday {tuesday}");
      // Amara and Jonas swap their shifts
      let held = monday;
      monday = tuesday;
      tuesday = held;
      println!("After: Monday {monday}, Tuesday {tuesday}");
  }
  RS
  cargo run
```

```task
id: fix-receipt-total
title: The total that came too soon
goal: |
  `~/lab/variables-and-state/receipt_total` adds up a receipt for bread (3), milk (2) and cheese (4), but it prints `Total: 5`, and the build has a warning. Trace it to find the line in the wrong place, and fix the order so that it prints, with no warnings:

  ```text
  Bread, milk, cheese
  Total: 9
  ```
hints:
  - "In your state table, what is in `receipt_total` on the line it is made, and does it change after that?"
  - "`let receipt_total = total;` copies the total as it is at that moment. Copy it after the last item is added."
folder: /home/learner/lab/variables-and-state/receipt_total
setup: |
  @include shared/tracing.sh
checks:
  - name: The program prints the full total
    run: sy-run /home/learner/lab/variables-and-state/receipt_total
    expect: |-
      Bread, milk, cheese
      Total: 9
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/receipt_total
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/receipt_total
  cat > src/main.rs <<'RS'
  fn main() {
      let mut total = 0;
      total += 3; // bread
      total += 2; // milk
      total += 4; // cheese
      let receipt_total = total;
      println!("Bread, milk, cheese");
      println!("Total: {receipt_total}");
  }
  RS
  cargo run
```

## Mistakes to watch for

```mistakes
- **Overwriting a value before keeping it.** `left = right;` then `right = left;` loses the first value, and both end up the same. The compiler says ``warning: value assigned to `left` is never read``; the fix is a temporary variable, written first.
- **Copying a value too soon.** `let receipt_total = total;` takes the total as it is on that line, and later changes to `total` do not reach the copy. The compiler says ``warning: value assigned to `total` is never read`` about the change nobody uses. Move the copy below the last change.
- **Using the new value on the right side.** In `count = count + 1;`, the `count` on the right is the old value, from the row above. The compiler says nothing about a wrong trace; only checking it against a run shows it.
- **Forgetting that a block's variables end at its `}`.** After the block, the name means the outer variable again, or nothing: ``error[E0425]: cannot find value `fridge` in this scope``.
- **Tracing from memory instead of on paper.** Even short programs hold more values than a head keeps track of. Write the table, one row per line.
```

## Words from this lesson

- **tracing**: running a program by hand, one line at a time, writing down every variable's value.
- **state table**: a table with one row per line run and one column per variable, plus what each line prints; also
  called a trace table.
- **swap**: giving two variables each other's values.
- **temporary variable**: a variable that holds a value for a moment, so it is not lost when another is overwritten.
- **bug**: a mistake that makes a program do the wrong thing, even though it builds.
