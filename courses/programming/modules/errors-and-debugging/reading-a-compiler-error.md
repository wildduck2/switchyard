---
id: reading-a-compiler-error
title: Reading a compiler error
summary: "When the compiler refuses a program, it says what is wrong, where, and often how to fix it. This lesson takes a rustc error apart line by line, shows the errors beginners meet first, and gives you a routine that gets from any error to the fix."
minutes: 35
objectives:
  - Name every part of a rustc error, from its code to its help lines
  - Go from an error's location and labels to the line that needs changing
  - Fix several errors in order, rebuilding after each, and look up an error code
sources:
  - title: Rust compiler error index
    url: https://doc.rust-lang.org/error_codes/
  - title: "Error code E0384"
    url: https://doc.rust-lang.org/error_codes/E0384.html
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
resources:
  - title: "Error code E0308"
    url: https://doc.rust-lang.org/error_codes/E0308.html
    kind: reference
    note: The long explanation of "mismatched types", the error you will meet most often.
  - title: "Error code E0425"
    url: https://doc.rust-lang.org/error_codes/E0425.html
    kind: reference
    note: What "cannot find value in this scope" means, with the usual causes.
---

## When the compiler says no

You change one line, run `cargo run`, and the terminal fills with text instead of your program's output. It is easy to feel told off. It is better to read it as a report from a careful colleague: the compiler checked every line of your program before running any of it, found something that cannot work, and wrote down exactly where it is and what it thinks you meant.

A **compile error** is a problem the compiler finds while it turns your source code into a program. When there is one, no program is made, so nothing runs. That is different from a problem that happens while the program runs, which you will meet in the lesson on panics. Rust's compiler is called **rustc**; Cargo runs it for you.

To try any example here, make a project for it in `~/lab/errors-and-debugging` with `cargo new`, as you did in [[what-programming-is]], and put the code in its `src/main.rs`.

## The parts of an error

This program should put 5 coins in a jar each day for three days:

```rust
fn main() {
    let coins = 0;
    for day in 1..=3 {
        coins = coins + 5;
        println!("day {}: {} coins", day, coins);
    }
}
```

```console
$ cargo run
   Compiling savings_jar v0.1.0 (/home/learner/lab/errors-and-debugging/savings_jar)
error[E0384]: cannot assign twice to immutable variable `coins`
 --> src/main.rs:4:9
  |
2 |     let coins = 0;
  |         ----- first assignment to `coins`
3 |     for day in 1..=3 {
4 |         coins = coins + 5;
  |         ^^^^^^^^^^^^^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
2 |     let mut coins = 0;
  |         +++

For more information about this error, try `rustc --explain E0384`.
error: could not compile `savings_jar` (bin "savings_jar") due to 1 previous error
```

Every rustc error has the same parts, in the same order. Read them top to bottom:

1. **`error[E0384]`**: the word `error`, and an **error code** in square brackets. The code is a short name for this kind of mistake; every error with the code E0384 is the same kind.
2. **The message**, after the colon: "cannot assign twice to immutable variable `coins`". Words in backticks are names from your code.
3. **The location**, after `-->`: `src/main.rs:4:9` is a file, a line number and a column number. A **column** counts characters from the left edge of the line, so column 9 is the 9th character of line 4, the `c` of `coins` after eight spaces.
4. **Your code**, with line numbers down the left side and a `|` after them. rustc shows only the lines that matter; here lines 2 to 4.
5. **Labels**, under the code. A row of `^` marks the place the error is about, and its text says what is wrong there. A row of `-` marks another place that explains it: here, line 2, where `coins` got its first value.
6. **`help:`**, a suggested fix, shown as the changed line. The `+++` under it marks the characters to add: `mut`.
7. The last two lines: how to read more about the code, and how many errors stopped the build.

```text
 --> src/main.rs:4:9
     ─────┬───── ┬ ┬
          │      │ └─ column 9
          │      └─── line 4
          └────────── the file
```

The help is right this time. As [[variables-and-state]] showed, a variable cannot change unless it is declared with `mut`. Add it, and the program builds and runs:

```console
$ cargo run
   Compiling savings_jar v0.1.0 (/home/learner/lab/errors-and-debugging/savings_jar)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/savings_jar`
day 1: 5 coins
day 2: 10 coins
day 3: 15 coins
```

## Errors you will meet early

A function that should give back a value, with one character too many:

```rust
fn total_cost(price: u32, count: u32) -> u32 {
    price * count;
}

fn main() {
    println!("3 tickets cost {}", total_cost(12, 3));
}
```

```console
$ cargo run
   Compiling tickets v0.1.0 (/home/learner/lab/errors-and-debugging/tickets)
error[E0308]: mismatched types
 --> src/main.rs:1:42
  |
1 | fn total_cost(price: u32, count: u32) -> u32 {
  |    ----------                            ^^^ expected `u32`, found `()`
  |    |
  |    implicitly returns `()` as its body has no tail or `return` expression
2 |     price * count;
  |                  - help: remove this semicolon to return this value

For more information about this error, try `rustc --explain E0308`.
error: could not compile `tickets` (bin "tickets") due to 1 previous error
```

E0308, **mismatched types**: a value of one type is where another type must be. The `^^^` under `u32` says the function promised a `u32` and found `()`, the empty value. The semicolon turned `price * count` into a statement, and a body that ends in a statement gives back `()`, as [[expressions-and-operators]] explained. The help points at the very character to remove. Notice that the `-->` location is line 1, but the fix is on line 2: the location is where rustc noticed the problem, and the labels lead you to the cause.

A misspelled name, and a call with too few arguments:

```rust
fn total_cost(price: u32, count: u32) -> u32 {
    price * count
}

fn main() {
    let price = 12;
    println!("3 tickets cost {}", total_cost(prise, 3));
    println!("4 tickets cost {}", total_cost(price));
}
```

```console
$ cargo run
   Compiling tickets v0.1.0 (/home/learner/lab/errors-and-debugging/tickets)
error[E0425]: cannot find value `prise` in this scope
 --> src/main.rs:7:46
  |
7 |     println!("3 tickets cost {}", total_cost(prise, 3));
  |                                              ^^^^^
  |
help: a local variable with a similar name exists
  |
7 -     println!("3 tickets cost {}", total_cost(prise, 3));
7 +     println!("3 tickets cost {}", total_cost(price, 3));
  |

error[E0061]: this function takes 2 arguments but 1 argument was supplied
 --> src/main.rs:8:35
  |
8 |     println!("4 tickets cost {}", total_cost(price));
  |                                   ^^^^^^^^^^------- argument #2 of type `u32` is missing
  |
note: function defined here
 --> src/main.rs:1:4
  |
1 | fn total_cost(price: u32, count: u32) -> u32 {
  |    ^^^^^^^^^^             ----------
help: provide the argument
  |
8 |     println!("4 tickets cost {}", total_cost(price, /* u32 */));
  |                                                   +++++++++++

Some errors have detailed explanations: E0061, E0425.
For more information about an error, try `rustc --explain E0061`.
error: could not compile `tickets` (bin "tickets") due to 2 previous errors
```

- **E0425**, "cannot find value `prise` in this scope": no variable with that name can be seen from this line. The help shows the line twice: the line starting `-` is how it is now, and the line starting `+` is how it would be after the fix.
- **E0061**: `total_cost` takes two arguments and got one. A **`note:`** adds a fact that helps; here it shows where the function is defined and marks the parameter that is missing, `count: u32`.
- The help writes `/* u32 */` where the missing argument goes. rustc knows its type, not its value: you decide what it is. For 4 tickets it is `4`.

The same E0425 appears when a name exists but lives in a block the line cannot see, as in the lesson on scope in [[functions]]:

```rust
fn main() {
    let width = 4;
    if width > 3 {
        let area = width * width;
    }
    println!("area: {}", area);
}
```

```console
$ cargo run
   Compiling quiz v0.1.0 (/home/learner/lab/errors-and-debugging/quiz)
error[E0425]: cannot find value `area` in this scope
 --> src/main.rs:6:26
  |
6 |     println!("area: {}", area);
  |                          ^^^^
  |
help: the binding `area` is available in a different scope in the same function
 --> src/main.rs:4:13
  |
4 |         let area = width * width;
  |             ^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `quiz` (bin "quiz") due to 1 previous error
```

A **binding** is rustc's word for a name given to a value with `let`. `area` ends at the `}` of the `if`, so line 6 cannot see it.

### Syntax errors

**Syntax** is the grammar of a language: where the semicolons, brackets and keywords go. A syntax error has no code, because rustc stops before it understands what the program means:

```rust
fn main() {
    let celsius = 20
    let fahrenheit = celsius * 9 / 5 + 32;
    println!("{} C is {} F", celsius, fahrenheit);
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/errors-and-debugging/thermometer)
error: expected `;`, found keyword `let`
 --> src/main.rs:2:21
  |
2 |     let celsius = 20
  |                     ^ help: add `;` here
3 |     let fahrenheit = celsius * 9 / 5 + 32;
  |     --- unexpected token

error: could not compile `thermometer` (bin "thermometer") due to 1 previous error
```

rustc read on past the end of line 2, looking for a `;`, and found the `let` of line 3 instead. A **delimiter** is a character that opens or closes something, such as `(` and `)` or `{` and `}`. One left open is found only at the end of the file:

```rust
fn main() {
    for celsius in 0..=2 {
        let fahrenheit = celsius * 9 / 5 + 32;
        println!("{} C is {} F", celsius, fahrenheit);
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/errors-and-debugging/thermometer)
error: this file contains an unclosed delimiter
 --> src/main.rs:5:3
  |
1 | fn main() {
  |           - unclosed delimiter
2 |     for celsius in 0..=2 {
  |                          - this delimiter might not be properly closed...
...
5 | }
  | -^
  | |
  | ...as it matches this but it has different indentation

error: could not compile `thermometer` (bin "thermometer") due to 1 previous error
```

The location is the very end of the file, which is not where the mistake is. The labels show where it is: the `{` of the `for` on line 2 "might not be properly closed", because the only `}` left is indented like `fn main`, not like the `for`. `...` stands for lines rustc left out.

### A long error

Some errors print far more than you need:

```rust
fn main() {
    let celsius = 21.5;
    let fahrenheit = celsius * 9 / 5 + 32;
    println!("{} C is {} F", celsius, fahrenheit);
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/errors-and-debugging/thermometer)
error[E0277]: cannot multiply `{float}` by `{integer}`
 --> src/main.rs:3:30
  |
3 |     let fahrenheit = celsius * 9 / 5 + 32;
  |                              ^ no implementation for `{float} * {integer}`
  |
  = help: the trait `Mul<{integer}>` is not implemented for `{float}`
  = help: the following other types implement trait `Mul<Rhs>`:
            `&f128` implements `Mul<f128>`
            `&f128` implements `Mul`
            `&f16` implements `Mul<f16>`
            `&f16` implements `Mul`
            `&f32` implements `Mul<f32>`
            `&f32` implements `Mul`
            `&f64` implements `Mul<f64>`
            `&f64` implements `Mul`
          and 57 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `thermometer` (bin "thermometer") due to 1 previous error
```

The first three lines say it all: `{float}` is a decimal number and `{integer}` a whole number, written in braces because rustc has not picked their exact types yet, and Rust does not multiply one by the other. Write the whole numbers as decimals, `9.0`, `5.0` and `32.0`. The `= help:` lines below talk about traits, which you will meet in [[functions-as-values]]; you can skip them for now. When an error is long, the message, the location and the `^` label are the part to read first.

## One mistake, many errors

The number of errors is not the number of mistakes:

```rust
fn main() {
    let mut totl = 0;
    for day in 1..=3 {
        total = total + day * 10;
    }
    println!("rain this week: {} mm", total);
}
```

```console
$ cargo run
   Compiling rain v0.1.0 (/home/learner/lab/errors-and-debugging/rain)
error[E0425]: cannot find value `total` in this scope
 --> src/main.rs:4:9
  |
4 |         total = total + day * 10;
  |         ^^^^^
  |
help: a local variable with a similar name exists
  |
4 -         total = total + day * 10;
4 +         totl = total + day * 10;
  |
help: you might have meant to introduce a new binding
  |
4 |         let total = total + day * 10;
  |         +++

error[E0425]: cannot find value `total` in this scope
 --> src/main.rs:4:17
  |
4 |         total = total + day * 10;
  |                 ^^^^^
  |
help: a local variable with a similar name exists
  |
4 -         total = total + day * 10;
4 +         total = totl + day * 10;
  |

error[E0425]: cannot find value `total` in this scope
 --> src/main.rs:6:39
  |
6 |     println!("rain this week: {} mm", total);
  |                                       ^^^^^
  |
help: a local variable with a similar name exists
  |
6 -     println!("rain this week: {} mm", total);
6 +     println!("rain this week: {} mm", totl);
  |

For more information about this error, try `rustc --explain E0425`.
error: could not compile `rain` (bin "rain") due to 3 previous errors
```

Three errors, one typo on line 2. The helps would rename all three uses to `totl`, which builds but keeps a misspelled name. The better fix is one change: spell the declaration `total`. A help is the compiler's best guess; you know what the program is for, so you decide.

```console
$ cargo run
   Compiling rain v0.1.0 (/home/learner/lab/errors-and-debugging/rain)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/rain`
rain this week: 60 mm
```

## A routine for any error

1. Scroll up to the **first** `error`. Later errors are often caused by earlier ones.
2. Read the message and the code.
3. Go to the location, then follow the labels: the `^` and every `-`.
4. Read the help and note, and decide whether the fix they suggest is what you meant.
5. Change one thing, then run `cargo run` again. Fixing one error can make others disappear, or let rustc reach a part of the program it could not check before, so new ones may appear.

To read the long explanation of a code, with examples of the mistake and its fix, run `rustc --explain` and the code:

````console
$ rustc --explain E0384
An immutable variable was reassigned.

Erroneous code example:

```
fn main() {
    let x = 3;
    x = 5; // error, reassignment of immutable variable
}
```

By default, variables in Rust are immutable. To fix this error, add the keyword
`mut` after the keyword `let` when declaring the variable. For example:

```
fn main() {
    let mut x = 3;
    x = 5;
}
```

Alternatively, you might consider initializing a new variable: either with a new
bound name or (by [shadowing]) with the bound name of your existing variable.
For example:

[shadowing]: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html#shadowing

```
fn main() {
    let x = 3;
    let x = 5;
}
```
````

In the terminal it opens in a **pager**, a viewer for long text: the arrow keys scroll, and <kbd>q</kbd> quits back to the prompt. The same explanations are on the web in the Rust compiler error index, linked at the end of this lesson, one page per code.

```command
id: explain-e0425
question: Type the command that shows the long explanation of error code E0425.
accept: [rustc --explain E0425]
pattern: '^rustc --explain E0425$'
placeholder: rustc …
explain: "`rustc --explain` takes the code with its `E`. Press `q` to leave the pager."
```

## Check yourself

```quiz
id: error-location
question: "An error's location is `--> src/main.rs:12:5`. What is the 5?"
options:
  - text: The column, the 5th character of line 12
    correct: true
  - text: The number of errors in the file
    why: "The count is on the last line: `due to 1 previous error`."
  - text: The error code
    why: "The code is in the first line, in square brackets: `error[E0384]`."
explain: "A location is file, line and column, always in that order."
```

```quiz
id: label-kinds
question: "Under the code in an error, what is the difference between a row of `^` and a row of `-`?"
options:
  - text: "`^` marks the place the error is about; `-` marks another place that helps explain it"
    correct: true
  - text: "`^` marks an error and `-` marks a warning"
    why: "Warnings and errors use the same labels. The first line says which one you have."
  - text: "`-` marks code to delete"
    why: "Code to delete is shown in a help, on a line that starts with `-` after the line number."
explain: "In E0384 the `^` is the second assignment and the `-` is the first one, on line 2."
```

Here are two short programs. Trace each by hand before you answer.

```rust
fn main() {
    let coins = 5;
    let coins = coins + 5;
    println!("{}", coins);
}
```

```quiz
id: predict-shadow
question: "What happens when you run the program above with `cargo run`?"
options:
  - text: "It prints `10`"
    correct: true
  - text: "error[E0384]: cannot assign twice to immutable variable"
    why: "The second line starts with `let`: it makes a new variable that shadows the first, so nothing is assigned twice."
  - text: "It prints `5`"
    why: "The second `coins` is the first one plus 5, and `println!` uses the newest `coins`."
explain: "Shadowing with a new `let` is not changing a variable, as [[variables-and-state]] showed."
```

```rust
fn half(n: u32) -> u32 {
    n / 2
}

fn main() {
    let cake = 12;
    println!("{}", half(half(cake)) + 1);
}
```

```quiz
id: predict-half
question: "What does the program above print?"
options:
  - text: "`4`"
    correct: true
  - text: "`7`"
    why: "That is `half(cake) + 1`. There are two calls: half of 12 is 6, and half of 6 is 3."
  - text: "error[E0308]: mismatched types"
    why: "`n / 2` has no semicolon, so it is the value the function gives back, a `u32`."
explain: "The inner call runs first: `half(12)` is 6, `half(6)` is 3, and 3 + 1 is 4."
```

```quiz
id: predict-semicolon
question: "`fn double(n: u32) -> u32 { n * 2; }` is called from `main`. What does `cargo run` do?"
options:
  - text: "It stops with error E0308, expected `u32`, found `()`, and a help to remove the semicolon"
    correct: true
  - text: "It prints double the number"
    why: "With the semicolon, `n * 2` is a statement and the body gives back `()`, so the program does not build."
  - text: "It prints `()`"
    why: "Nothing runs: a compile error means no program was made."
explain: "The last line of a body is its value only when it has no semicolon."
```

```quiz
id: many-errors
question: "A build fails with three E0425 errors, all for the name `total`. How many mistakes are there?"
options:
  - text: Maybe only one, such as a misspelled `let` where `total` should be declared
    correct: true
  - text: Exactly three, one per error
    why: "One misspelled declaration makes every use of the right name an error."
  - text: None; E0425 is a warning
    why: "It says `error`, and the build stopped."
explain: "Fix the first error, rebuild, and count again."
```

```quiz
id: first-error
question: "`cargo run` prints four errors. Which one do you fix first?"
options:
  - text: The first one printed
    correct: true
  - text: The last one, just above `could not compile`
    why: "The last ones are the most likely to be caused by an earlier mistake."
  - text: The one with the longest message
    why: "Length says nothing about the cause. The first error is usually closest to it."
explain: "Fix it, rebuild, and read the new list: the others may have gone."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes the lesson's two **packages**, Cargo's word for projects, in `~/lab/errors-and-debugging`: `steps` and `recipe`, if they are not there yet. It never replaces your work.

```task
id: close-the-block
title: Close the block
goal: |
  `~/lab/errors-and-debugging/steps` adds up a walker's steps over five days and says on which days the total has passed 5000. It does not build. Read the error, find the `{` that was never closed, and close it, so that the program prints `day 3: goal reached`, `day 4: goal reached` and `day 5: goal reached`, then `total: 11500 steps` once, at the end, with no warnings.
hints:
  - "The error's location is the end of the file. Follow the label that says `this delimiter might not be properly closed...`."
  - "Each `{` gets a `}` with the same indentation. Which block has no `}` of its own?"
  - "The `if` block ends after its `println!`. The `for` block ends before the line that prints the total."
folder: /home/learner/lab/errors-and-debugging/steps
setup: |
  @include shared/reading-errors.sh
checks:
  - name: The program builds and prints the three days and the total
    run: sy-run /home/learner/lab/errors-and-debugging/steps
    expect: |-
      day 3: goal reached
      day 4: goal reached
      day 5: goal reached
      total: 11500 steps
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/steps
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/steps
  cat > src/main.rs <<'RS'
  fn main() {
      let mut steps = 0;
      for day in 1..=5 {
          steps = steps + 2000 + day * 100;
          if steps > 5000 {
              println!("day {}: goal reached", day);
          }
      }
      println!("total: {} steps", steps);
  }
  RS
  cargo run
```

```task
id: three-errors
title: Three errors, one at a time
goal: |
  `~/lab/errors-and-debugging/recipe` scales a recipe written for 4 people up to 6 people. The build stops with three errors. Fix them in the order rustc prints them, running `cargo run` after each fix, so that the program prints `flour: 750 g`, `sugar: 300 g` and `eggs: 6`, with no warnings. Every amount is for the same 6 people.
hints:
  - "E0425 is a misspelled name. The help shows the line as it should be."
  - "E0308 says `scaled` gives back `()`. Look at the end of its last line."
  - "E0061 says an argument is missing, and the help writes `/* u32 */` where it goes. The recipe is for `people`."
folder: /home/learner/lab/errors-and-debugging/recipe
setup: |
  @include shared/reading-errors.sh
checks:
  - name: The program builds and prints the amounts for 6 people
    run: sy-run /home/learner/lab/errors-and-debugging/recipe
    expect: |-
      flour: 750 g
      sugar: 300 g
      eggs: 6
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/recipe
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/recipe
  cat > src/main.rs <<'RS'
  // the amounts are for 4 people, so each one is multiplied by people / 4
  fn scaled(amount: u32, people: u32) -> u32 {
      amount * people / 4
  }

  fn main() {
      let people = 6;
      println!("flour: {} g", scaled(500, people));
      println!("sugar: {} g", scaled(200, people));
      println!("eggs: {}", scaled(4, people));
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Reading only the last line.** `error: could not compile` says that the build failed, not why. Scroll up to the first line that starts with `error`.
- **Fixing the last error first.** Errors are printed in the order rustc found them, and later ones often follow from earlier ones. Fix the first, then run again.
- **Taking every help without thinking.** For a misspelled `let mut totl`, rustc offers `help: a local variable with a similar name exists` three times, renaming each use to `totl`. One fix to the declaration is better.
- **Looking only at the `-->` line.** For `error: this file contains an unclosed delimiter` the location is the end of the file; the `{` that was not closed is where the `-` label says `this delimiter might not be properly closed...`.
- **Mixing whole numbers and decimals.** `` error[E0277]: cannot multiply `{float}` by `{integer}` `` means one side has a decimal point and the other has not. Write `9.0`, not `9`, next to a decimal.
- **Leaving out `mut`.** `error[E0384]: cannot assign twice to immutable variable` means a variable is changed after its `let`. Add `mut` if it should change, or use a new `let` if it should not.
```

## Words from this lesson

- **compile error**: a problem the compiler finds before the program runs; no program is made until it is fixed.
- **rustc**: Rust's compiler, which Cargo runs for you.
- **error code**: the short name of a kind of error, such as `E0384`, shown in square brackets.
- **location**: the file, line and column after `-->` where rustc noticed the problem.
- **column**: how many characters from the left edge of a line a position is.
- **label**: a row of `^` (the place the error is about) or `-` (a place that explains it) under the code, with a short text.
- **help**: a suggested fix, often shown as the changed line.
- **note**: an extra fact that helps you understand an error.
- **mismatched types**: error E0308, a value of one type where another type must be.
- **binding**: rustc's word for a name given to a value with `let`.
- **syntax**: the grammar of a language, where the brackets, semicolons and keywords go.
- **delimiter**: a character that opens or closes something, such as `{` and `}`.
- **pager**: a viewer for long text in the terminal; <kbd>q</kbd> quits it.
- **package**: Cargo's word for a project, such as `steps` or `recipe`.
