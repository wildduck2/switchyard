---
id: if-as-a-value
title: If as a value
summary: "In Rust, `if` and `match` are expressions: they produce a value, the value of whichever block runs. `let price = if ... { 8 } else { 10 };` sets a variable once, with no `mut`, and the compiler checks that every path gives a value of the same type."
minutes: 25
objectives:
  - Give a variable its value straight from an `if` or a `match`
  - Say why every arm must give a value of the same type, and why the `else` cannot be left out
  - Read errors E0308 and E0317 for an `if` or `match` used as a value
  - Choose between a value from `if` and a `mut` variable changed in each block
sources:
  - title: The Rust Programming Language, Using if in a let Statement
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#using-if-in-a-let-statement
  - title: The Rust Reference, if expressions
    url: https://doc.rust-lang.org/reference/expressions/if-expr.html
  - title: The Rust Reference, match expressions
    url: https://doc.rust-lang.org/reference/expressions/match-expr.html
resources:
  - title: Error code E0317
    url: https://doc.rust-lang.org/error_codes/E0317.html
    kind: reference
    note: "The long explanation of an `if` with no `else` used where a value is needed."
  - title: Rust by Example, Expressions
    url: https://doc.rust-lang.org/rust-by-example/expression.html
    kind: guide
    note: Blocks as values, and what a semicolon on the last line does to them.
---

## Deciding a value, not an action

So far your decisions have chosen what to do: print this line or that one. Very often, though, the
decision is about a value. A weather app picks a piece of advice and then prints it; a post office picks
a price and then charges it. You could make the variable `mut`, give it a value in each block, and print
it afterwards, and in many languages that is how it is done. Rust offers a shorter and safer way: the
`if` itself has a value.

## The idea: a block has a value

You met this in [[expressions-and-operators]]: a **block** has a value, the value of its last line, as
long as that line has no semicolon. An `if` with an `else` runs exactly one of its two blocks, so it has a
value too: the value of the block that ran. You can put that value straight into a variable:

```text
  let advice = if temperature >= 20 { "wear a T-shirt" } else { "take a jumper" };
                                       ----------------          ---------------
                                       the value when             the value when
                                       the condition is true      it is false

  advice gets the value of whichever block runs
```

Something that produces a value is called an **expression**, as in [[expressions-and-operators]]. In
Rust, `if` and `match` are expressions. In many languages they are not, and those languages add a
separate operator for this job, often written `condition ? a : b`. Rust has no such operator: `if`
already does it.

## Before and after

Make this lesson's project:

```console runnable
$ cd ~/lab/decisions
$ cargo new values
    Creating binary (application) `values` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd values
```

First the long way, with a `mut` variable that each block changes. Put it in `src/main.rs`:

```rust
fn main() {
    let temperature = 25;
    let mut advice = "";

    if temperature >= 20 {
        advice = "wear a T-shirt";
    } else {
        advice = "take a jumper";
    }

    println!("{temperature} degrees: {advice}");
}
```

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
warning: value assigned to `advice` is never read
 --> src/main.rs:3:22
  |
3 |     let mut advice = "";
  |                      ^^ this value is reassigned later and never used
...
8 |         advice = "take a jumper";
  |         ------------------------ `advice` is overwritten here before the previous value is read
  |
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: `values` (bin "values") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/values`
25 degrees: wear a T-shirt
```

It works, and Rust warns about it. The empty text `""` that `advice` starts with is never used: every
path through the `if` replaces it before it is read. The warning is a hint that the program is saying
more than it needs to. Here is the same decision as a value; replace the program with it:

```rust
fn main() {
    let temperature = 25;

    let advice = if temperature >= 20 { "wear a T-shirt" } else { "take a jumper" };

    println!("{temperature} degrees: {advice}");
}
```

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/values`
25 degrees: wear a T-shirt
```

- The `if` is on the right of `let advice =`, where a value goes. Its condition is worked out, one block
  runs, and that block's value becomes `advice`.
- Inside the curly brackets there is just a value, `"wear a T-shirt"`, with no semicolon: that is the
  block's last line, and so its value.
- The whole `let` ends with a semicolon after the `else` block's `}`, like any `let`.
- `advice` has no `mut`. It gets its value once and never changes, and it can never be left with a
  placeholder like `""` by mistake. That is the main reason to prefer this form.

## `match` has a value too

`match` runs exactly one arm, so it works the same way: the value of the arm that runs is the value of
the `match`. Replace the program with a post office price list:

```rust
fn main() {
    let weight_grams = 350;

    let price_cents = match weight_grams {
        0..=100 => 85,
        101..=500 => 150,
        501..=2000 => 320,
        _ => 990,
    };

    println!("A {weight_grams} g parcel costs {price_cents} cents.");
}
```

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/values`
A 350 g parcel costs 150 cents.
```

Each arm's code is now just a number. 350 fits `101..=500`, so the `match` is 150, and `price_cents` is
150. A `match` used like this reads like the price table on the post office wall.

## Blocks that work something out first

A block's value is its last line, so the lines before it can do some work. A library charges 10 cents
for each day a book is kept past 21 days. Replace the program with this one:

```rust
fn main() {
    let days_borrowed = 25;

    let fine_cents = if days_borrowed > 21 {
        let days_late = days_borrowed - 21;
        days_late * 10
    } else {
        0
    };

    println!("Borrowed for {days_borrowed} days: the fine is {fine_cents} cents.");
}
```

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/values`
Borrowed for 25 days: the fine is 40 cents.
```

In the first block, `let days_late = days_borrowed - 21;` is a statement, with its semicolon, and
`days_late * 10` is the last line, with none: 4 days late, so 40. `days_late` only exists inside that
block; once the block ends, the name is gone, and only its value lives on in `fine_cents`. [[functions]]
says more about where a name can be used.

An `if` value can even go straight into a `println!`, with no variable at all. Replace the program with
this one:

```rust
fn main() {
    let seats_left = 1;

    println!("{} left", if seats_left == 1 { "one seat" } else { "several seats" });
}
```

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/values`
one seat left
```

Keep that for short choices like this one. When the condition or the values get longer, a named variable
reads better.

## Every path must give a value of the same type

A variable has one type, fixed when the program is compiled, as you saw in [[values-and-types]]. So both
blocks of an `if`, and every arm of a `match`, must give a value of the same type. Put the advice program
with `let advice = if ...` back in `src/main.rs`, and make its `else` block give a number instead of text,
`else { 0 }`:

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
error[E0308]: `if` and `else` have incompatible types
 --> src/main.rs:4:67
  |
4 |     let advice = if temperature >= 20 { "wear a T-shirt" } else { 0 };
  |                                         ----------------          ^ expected `&str`, found integer
  |                                         |
  |                                         expected because of this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `values` (bin "values") due to 1 previous error
```

The first block decided the type: `"wear a T-shirt"` is text, whose type Rust writes `&str` (you met it
in [[values-and-types]]). So Rust "expected `&str`" from the `else` block too, and "found integer". The
same happens in a `match`. Put the post office program back and change its last arm to
`_ => "too heavy",`. The error lists the type of each arm it checked:

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
error[E0308]: `match` arms have incompatible types
 --> src/main.rs:8:14
  |
4 |       let price_cents = match weight_grams {
  |  _______________________-
5 | |         0..=100 => 85,
  | |                    -- this is found to be of type `{integer}`
6 | |         101..=500 => 150,
  | |                      --- this is found to be of type `{integer}`
7 | |         501..=2000 => 320,
  | |                       --- this is found to be of type `{integer}`
8 | |         _ => "too heavy",
  | |              ^^^^^^^^^^^ expected integer, found `&str`
9 | |     };
  | |_____- `match` arms have incompatible types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `values` (bin "values") due to 1 previous error
```

`{integer}` means "some whole number, its exact type not decided yet". The lines on the left join up the
whole `match`, from line 4 to line 9. A parcel that is too heavy is a real case, but it is not a price;
you will see how to say "a price, or no price at all" in [[enums-and-options]].

## The `else` cannot be left out

Put the advice program back as it was, then remove its `else` block, so that the line reads
`let advice = if temperature >= 20 { "wear a T-shirt" };`:

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
error[E0317]: `if` may be missing an `else` clause
 --> src/main.rs:4:18
  |
4 |     let advice = if temperature >= 20 { "wear a T-shirt" };
  |                  ^^^^^^^^^^^^^^^^^^^^^^^----------------^^
  |                  |                      |
  |                  |                      found here
  |                  expected `&str`, found `()`
  |
  = note: `if` expressions without `else` evaluate to `()`
  = help: consider adding an `else` block that evaluates to the expected type

For more information about this error, try `rustc --explain E0317`.
error: could not compile `values` (bin "values") due to 1 previous error
```

When the temperature is below 20, there is no block to run, so there would be no advice. A variable in
Rust always has a value, so the compiler refuses. The note says what it is thinking: an `if` without an
`else` gives `()`, Rust's "no value at all", which is not text. For the same reason, a `match` that gives
a value must still be exhaustive, as in the last lesson.

## A semicolon too many

The last line of a block is its value only without a semicolon. Put the library fine program back, and
add one after `days_late * 10`, as you might by habit. The block's value becomes `()`:

```console runnable
$ cargo run
   Compiling values v0.1.0 (/home/learner/lab/decisions/values)
error[E0308]: `if` and `else` have incompatible types
 --> src/main.rs:8:9
  |
4 |       let fine_cents = if days_borrowed > 21 {
  |  ______________________-
5 | |         let days_late = days_borrowed - 21;
6 | |         days_late * 10;
  | |         ---------------
  | |         |             |
  | |         |             help: consider removing this semicolon
  | |         expected because of this
7 | |     } else {
8 | |         0
  | |         ^ expected `()`, found integer
9 | |     };
  | |_____- `if` and `else` have incompatible types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `values` (bin "values") due to 1 previous error
```

Rust reads the first block as giving `()`, then finds the `else` giving `0`, a number, and reports a
mismatch. The `help:` points at the real cause: "consider removing this semicolon". The opposite slip,
leaving out the semicolon after the whole `let`, gives ``expected `;`, found `println` `` with
``help: add `;` here`` at the end of the `else` block.

## Check yourself

````quiz
id: fine-thirty
question: |
  What does this program print?

  ```rust
  fn main() {
      let days_borrowed = 30;

      let fine_cents = if days_borrowed > 21 {
          let days_late = days_borrowed - 21;
          days_late * 10
      } else {
          0
      };

      println!("Borrowed for {days_borrowed} days: the fine is {fine_cents} cents.");
  }
  ```
options:
  - text: "`Borrowed for 30 days: the fine is 90 cents.`"
    correct: true
  - text: "`Borrowed for 30 days: the fine is 300 cents.`"
    why: "Only the days past 21 count: `days_late` is `30 - 21`, which is 9."
  - text: "`Borrowed for 30 days: the fine is 0 cents.`"
    why: "`30 > 21` is `true`, so the first block gives the value."
explain: "The first block runs: `days_late` is 9, and its last line, `9 * 10`, is its value."
````

````quiz
id: shoe-shelf
question: |
  What does this program print?

  ```rust
  fn main() {
      let shoe_size = 41;

      let shelf = match shoe_size {
          30..=35 => "small",
          36..=41 => "medium",
          42..=48 => "large",
          _ => "ask at the desk",
      };

      println!("Size {shoe_size}: {shelf} shelf");
  }
  ```
options:
  - text: "`Size 41: medium shelf`"
    correct: true
  - text: "`Size 41: large shelf`"
    why: "`36..=41` includes 41, and it is tried before `42..=48`."
  - text: "`Size 41: ask at the desk shelf`"
    why: "`_` is only reached when no range above it fits."
explain: The `match` is the value of the arm that fits, `"medium"`, and that is what `shelf` holds.
````

````quiz
id: bigger-of-two
question: |
  What does this program print?

  ```rust
  fn main() {
      let a = 7;
      let b = 12;

      let bigger = if a > b { a } else { b };

      println!("{bigger}");
  }
  ```
options:
  - text: "`12`"
    correct: true
  - text: "`7`"
    why: "`7 > 12` is `false`, so the `else` block gives the value: `b`."
  - text: "`true`"
    why: "The condition is `false`, and anyway `bigger` gets a block's value, not the condition's."
explain: "This is how you pick the larger of two numbers with an `if` value."
````

```quiz
id: arms-same-type
question: "Which of these does not build?"
options:
  - text: "`let size = if count > 10 { \"many\" } else { 1 };`"
    correct: true
    why: "One block gives text and the other a number: E0308, `if` and `else` have incompatible types."
  - text: "`let size = if count > 10 { \"many\" } else { \"few\" };`"
    why: Both blocks give text, so `size` is text.
  - text: "`let size = if count > 10 { 100 } else { 1 };`"
    why: Both blocks give a whole number.
explain: "A variable has one type, so every block of the `if` must give a value of that type."
```

```quiz
id: semicolon-in-block
question: "`let price = if is_member { 8; } else { 10 };` What does the compiler say?"
options:
  - text: "E0308: the first block gives `()` because of the semicolon, and the second gives an integer"
    correct: true
  - text: "Nothing: the semicolon is optional"
    why: "On a block's last line, the semicolon decides whether the block has a value."
  - text: "E0317: the `else` is missing"
    why: "There is an `else`; the trouble is the semicolon after `8`."
explain: "Remove the semicolon: `{ 8 }`. A block's last line is its value only without one."
```

````mistakes Mistakes beginners make here
- **Blocks that give different types.**
  ```text
  error[E0308]: `if` and `else` have incompatible types
  4 |     let advice = if temperature >= 20 { "wear a T-shirt" } else { 0 };
    |                                         ----------------          ^ expected `&str`, found integer
  ```
  For a `match`, the same mistake is `` `match` arms have incompatible types ``.
- **No `else`.**
  ```text
  error[E0317]: `if` may be missing an `else` clause
    = note: `if` expressions without `else` evaluate to `()`
  ```
  A value is needed on every path, so add an `else` that gives one.
- **A semicolon after the block's value.** `{ days_late * 10; }` makes the block's value `()`, and the
  error says `help: consider removing this semicolon`.
- **No semicolon after the whole `let`.** `let advice = if ... { ... } else { ... }` must end with `;`:
  ```text
  error: expected `;`, found `println`
  ```
- **A `mut` variable with a placeholder.** `let mut advice = "";` and then setting it in every block
  builds, with ``warning: value assigned to `advice` is never read``. Give it its value from the `if`
  instead, and drop the `mut`.
- **Looking for `? :`.** Rust has no `condition ? a : b`; write `if condition { a } else { b }`.
````

## Practice

As before, the checks change the number in the `let` line that holds the input, so keep that line.

```task
id: ticket-price-value
title: A price with no mut
goal: |
  `~/lab/decisions/ticket_price` starts `price` at 0 and changes it in every block of an `if` chain, and Rust warns that the 0 is never read. Rewrite it so that `price` gets its value straight from the `if`, with no `mut` anywhere in the program: under 16 costs 5, 65 and over costs 6, and everyone else 10. It must still print `age 70: the ticket costs 6` for the 70 in the program. Keep the line `let age = 70;` and leave no warnings.
hints:
  - "An `else if` chain is one expression too: `let price = if age < 16 { 5 } else if age >= 65 { 6 } else { 10 };`."
  - "No semicolons inside the curly brackets, and one after the last `}`."
folder: /home/learner/lab/decisions/ticket_price
setup: |
  @include shared/if-as-a-value.sh
checks:
  - name: A 70-year-old pays 6
    run: sy-run /home/learner/lab/decisions/ticket_price
    expect: "age 70: the ticket costs 6"
  - name: Every age pays the right price
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/ticket_price age=5 age=15 age=16 age=64 age=65 age=90
    expect: |-
      when age is 5: age 5: the ticket costs 5
      when age is 15: age 15: the ticket costs 5
      when age is 16: age 16: the ticket costs 10
      when age is 64: age 64: the ticket costs 10
      when age is 65: age 65: the ticket costs 6
      when age is 90: age 90: the ticket costs 6
  - name: The number of lines with mut
    run: grep -c -w mut /home/learner/lab/decisions/ticket_price/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/ticket_price
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/ticket_price
  cat > src/main.rs <<'RS'
  fn main() {
      let age = 70;

      let price = if age < 16 {
          5
      } else if age >= 65 {
          6
      } else {
          10
      };

      println!("age {age}: the ticket costs {price}");
  }
  RS
  cargo run
```

```task
id: postage-by-weight
title: Postage by weight
goal: |
  `~/lab/decisions/postage` always sends a letter for 85 cents, whatever the weight. The post office's price list: up to 100 g is a `letter` for 85 cents, 101 to 2000 g a `small parcel` for 320, 2001 to 20000 g a `parcel` for 690, and anything heavier `freight` for 4500. Give `service` and `price_cents` each its value from a `match` on `weight_grams`, with no `mut`, so that the 350 g in the program prints `350 g: small parcel, 320 cents`. Keep the line `let weight_grams = 350;` and leave no warnings.
hints:
  - "One `match` per variable is fine: `let service = match weight_grams { 0..=100 => \"letter\", ... };`, then the same ranges for `price_cents`."
  - "The last arm, `_`, is the freight, since every weight over 20000 goes there."
folder: /home/learner/lab/decisions/postage
setup: |
  @include shared/if-as-a-value.sh
checks:
  - name: 350 g goes as a small parcel
    run: sy-run /home/learner/lab/decisions/postage
    expect: "350 g: small parcel, 320 cents"
  - name: Every weight gets its service and price, on both sides of every boundary
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/postage weight_grams=0 weight_grams=100 weight_grams=101 weight_grams=2000 weight_grams=2001 weight_grams=20000 weight_grams=20001
    expect: |-
      when weight_grams is 0: 0 g: letter, 85 cents
      when weight_grams is 100: 100 g: letter, 85 cents
      when weight_grams is 101: 101 g: small parcel, 320 cents
      when weight_grams is 2000: 2000 g: small parcel, 320 cents
      when weight_grams is 2001: 2001 g: parcel, 690 cents
      when weight_grams is 20000: 20000 g: parcel, 690 cents
      when weight_grams is 20001: 20001 g: freight, 4500 cents
  - name: The lines with mut, then the lines with match
    run: |
      grep -c -w mut /home/learner/lab/decisions/postage/src/main.rs
      grep -c -w match /home/learner/lab/decisions/postage/src/main.rs
    match: '0\n[1-9]'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/postage
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/postage
  cat > src/main.rs <<'RS'
  fn main() {
      let weight_grams = 350;

      let service = match weight_grams {
          0..=100 => "letter",
          101..=2000 => "small parcel",
          2001..=20000 => "parcel",
          _ => "freight",
      };

      let price_cents = match weight_grams {
          0..=100 => 85,
          101..=2000 => 320,
          2001..=20000 => 690,
          _ => 4500,
      };

      println!("{weight_grams} g: {service}, {price_cents} cents");
  }
  RS
  cargo run
```

## Words from this lesson

- **expression**: code that produces a value; in Rust, `if` and `match` are expressions.
- **the value of a block**: the value of its last line, when that line has no semicolon.
- **`if` as a value**: `if c { a } else { b }` is `a` when `c` is true and `b` when it is false.
- **`match` as a value**: the value of the arm that runs.
- **`()`**: Rust's "no value at all", what an `if` without `else`, or a block ending in a semicolon, gives.
- **`{integer}`**: the compiler's name for a whole number whose exact type it has not decided yet.
