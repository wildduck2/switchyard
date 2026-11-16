---
id: changing-a-value
title: Changing a value
summary: "A Rust variable cannot change unless you mark it with `mut`. Then `=` puts a new value in it, and `+=` and `-=` change it by an amount. Reading the compiler's error and warnings shows you when to add `mut` and when to take it away."
minutes: 30
objectives:
  - Make a variable mutable with `mut` and give it new values with `=`, `+=` and `-=`
  - Read an assignment as "work out the right side, then replace the old value"
  - Say why Rust makes variables immutable by default, and fix E0384
sources:
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: Rust by Example, Mutability
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings/mut.html
  - title: The Rust Reference, Compound assignment expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#compound-assignment-expressions
  - title: Rust error codes, E0384
    url: https://doc.rust-lang.org/error_codes/E0384.html
resources:
  - title: The mut keyword
    url: https://doc.rust-lang.org/std/keyword.mut.html
    kind: reference
    note: The standard library's page on `mut`, with the other places it appears that later modules use.
  - title: Rust error codes, E0070
    url: https://doc.rust-lang.org/error_codes/E0070.html
    kind: reference
    note: What can go on the left of `=`, with examples of what cannot.
---

A bank account holds 100 euros. You pay in 25, then take out 40. The account is the same account the whole time,
but the amount in it changes with every payment. Programs are full of values like this: a balance, a step counter,
the seats left in a cinema. This lesson shows how a variable's value changes, and why Rust makes you say so first.

## State changes over time

The values a program's variables hold at one moment are its **state**. When a variable gets a new value, the state
changes. Here is the bank account's state, line by line:

```text
line 2   let mut balance = 100;      balance: 100
line 4   balance = balance + 25;     balance: 125   (100 is gone)
line 6   balance = balance - 40;     balance:  85   (125 is gone)
```

A box holds one value at a time. Putting a new value in a box **overwrites** the old one: the old value is thrown
away and cannot be got back.

## Rust says no, at first

Make a project for this lesson's examples, as in the last lesson:

```sh runnable
mkdir -p ~/lab/variables-and-state
cd ~/lab/variables-and-state
cargo new changing
cd changing
```

Try to change a variable made with a plain `let`:

```rust
fn main() {
    let balance = 100;
    println!("Balance: {balance}");
    balance = balance + 25;
    println!("After the deposit: {balance}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
error[E0384]: cannot assign twice to immutable variable `balance`
 --> src/main.rs:4:5
  |
2 |     let balance = 100;
  |         ------- first assignment to `balance`
3 |     println!("Balance: {balance}");
4 |     balance = balance + 25;
  |     ^^^^^^^^^^^^^^^^^^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
2 |     let mut balance = 100;
  |         +++

For more information about this error, try `rustc --explain E0384`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

- **Immutable** means "cannot change". A variable made with plain `let` is immutable: its value is fixed for as
  long as the variable exists.
- ``first assignment to `balance` `` marks line 2, where the variable got its value. Giving a variable a value is
  called **assignment**.
- `cannot assign twice` marks line 4, the line that tries to give it a second one.
- The `help:` shows the fix, with `+++` under the letters to add: `let mut balance = 100;`.

## `mut`: a variable that may change

`mut`, short for **mutable** ("can change"), goes between `let` and the name. With it, the program builds:

```rust
fn main() {
    let mut balance = 100;
    println!("Balance: {balance}");
    balance = balance + 25;
    println!("After the deposit: {balance}");
    balance = balance - 40;
    println!("After the withdrawal: {balance}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/changing`
Balance: 100
After the deposit: 125
After the withdrawal: 85
```

`balance = balance + 25;` has no `let`: it does not make a new variable, it changes the one that exists. Each
`println!` prints the value in the box at the moment it runs, so the three lines show three different states.

## How to read an assignment

`balance = balance + 25;` looks wrong if you read `=` as "equals": no number equals itself plus 25. Read it as an
instruction in two steps:

```text
balance = balance + 25;

step 1  work out the right side, using what is in the box now:   100 + 25 = 125
step 2  put the result in the box named on the left:             balance: 125
```

The right side is always worked out first, with the old value, and only then does the box get the new one. That is
why the left side must be a variable's name: `balance + 25 = balance;` asks Rust to put a value into a sum, which
is not a box, and the compiler says `error[E0070]: invalid left-hand side of assignment`.

## Shorter ways to change a number

Adding to a variable, or taking away from it, is so common that Rust has a short form. These two lines do the same
thing:

```rust
balance = balance + 25;
balance += 25;
```

`+=` adds the right side to the variable, `-=` takes it away and `*=` multiplies the variable by it. They are called
**compound assignment**, an assignment and a sum in one. A step counter:

```rust
fn main() {
    let mut steps = 0;
    println!("Morning: {steps}");
    steps += 1200;
    println!("After the walk to work: {steps}");
    steps += 800;
    println!("After lunch: {steps}");
    steps -= 100;
    println!("After fixing a miscount: {steps}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/changing`
Morning: 0
After the walk to work: 1200
After lunch: 2000
After fixing a miscount: 1900
```

`steps` starts at 0 and each line changes it by an amount. The variable that counts something, starting from 0,
is one you will write in almost every program from [[repetition]] on, where a loop does the `+=` for you.

`*=` is the one to reach for when a value scales. Doubling a recipe from 4 people to 8 doubles every amount in it:

```rust
fn main() {
    let mut eggs = 3;
    let mut flour_grams = 250;
    println!("For 4 people: {eggs} eggs, {flour_grams} grams of flour");
    eggs *= 2;
    flour_grams *= 2;
    println!("For 8 people: {eggs} eggs, {flour_grams} grams of flour");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/changing`
For 4 people: 3 eggs, 250 grams of flour
For 8 people: 6 eggs, 500 grams of flour
```

`eggs *= 2;` is short for `eggs = eggs * 2;`: work out 3 times 2 with the value in the box, then put the 6 back in.
Each variable changes on its own line; changing `eggs` does nothing to `flour_grams`.

## The type stays the same

`mut` lets the value change, not its type. A variable that holds a whole number can only ever get other whole
numbers:

```rust
fn main() {
    let mut balance = 100;
    balance = 99.5;
    println!("Balance: {balance}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
error[E0308]: mismatched types
 --> src/main.rs:3:15
  |
2 |     let mut balance = 100;
  |                       --- expected due to this value
3 |     balance = 99.5;
  |               ^^^^ expected integer, found floating-point number

For more information about this error, try `rustc --explain E0308`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

`100` made `balance` a whole number ("integer"), and `99.5` is a decimal. If the balance needs cents, it should
have been a decimal, or a whole number of cents, from its first line.

## Why Rust asks you to say so

In many languages, such as Python and JavaScript, any variable can change unless you say otherwise. Rust turns this
around: variables are **immutable by default**, and you add `mut` to the few that need to change.

This helps the person reading the program. When you see `let total = 42;`, you know that `total` is 42 on every
line after it, without reading them. When you see `let mut`, you know to watch for changes. The compiler checks
both promises, so a value you meant to keep fixed cannot be changed by a line you forgot about.

The compiler also tells you when a `mut` is not needed:

```rust
fn main() {
    let mut owner = "Sam";
    let mut balance = 100;
    balance += 25;
    println!("{owner} has {balance}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
warning: variable does not need to be mutable
 --> src/main.rs:2:9
  |
2 |     let mut owner = "Sam";
  |         ----^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: `changing` (bin "changing") generated 1 warning (run `cargo fix --bin "changing" -p changing` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/changing`
Sam has 125
```

`owner` never changes, so its `mut` promises a change that never comes. `balance` does change, so the compiler says
nothing about it. Start every variable without `mut`, and add it only when the compiler asks.

## A value nobody reads

An assignment that is overwritten before anything uses it does nothing useful, and the compiler warns about that
too:

```rust
fn main() {
    let mut total = 0;
    total = 5;
    total = 8;
    println!("Total: {total}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/variables-and-state/changing)
warning: value assigned to `total` is never read
 --> src/main.rs:2:21
  |
2 |     let mut total = 0;
  |                     ^ this value is reassigned later and never used
3 |     total = 5;
  |     --------- `total` is overwritten here before the previous value is read
  |
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `total` is never read
 --> src/main.rs:3:5
  |
3 |     total = 5;
  |     ^^^^^^^^^ this value is reassigned later and never used
4 |     total = 8;
  |     --------- `total` is overwritten here before the previous value is read

warning: `changing` (bin "changing") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/changing`
Total: 8
```

The 0 and the 5 were each put in the box and thrown away before any line looked at them. Only the last value, 8, is
printed. This warning often means a line is in the wrong place, or that a line that should use the value is missing.

## Check yourself

Work out what each program prints by hand, line by line, before you pick an answer.

```rust
fn main() {
    let mut cups = 2;
    cups = cups + 3;
    println!("{cups}");
    cups = cups * 2;
    println!("{cups}");
}
```

```quiz
id: predict-cups
question: What does the program above print?
options:
  - text: "`5`, then `10` on the next line"
    correct: true
  - text: "`5`, then `4` on the next line"
    why: "On line 5, `cups` is already 5, so `cups * 2` is 10. The old value 2 was overwritten on line 3."
  - text: "`2`, then `2` on the next line"
    why: "`mut` lets the assignments change `cups`, and each `println!` prints the value at that moment."
explain: "Line 3 makes `cups` 2 + 3, which is 5; line 5 makes it 5 times 2, which is 10."
```

```rust
fn main() {
    let mut score = 10;
    score += 5;
    score -= 3;
    println!("{score}");
}
```

```quiz
id: predict-score
question: What does the program above print?
options:
  - text: "`12`"
    correct: true
  - text: "`10`"
    why: "`+=` and `-=` change `score`; they are short for `score = score + 5` and `score = score - 3`."
  - text: "`7`"
    why: "That is 10 - 3, which forgets the `+= 5` on the line before."
explain: "10, then 15, then 12."
```

```rust
fn main() {
    let mut first = 4;
    let second = first;
    first = 9;
    println!("{first} {second}");
}
```

```quiz
id: predict-copy
question: What does the program above print?
options:
  - text: "`9 4`"
    correct: true
  - text: "`9 9`"
    why: "`let second = first;` puts a copy of the number 4 in a box of its own. Changing `first` later does not touch it."
  - text: "`4 4`"
    why: "`first = 9;` changes `first`, which `mut` allows."
explain: "A variable holds a value, not a link to another variable. `second` got the 4 that `first` held on line 3, and keeps it."
```

```rust
fn main() {
    let mut level = 3;
    println!("Level {level}");
    level = level + level;
    level -= 1;
    println!("Level {level}");
}
```

```quiz
id: predict-level
question: What does the program above print?
options:
  - text: "`Level 3`, then `Level 5`"
    correct: true
  - text: "`Level 3`, then `Level 2`"
    why: "Line 4 doubles `level` to 6 first; then line 5 takes 1 away."
  - text: "`Level 5`, then `Level 5`"
    why: "The first `println!` runs before any change, so it prints the starting value."
explain: "3 + 3 is 6, and 6 - 1 is 5. Each `println!` shows the state at the moment it runs."
```

```quiz
id: forgot-the-assignment
question: "A program has `let mut balance = 100;`, then `balance + 25;`, then `println!(\"Balance: {balance}\");`. What happens?"
options:
  - text: "It prints `Balance: 100`, after warnings that the sum is never used and that `balance` does not need to be mutable"
    correct: true
  - text: "It prints `Balance: 125`"
    why: "`balance + 25` works out 125 and throws it away. Only `=` or `+=` puts a value in the box."
  - text: "It does not build"
    why: "It builds; the compiler warns instead, since a sum nobody keeps is allowed but almost always a mistake."
explain: "Write `balance += 25;` to change the balance."
```

```quiz
id: why-immutable
question: Why are Rust variables immutable unless you write `mut`?
options:
  - text: So that a reader knows which values can change, and the compiler can check that the others never do
    correct: true
  - text: Because a computer cannot change a value once it is stored
    why: "With `mut` it can. Immutability is a promise the compiler checks, not a limit of the machine."
  - text: Because immutable variables are faster to type
    why: "The reason is safety and readability: a line you forgot about cannot change a value you meant to keep."
explain: Start without `mut`, and add it only where a value really changes.
```

## Practice

The second task's program has **comments**: notes for the person reading the code. A comment starts with `//`
and runs to the end of its line, and the compiler skips it, so it never changes what the program does.

```task
id: fix-cinema-seats
title: Let the seats change
goal: |
  `~/lab/variables-and-state/cinema_seats` counts the free seats in a cinema as people book and cancel, but it does not build. Fix it so that it prints these lines, with no warnings:

  ```text
  Free seats: 120
  After the first booking: 112
  After the second booking: 97
  After a cancellation: 99
  ```
hints:
  - "The error is E0384. Which line does it say made the variable, and what does its `help:` add there?"
folder: /home/learner/lab/variables-and-state/cinema_seats
setup: |
  @include shared/changing.sh
checks:
  - name: The program prints the free seats after each change
    run: sy-run /home/learner/lab/variables-and-state/cinema_seats
    expect: |-
      Free seats: 120
      After the first booking: 112
      After the second booking: 97
      After a cancellation: 99
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/cinema_seats
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/cinema_seats
  sed -i 's/let free_seats = 120;/let mut free_seats = 120;/' src/main.rs
  cargo run
```

```task
id: thermometer-log
title: A day of temperatures
goal: |
  `~/lab/variables-and-state/thermometer_log` prints a city's temperature three times a day, but `temperature` never changes, and the build has two warnings. Make it follow the comments: add 5 with `+=` before the 12:00 line, and take away 2 with `-=` before the 18:00 line. Then remove the `mut` that is not needed, so that it prints these lines with no warnings:

  ```text
  Tromso at 06:00: -3
  Tromso at 12:00: 2
  Tromso at 18:00: 0
  ```
hints:
  - "Put `temperature += 5;` on the line after the first comment."
  - "Run `cargo run` and read the warnings: one of the two `mut`s is used once `temperature` changes, and the other never is."
folder: /home/learner/lab/variables-and-state/thermometer_log
setup: |
  @include shared/changing.sh
checks:
  - name: The program prints -3, 2 and 0
    run: sy-run /home/learner/lab/variables-and-state/thermometer_log
    expect: |-
      Tromso at 06:00: -3
      Tromso at 12:00: 2
      Tromso at 18:00: 0
  - name: src/main.rs changes temperature once with += and once with -=
    run: |
      grep -c -E 'temperature[[:space:]]*\+=' /home/learner/lab/variables-and-state/thermometer_log/src/main.rs
      grep -c -E 'temperature[[:space:]]*-=' /home/learner/lab/variables-and-state/thermometer_log/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/thermometer_log
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/thermometer_log
  cat > src/main.rs <<'RS'
  fn main() {
      let city = "Tromso";
      let mut temperature = -3;
      println!("{city} at 06:00: {temperature}");
      // by 12:00 it is 5 degrees warmer
      temperature += 5;
      println!("{city} at 12:00: {temperature}");
      // by 18:00 it is 2 degrees colder than at 12:00
      temperature -= 2;
      println!("{city} at 18:00: {temperature}");
  }
  RS
  cargo run
```

## Mistakes to watch for

```mistakes
- **Changing a variable made without `mut`.** ``error[E0384]: cannot assign twice to immutable variable `balance` ``. Follow the `help: consider making this binding mutable` and add `mut` on the `let` line, not on the line that changes it.
- **Writing `let` again on the line that changes the value.** `let balance = balance + 25;` builds, but it makes a new variable instead of changing the old one. The next lesson, Reusing a name, shows when that is what you want.
- **A sum with nowhere to go.** `balance + 25;` works out a number and throws it away: `warning: unused arithmetic operation that must be used`, and the balance stays the same. Write `balance += 25;`.
- **The sides of `=` swapped.** `balance + 25 = balance;` is `error[E0070]: invalid left-hand side of assignment`. The name of the box goes on the left, the value on the right.
- **A value of another type.** `balance = 99.5;` when `balance` started as `100` is `error[E0308]: mismatched types`, `expected integer, found floating-point number`. Pick the right type on the first line.
- **A `mut` nothing uses.** `warning: variable does not need to be mutable`, with ``help: remove this `mut` ``. Take it away; the variable never changes.
```

## Words from this lesson

- **state**: the values a program's variables hold at one moment.
- **assignment**: giving a variable a value, with `let` the first time and with `=` after that.
- **overwrite**: to put a new value in a variable, which throws the old value away.
- **immutable**: cannot change; a variable made with plain `let` is immutable.
- **mutable**: can change; `let mut` makes a mutable variable.
- **`mut`**: the keyword, after `let`, that makes a variable mutable.
- **immutable by default**: Rust's rule that a variable cannot change unless you write `mut`.
- **compound assignment**: `+=`, `-=` or `*=`, which change a variable by an amount: `steps += 800`.
- **comment**: a note for people, from `//` to the end of the line, which the compiler skips.
