---
id: decisions-inside-decisions
title: Decisions inside decisions
summary: "A block can hold any code, including another decision. Nesting one `if` inside another asks a second question only when the first has been answered, and flattening a deep nest into one chain often makes the same logic easier to read."
minutes: 25
objectives:
  - Put a decision inside another decision's block, and trace which block runs
  - Match each `else` to its `if` by the curly brackets
  - Flatten deep nesting into one chain that handles each problem first
  - Replace an `if` inside an `if` with `&&` when neither has an `else`
sources:
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
  - title: The Rust Reference, Block expressions
    url: https://doc.rust-lang.org/reference/expressions/block-expr.html
resources:
  - title: Rust by Example, if/else
    url: https://doc.rust-lang.org/rust-by-example/flow_control/if_else.html
    kind: guide
    note: "A chain whose blocks hold more than one line, to edit and run in the browser."
  - title: The Rust Style Guide, expressions
    url: https://doc.rust-lang.org/style-guide/expressions.html
    kind: reference
    note: How Rust code is laid out, brackets and indentation included, so nesting stays readable.
---

## One question leads to the next

At a library desk, the librarian asks a few questions before lending you a book. Do you have a library
card? If you do: do you already have five books out? If you do not: do you owe any fines? Each question
only makes sense once the one before it has been answered. Programs ask questions like that all the
time, and this lesson shows the two ways to write them: one decision inside another, or one flat chain.

## The idea: a decision inside a decision

A block can hold any code at all, and that includes another `if`. A decision inside the block of
another decision is called a **nested** decision, the way boxes nest one inside another. Its question is
asked only when the program has already gone down that path of the outer one.

Deciding what to take on a walk works like that. First: is it raining? Only if it is do you wonder
whether it is too windy for an umbrella:

```text
                     is_raining ?
                   /              \
                true              false
                 |                  |
         wind_speed > 40 ?    "No rain today."
           /          \
        true          false
         |              |
  "Wear a raincoat:   "Take an
   too windy for an    umbrella."
   umbrella."
```

The wind question sits under the `true` side of the rain question. On a dry day, nobody asks it.

## Nesting in Rust

Make this lesson's project:

```console runnable
$ cd ~/lab/decisions
$ cargo new nesting
    Creating binary (application) `nesting` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd nesting
```

Put the walk in `src/main.rs`:

```rust
fn main() {
    let is_raining = true;
    let wind_speed = 55;

    if is_raining {
        if wind_speed > 40 {
            println!("Wear a raincoat: too windy for an umbrella.");
        } else {
            println!("Take an umbrella.");
        }
    } else {
        println!("No rain today.");
    }

    println!("Have a good walk.");
}
```

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nesting`
Wear a raincoat: too windy for an umbrella.
Have a good walk.
```

- `is_raining` is already a `bool`, so it can be the condition on its own, with no comparison. It is
  `true`, so the outer `if` block runs.
- That block holds a whole `if` and `else` of its own: the **inner** decision. `55 > 40` is `true`, so it
  prints the raincoat line, and its `else` is skipped.
- The outer `else`, the one with "No rain today.", belongs to `if is_raining`. It is skipped, since the
  outer condition was true.
- Each level of nesting is indented four more spaces, and each `}` lines up under the start of the line
  that opened it. That is how you see where a block ends.

There are two inputs, so there are four combinations worth trying. These are the real outputs, one run
for each:

| `is_raining` | `wind_speed` | What it printed |
| --- | --- | --- |
| `true` | 55 | `Wear a raincoat: too windy for an umbrella.` then `Have a good walk.` |
| `true` | 40 | `Take an umbrella.` then `Have a good walk.` |
| `false` | 55 | `No rain today.` then `Have a good walk.` |
| `false` | 40 | `No rain today.` then `Have a good walk.` |

When it is dry, the wind speed makes no difference: the inner decision is never reached.

## Which `else` belongs to which `if`

An `else` always belongs to the `if` whose block closed just before it, the `}` right in front of the
word `else`. The curly brackets decide this, not the indentation. Here the "No rain today." line has
slipped into the inner `else` by mistake. Put this version, set on a dry day, in `src/main.rs` and run it:

```rust
fn main() {
    let is_raining = false;
    let wind_speed = 55;

    if is_raining {
        if wind_speed > 40 {
            println!("Wear a raincoat: too windy for an umbrella.");
        } else {
            println!("No rain today.");
        }
    }

    println!("Have a good walk.");
}
```

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nesting`
Have a good walk.
```

It builds, and on a dry day it says nothing about the rain at all. The `else` belongs to
`if wind_speed > 40`, which is never reached when `is_raining` is `false`. The compiler cannot catch
this, because the program is valid; it just answers a different question from the one you meant.

A missing `}`, on the other hand, the compiler always catches. Put the walk program back, and delete the
line with only `}` on it that closes the inner `else`, just after `println!("Take an umbrella.");`:

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
error: this file contains an unclosed delimiter
  --> src/main.rs:15:3
   |
 1 | fn main() {
   |           - unclosed delimiter
...
 8 |         } else {
   |                - this delimiter might not be properly closed...
 9 |             println!("Take an umbrella.");
10 |     } else {
   |     - ...as it matches this but it has different indentation
...
15 | }
   |  ^

error: could not compile `nesting` (bin "nesting") due to 1 previous error
```

A **delimiter**, as in [[what-programming-is]], is a mark that opens or closes something, here `{` or `}`.
Rust reached the end of the file, line 15, with one `{` never closed. It cannot know which one you forgot,
so it guesses from the indentation: the `{` on line 8 "might not be properly closed", because the `}` on
line 10 that seems to close it is indented less. That guess is right. When you see this error, look for a
block whose `}` is missing, starting where the indentation stops making sense.

## When nesting hides the logic

Here is the library desk as nested decisions. Replace `src/main.rs` with it:

```rust
fn main() {
    let has_card = true;
    let books_out = 2;
    let fines = 0;

    if has_card {
        if books_out < 5 {
            if fines == 0 {
                println!("Enjoy your book.");
            } else {
                println!("Pay your fines first.");
            }
        } else {
            println!("Return a book first.");
        }
    } else {
        println!("You need a library card.");
    }
}
```

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nesting`
Enjoy your book.
```

It works, but look at its shape. Every new question pushes the code further right, like a pyramid on its
side, and each answer ends up far from its question: "You need a library card." is eleven lines below
`if has_card`. To check that each `else` is in the right place, you have to count curly brackets.

There is a flatter way to say the same thing. Ask about each problem first, and leave the good outcome
for the end. Replace the program with this one:

```rust
fn main() {
    let has_card = true;
    let books_out = 2;
    let fines = 0;

    if !has_card {
        println!("You need a library card.");
    } else if books_out >= 5 {
        println!("Return a book first.");
    } else if fines > 0 {
        println!("Pay your fines first.");
    } else {
        println!("Enjoy your book.");
    }
}
```

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nesting`
Enjoy your book.
```

This is called **flattening** the decision: one chain, no `if` inside another, and every answer right
next to its question. Each condition is the **opposite** of the one in the nested version, because each
now asks "is something wrong?" instead of "is everything fine?":

| Nested version asks | Flat version asks |
| --- | --- |
| `has_card` | `!has_card` |
| `books_out < 5` | `books_out >= 5` |
| `fines == 0` | `fines > 0` |

`!` turns `true` into `false` and back, as in [[expressions-and-operators]]. The opposite of `<` is `>=`,
and the opposite of `==` is `!=` (for a count like `fines`, which is never below 0, `> 0` says the same).
The chain works because each `else if` is reached only when every problem above it was ruled out, which
is exactly what the nesting was doing. Both versions print the same for every case; these are real runs
of each:

| `has_card` | `books_out` | `fines` | Both versions printed |
| --- | --- | --- | --- |
| `false` | 0 | 0 | `You need a library card.` |
| `true` | 5 | 0 | `Return a book first.` |
| `true` | 2 | 3 | `Pay your fines first.` |
| `true` | 2 | 0 | `Enjoy your book.` |

Nesting is not wrong. One or two levels, as in the walk program, read well. When you reach three, or the
answers drift far from their questions, flatten.

## An `if` inside an `if`, with no `else`, is `&&`

When neither decision has an `else`, an `if` inside an `if` asks "is the first true, and then is the
second true?". That is what `&&` means. So this:

```rust
if is_raining {
    if wind_speed > 40 {
        println!("Wear a raincoat: too windy for an umbrella.");
    }
}
```

says the same as this whole program, which you can put in `src/main.rs` and run:

```rust
fn main() {
    let is_raining = true;
    let wind_speed = 55;

    if is_raining && wind_speed > 40 {
        println!("Wear a raincoat: too windy for an umbrella.");
    }
}
```

```console runnable
$ cargo run
   Compiling nesting v0.1.0 (/home/learner/lab/decisions/nesting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nesting`
Wear a raincoat: too windy for an umbrella.
```

`&&` even skips its second half when the first is `false`, as you saw in [[expressions-and-operators]],
just as the nested version never asks about the wind on a dry day. As soon as either `if` has an `else`,
though, they are no longer the same: the walk program needs its nesting, or a chain, to tell "dry" from
"wet but calm".

## Check yourself

````quiz
id: cinema-nested
question: |
  What does this program print?

  ```rust
  fn main() {
      let has_ticket = true;
      let age = 10;

      if has_ticket {
          if age >= 12 {
              println!("Come in.");
          } else {
              println!("Come in with an adult.");
          }
      } else {
          println!("Buy a ticket first.");
      }
      println!("Next, please.");
  }
  ```
options:
  - text: "`Come in with an adult.`, then `Next, please.`"
    correct: true
  - text: "`Come in.`, then `Next, please.`"
    why: "`10 >= 12` is `false`, so the inner `else` runs."
  - text: "`Buy a ticket first.`, then `Next, please.`"
    why: "That `else` belongs to `if has_ticket`, and `has_ticket` is `true`."
explain: The outer condition is true, so the program goes into the outer block and makes the inner decision there.
````

````quiz
id: cinema-no-ticket
question: |
  The same program, with the first two lines changed to `let has_ticket = false;` and `let age = 30;`. What does it print now?
options:
  - text: "`Buy a ticket first.`, then `Next, please.`"
    correct: true
  - text: "`Come in.`, then `Next, please.`"
    why: The age question is inside the `if has_ticket` block, which is skipped when there is no ticket.
  - text: "Only `Next, please.`"
    why: The outer `if` has an `else`, and that runs when `has_ticket` is `false`.
explain: When the outer condition is false, the inner decision is never reached, whatever the age.
````

````quiz
id: library-pyramid
question: |
  What does this program print?

  ```rust
  fn main() {
      let has_card = true;
      let books_out = 5;
      let fines = 3;

      if has_card {
          if books_out < 5 {
              if fines == 0 {
                  println!("Enjoy your book.");
              } else {
                  println!("Pay your fines first.");
              }
          } else {
              println!("Return a book first.");
          }
      } else {
          println!("You need a library card.");
      }
  }
  ```
options:
  - text: "`Return a book first.`"
    correct: true
  - text: "`Pay your fines first.`"
    why: The fines question is inside the `if books_out < 5` block, and `5 < 5` is `false`.
  - text: "`Return a book first.` and `Pay your fines first.`"
    why: "Only one path through the nest is taken; the `else` of `books_out < 5` ends it."
explain: Both problems are real, but the program only reports the first one it checks.
````

````quiz
id: dry-day
question: |
  What does this program print?

  ```rust
  fn main() {
      let is_raining = false;
      let wind_speed = 55;

      if is_raining {
          if wind_speed > 40 {
              println!("Raincoat.");
          } else {
              println!("Umbrella.");
          }
      }
      println!("Off you go.");
  }
  ```
options:
  - text: "Only `Off you go.`"
    correct: true
  - text: "`Umbrella.`, then `Off you go.`"
    why: "That `else` belongs to the inner `if`, which is never reached on a dry day."
  - text: "`Raincoat.`, then `Off you go.`"
    why: "The wind is only checked inside `if is_raining`, and `is_raining` is `false`."
explain: "The outer `if` has no `else`, so when it is false nothing in it runs, and the program goes on after its `}`."
````

````quiz
id: nest-as-and
question: "`if is_open { if has_stock { println!(\"Buy now\"); } }`, where neither `if` has an `else`. Which single `if` does the same?"
options:
  - text: "`if is_open && has_stock { println!(\"Buy now\"); }`"
    correct: true
  - text: "`if is_open || has_stock { println!(\"Buy now\"); }`"
    why: "With `||`, an open shop with no stock would still say \"Buy now\"."
  - text: "`if is_open { println!(\"Buy now\"); } else if has_stock { println!(\"Buy now\"); }`"
    why: That says "Buy now" when the shop is closed but has stock.
explain: "Both have to be true for the inner line to run, and that is what `&&` asks."
````

````mistakes Mistakes beginners make here
- **A missing `}`.** Rust reaches the end of the file with a block still open:
  ```text
  error: this file contains an unclosed delimiter
   8 |         } else {
     |                - this delimiter might not be properly closed...
  10 |     } else {
     |     - ...as it matches this but it has different indentation
  ```
  Look where the indentation stops lining up. The editor helps too: put the cursor on a bracket and it
  highlights the one that matches it.
- **An `else` on the wrong level.** It builds, and runs at the wrong time. An `else` belongs to the `if`
  whose `}` comes right before it; check by following the brackets, not the indentation.
- **Flattening without turning the conditions around.** In a flat chain that handles problems first,
  `if has_card` must become `if !has_card`, and `books_out < 5` must become `books_out >= 5`. Leave one
  unchanged and the chain sends that case down the wrong path, without any error.
- **Reordering a flattened chain.** Order still matters: if the fines check comes before the card check,
  someone with no card and a fine is told to pay a fine at a library they cannot use.
- **Nesting where `&&` would do.** `if a { if b { ... } }` with no `else` anywhere is one condition,
  `if a && b`, and one level less to read.
````

## Practice

The checks change the numbers and `true` or `false` in the programs' `let` lines to try every
combination, so keep those lines.

```task
id: cinema-with-adult
title: Let children in with an adult
goal: |
  The cinema's film is for ages 12 and over, but a child under 12 may come in with an adult. `~/lab/decisions/cinema` only looks at the age, and never uses `with_adult`. Give it a decision about `with_adult` for children under 12, so that it prints `Come in.` for anyone 12 or over, `Come in with your adult.` for a child under 12 with an adult, and `Sorry, this film is for 12 and over.` for a child on their own. Keep the lines `let age = 10;` and `let with_adult = true;`, and leave no warnings.
hints:
  - "The new question only matters in one place: inside the `else` block, where the age is already known to be under 12."
  - "Replace the `else` block's `println!` with an `if with_adult { ... } else { ... }` of its own."
folder: /home/learner/lab/decisions/cinema
setup: |
  @include shared/decisions-inside-decisions.sh
checks:
  - name: A 10-year-old with an adult comes in
    run: sy-run /home/learner/lab/decisions/cinema
    expect: Come in with your adult.
  - name: Every age and company gets the right answer
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/cinema age=15,with_adult=false age=12,with_adult=false age=12,with_adult=true age=11,with_adult=true age=11,with_adult=false age=5,with_adult=false
    expect: |-
      when age is 15, with_adult is false: Come in.
      when age is 12, with_adult is false: Come in.
      when age is 12, with_adult is true: Come in.
      when age is 11, with_adult is true: Come in with your adult.
      when age is 11, with_adult is false: Sorry, this film is for 12 and over.
      when age is 5, with_adult is false: Sorry, this film is for 12 and over.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/cinema
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/cinema
  cat > src/main.rs <<'RS'
  fn main() {
      let age = 10;
      let with_adult = true;

      if age >= 12 {
          println!("Come in.");
      } else {
          if with_adult {
              println!("Come in with your adult.");
          } else {
              println!("Sorry, this film is for 12 and over.");
          }
      }
  }
  RS
  cargo run
```

```task
id: flatten-cash-machine
title: Flatten the cash machine
goal: |
  `~/lab/decisions/cash_machine` decides whether to hand out money, in three levels of nesting: is the PIN correct, is there enough money in the account, and is the amount within the daily limit of 500. Rewrite it as one flat chain of `if`, `else if` and `else`, with no `if` inside another `if`'s block, that prints the same message as now for every PIN, amount and balance. Keep the three `let` lines and leave no warnings.
hints:
  - "Ask about each problem first, in the order the nested version does: the PIN, then the balance, then the limit. The money comes out in the final `else`."
  - "Turn each condition around: `pin_correct` becomes `!pin_correct`, `amount <= balance` becomes `amount > balance`."
  - "The check counts the lines that start with 8 or more spaces and then `if` or `} else if`, which only a nested `if` has."
folder: /home/learner/lab/decisions/cash_machine
setup: |
  @include shared/decisions-inside-decisions.sh
checks:
  - name: The money comes out for 60 from a balance of 200
    run: sy-run /home/learner/lab/decisions/cash_machine
    expect: Take your 60.
  - name: Every PIN, amount and balance gets the same message as before
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/cash_machine pin_correct=false,amount=60,balance=200 pin_correct=false,amount=900,balance=100 pin_correct=true,amount=200,balance=200 pin_correct=true,amount=201,balance=200 pin_correct=true,amount=600,balance=300 pin_correct=true,amount=500,balance=900 pin_correct=true,amount=501,balance=900
    expect: |-
      when pin_correct is false, amount is 60, balance is 200: Wrong PIN.
      when pin_correct is false, amount is 900, balance is 100: Wrong PIN.
      when pin_correct is true, amount is 200, balance is 200: Take your 200.
      when pin_correct is true, amount is 201, balance is 200: Not enough money in the account.
      when pin_correct is true, amount is 600, balance is 300: Not enough money in the account.
      when pin_correct is true, amount is 500, balance is 900: Take your 500.
      when pin_correct is true, amount is 501, balance is 900: That is over the daily limit of 500.
  - name: No if is nested inside another (lines with 8 or more spaces, then if)
    run: grep -c -E '^ {8,}(\} else )?if ' /home/learner/lab/decisions/cash_machine/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/cash_machine
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/cash_machine
  cat > src/main.rs <<'RS'
  fn main() {
      let pin_correct = true;
      let amount = 60;
      let balance = 200;

      if !pin_correct {
          println!("Wrong PIN.");
      } else if amount > balance {
          println!("Not enough money in the account.");
      } else if amount > 500 {
          println!("That is over the daily limit of 500.");
      } else {
          println!("Take your {amount}.");
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **nested decision**: an `if` inside the block of another `if` or `else`; its question is only asked on that path.
- **inner** and **outer**: the decision inside, and the one around it.
- **level**: how deep a block is nested; each level is indented four more spaces.
- **delimiter**: a mark that opens or closes something, such as `{` and `}`.
- **flattening**: rewriting nested decisions as one chain with no `if` inside another.
- **opposite condition**: the condition that is true exactly when another is false, such as `>=` for `<`, or `!has_card` for `has_card`.
