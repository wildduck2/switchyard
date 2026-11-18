---
id: naming-values
title: Giving a value a name
summary: A variable is a name for a value. You make one with `let`, use it in any line after that, and choose a name that says what the value means.
minutes: 30
objectives:
  - Bind a value to a name with `let` and use the name in the lines after it
  - Say which type a variable has, and write the type yourself when you want to
  - Choose names that follow Rust's rules and say what they hold
sources:
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: Rust by Example, Variable Bindings
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings.html
  - title: The Rust Reference, Identifiers
    url: https://doc.rust-lang.org/reference/identifiers.html
  - title: Rust error codes, E0425
    url: https://doc.rust-lang.org/error_codes/E0425.html
resources:
  - title: Rust API Guidelines, Naming
    url: https://rust-lang.github.io/api-guidelines/naming.html
    kind: reference
    note: Which kinds of names Rust writes in snake_case, which in UPPER_CASE and which in CamelCase.
  - title: Rust by Example, Declare first
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings/declare.html
    kind: guide
    note: Making a name first and giving it a value later, and the error you get if you use it too early.
---

A recipe says "add the flour", not "add the 200 grams of white powder from the second shelf". Once a thing has a
name, every later step can use the name. Programs work the same way: when a value matters, you give it a name, and
every line after that uses the name instead of the value.

## A name for a value

A **variable** is a name that stands for a value. A good picture is a box with a label on it: the label is the
name, and what is inside the box is the value.

```text
  temperature
 +-----------+
 |   21.5    |
 +-----------+
```

In Rust you make a variable with a `let` **statement**. A statement is one complete instruction to the computer,
and most statements end with a semicolon.

```rust
let temperature = 21.5;
```

Read it from left to right:

- `let` is a **keyword**, a word that Rust keeps for itself and gives a fixed meaning. `let` means "make a new
  variable".
- `temperature` is the name you chose.
- `=` puts the value on its right into the box. It does not mean "is equal to", as it does in maths; it is an
  instruction, done once, when the program reaches this line.
- `21.5` is the value.
- `;` ends the statement.

Rust programmers say that `let` **binds** the name `temperature` to the value 21.5: it ties the two together, so
that from now on `temperature` means 21.5.

## Follow along

Make a project for this lesson's examples. Run this block in the terminal (`-p` makes the folder, and any folder
above it that is missing, and does nothing if it is already there):

```sh runnable
mkdir -p ~/lab/variables-and-state
cd ~/lab/variables-and-state
cargo new naming
cd naming
```

Open `src/main.rs` of the new `naming` project in the editor. For each example below, replace everything in the file
with the example, save it, and run `cargo run` in the terminal.

## Using a name

Once a variable exists, you use it by writing its name. This program describes the weather in one city:

```rust
fn main() {
    let city = "Oslo";
    let temperature = 21.5;
    let raining = false;
    println!("{city}: {temperature} degrees");
    println!("Raining: {raining}");
    println!("{} again: {} degrees", city, temperature);
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/naming`
Oslo: 21.5 degrees
Raining: false
Oslo again: 21.5 degrees
```

- The first three lines make three variables: `city` holds a piece of text, `temperature` a decimal number and
  `raining` a true-or-false value, the kinds of value you met in [[values-and-types]].
- `{city}` inside the text of a `println!` is a new way to print: write a variable's name between the curly
  brackets, and `println!` puts the variable's value there. `{city}: {temperature} degrees` becomes
  `Oslo: 21.5 degrees`.
- The last line uses the way you already know: empty `{}` in the text, and the names after the comma, in the same
  order. Both ways print the same thing; the first is easier to read when there are several values.

Each time the program meets a name, it looks in that box and uses what it finds there. `"Oslo"` is written once, on
its `let` line, and printed twice; to describe another city, you would change that one line.

## Values made from other values

The value on the right of `=` does not have to be written out. It can be worked out from other variables:

```rust
fn main() {
    let apples = 6;
    let eggs = 12;
    let items = apples + eggs;
    println!("Apples: {apples}");
    println!("Eggs: {eggs}");
    println!("Items in the bag: {items}");
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/naming`
Apples: 6
Eggs: 12
Items in the bag: 18
```

When the program reaches `let items = apples + eggs;`, it looks in the `apples` box and finds 6, looks in the
`eggs` box and finds 12, adds them (`+` adds, `-` subtracts and `*` multiplies; [[expressions-and-operators]]
covers the rest), and puts 18 in a new box called `items`.

```text
  apples         eggs           items
 +-------+      +-------+      +-------+
 |   6   |  +   |  12   |  ->  |  18   |
 +-------+      +-------+      +-------+
```

`items` holds the number 18, not the sum "apples plus eggs". It was worked out once, on its own line.

## One line after another

Rust runs the lines inside `main` in order, from the top down. A name exists only from its `let` line on, so a line
cannot use a variable that a later line makes. Here `eggs` is used one line too early:

```rust
fn main() {
    let apples = 6;
    let items = apples + eggs;
    let eggs = 12;
    println!("Items in the bag: {items}");
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
error[E0425]: cannot find value `eggs` in this scope
 --> src/main.rs:3:26
  |
3 |     let items = apples + eggs;
  |                          ^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `naming` (bin "naming") due to 1 previous error
```

Read the error from the top:

- `error[E0425]` is the error's code. Every Rust error has one, and the
  [error index](https://doc.rust-lang.org/error_codes/) explains each code with examples.
- ``cannot find value `eggs` in this scope`` is the message. A **scope** is the part of the program where a name can
  be used. On line 3, `eggs` has not been made yet, so the name means nothing there.
- `--> src/main.rs:3:26` says where: the file `src/main.rs`, line 3, the 26th character on that line.
- The `^^^^` marks underline the exact word.

The fix is to move `let eggs = 12;` above the line that uses it. The order of `let` lines is the order the boxes are
made in.

## Every variable has a type

In [[values-and-types]] you saw that every value has a type: `6` is a whole number, `21.5` a decimal, `"Oslo"`
text, `false` a true-or-false value. A variable takes the type of the value you put in it, and keeps that type for
as long as it exists.

You did not write any types above, and Rust still knew them. Working out a type from the value is called **type
inference**. A whole number on its own becomes an `i32`, and a decimal on its own an `f64`.

You can also write the type yourself, after the name and a colon. This is a **type annotation**:

```rust
fn main() {
    let eggs: u32 = 12;
    let temperature: f64 = 21.5;
    println!("{eggs} eggs, {temperature} degrees");
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/naming`
12 eggs, 21.5 degrees
```

`let eggs: u32 = 12;` reads "make a variable `eggs` of type `u32`, holding 12". A `u32` cannot be negative, which
suits a count of eggs. When the value does not fit the type you wrote, the program does not build:

```rust
fn main() {
    let eggs: u32 = 12.5;
    println!("{eggs} eggs");
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
error[E0308]: mismatched types
 --> src/main.rs:2:21
  |
2 |     let eggs: u32 = 12.5;
  |               ---   ^^^^ expected `u32`, found floating-point number
  |               |
  |               expected due to this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `naming` (bin "naming") due to 1 previous error
```

The compiler points at two places: `u32`, which is why it expected a whole number, and `12.5`, the decimal it found
instead ("floating-point number" is the compiler's name for a decimal). Write the type when it says something the
value alone does not, as here, where it says "never negative".

## Rules for names

A name in a program is also called an **identifier**. Rust's rules for one are short:

- It is made of letters, digits and underscores (`_`), and does not start with a digit: `price2` is a name,
  `2nd_place` is not.
- It has no spaces and no dashes: `first name` and `total-price` are not names. Use an underscore instead.
- Capital letters count: `total` and `Total` are two different names.
- It cannot be a keyword, such as `let` or `fn`.

On top of the rules, Rust has a **style**, a way of writing that every Rust programmer follows so that code looks the
same everywhere. Variable names are in **snake_case**: small letters, with an underscore between words, as in
`total_price` or `temperature_c`. A name that breaks the style still works, but the compiler prints a **warning**, a
message that says "this builds, but something looks wrong":

```rust
fn main() {
    let TotalPrice = 5;
    println!("{TotalPrice}");
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
warning: variable `TotalPrice` should have a snake case name
 --> src/main.rs:2:9
  |
2 |     let TotalPrice = 5;
  |         ^^^^^^^^^^ help: convert the identifier to snake case: `total_price`
  |
  = note: `#[warn(non_snake_case)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: `naming` (bin "naming") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/naming`
5
```

The program built and printed `5`, after the warning. The `help:` line even gives the name to use instead. Treat a
warning as a to-do item: this course's checks ask for programs with none.

## Names that say what they hold

The rules decide which names Rust accepts. Good names are a choice you make for the person who reads the program
next, who is often you, a week later. A name should say what the value means, and, for a measurement, its unit:

| Unclear | Clear | Why |
| --- | --- | --- |
| `t` | `temperature_c` | says what is measured, and in degrees Celsius |
| `n` | `guests` | says what is counted |
| `x2` | `price_cents` | says what it is and the unit, so nobody adds euros to cents |
| `the_number_of_eggs_we_need_to_buy` | `eggs_to_buy` | short enough to read at a glance |

Single letters are fine only where the meaning is obvious and the variable lives for two or three lines. Elsewhere,
spend a few more letters.

## A name you never use

A variable that nothing reads is usually a mistake: a value you forgot to print, or a name you misspelled later.
The compiler warns about it:

```rust
fn main() {
    let total = 5;
}
```

```console
$ cargo run
   Compiling naming v0.1.0 (/home/learner/lab/variables-and-state/naming)
warning: unused variable: `total`
 --> src/main.rs:2:9
  |
2 |     let total = 5;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_total`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `naming` (bin "naming") generated 1 warning (run `cargo fix --bin "naming" -p naming` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/naming`
```

The program ran and printed nothing, since nothing prints `total`. The help says that a name starting with `_` tells
the compiler "I know this is not used". Usually the better fix is to use the value, or to delete the line. The last
warning line mentions `cargo fix`, a command that makes the help's change for you; in this course you make each
change yourself, so that you see what it does.

## Check yourself

Each "predict the output" question shows a program. Work out what it prints by hand before you pick an answer.

```rust
fn main() {
    let apples = 6;
    let eggs = 12;
    println!("{eggs} eggs and {apples} apples");
}
```

```quiz
id: predict-two-names
question: What does the program above print?
options:
  - text: "`12 eggs and 6 apples`"
    correct: true
    why: Each name in braces is replaced by that variable's value, in the order the text names them.
  - text: "`6 eggs and 12 apples`"
    why: The values follow the names in the text, not the order of the `let` lines. `{eggs}` is 12.
  - text: "`{eggs} eggs and {apples} apples`"
    why: Inside a `println!`, a name in curly brackets is replaced by the value.
explain: "`println!` looks up each name between braces when it prints: `eggs` is 12 and `apples` is 6."
```

```rust
fn main() {
    let price = 4;
    let count = 3;
    let total = price * count;
    println!("{} x {} = {}", count, price, total);
}
```

```quiz
id: predict-made-from-others
question: What does the program above print?
options:
  - text: "`3 x 4 = 12`"
    correct: true
  - text: "`4 x 3 = 12`"
    why: "The empty braces are filled in the order of the names after the comma: `count` first, then `price`."
  - text: "`3 x 4 = price * count`"
    why: "`total` holds the result, 12, worked out on its `let` line."
explain: "`total` is 4 times 3, 12. The three `{}` take `count`, `price` and `total`, in that order."
```

```rust
fn main() {
    let city = "Lima";
    println!("city");
    println!("{city}");
}
```

```quiz
id: predict-name-or-text
question: What does the program above print?
options:
  - text: "`city`, then `Lima` on the next line"
    correct: true
  - text: "`Lima`, then `Lima` on the next line"
    why: "Without curly brackets, `city` in the text is just the four letters c, i, t, y."
  - text: "`city`, then `city` on the next line"
    why: "`{city}`, with the brackets, is replaced by the variable's value."
explain: Only a name between curly brackets is looked up. Text outside them is printed as it is.
```

```quiz
id: valid-names
question: Which of these are names Rust accepts for a variable, with no error and no warning?
options:
  - text: "`total_price`"
    correct: true
  - text: "`price2`"
    correct: true
    why: A digit is fine anywhere but at the start.
  - text: "`2nd_place`"
    why: A name cannot start with a digit.
  - text: "`total-price`"
    why: A dash is not allowed in a name; Rust reads it as a minus sign.
  - text: "`TotalPrice`"
    why: It builds, but with a warning that it should be snake_case, `total_price`.
explain: Small letters, digits and underscores, not starting with a digit, is the safe recipe.
```

```quiz
id: use-before-let
question: "A program has `let items = apples + eggs;` on line 3 and `let eggs = 12;` on line 4. What happens?"
options:
  - text: "It does not build: error E0425, cannot find value `eggs` in this scope"
    correct: true
  - text: It builds, because `eggs` is made somewhere in the program
    why: Lines run from the top down, and a name exists only from its `let` line on.
  - text: It builds, and `eggs` counts as 0 on line 3
    why: Rust has no default value for a name that does not exist yet. It stops with an error instead.
explain: Move `let eggs = 12;` above the line that uses it.
```

```quiz
id: inferred-type
question: "`let ratio = 0.75;` has no type annotation. Which type does Rust give `ratio`?"
options:
  - text: "`f64`"
    correct: true
  - text: "`i32`"
    why: "`i32` is what a whole number gets. `0.75` is a decimal."
  - text: None; the program does not build without a type
    why: Rust works the type out from the value. That is type inference.
explain: A decimal on its own is an `f64`; a whole number on its own is an `i32`.
```

## Practice

Each task has a **Prepare the sandbox for this task** button, which makes the task's project in
`~/lab/variables-and-state` if it is not there yet, and an **Open in the editor** button. Change the program in the
editor, save, and run `cargo run` in the project's folder to see what it prints before you check.

```task
id: fix-shopping-list
title: Name it before you use it
goal: |
  `~/lab/variables-and-state/shopping_list` should print a shopping list, but it does not build. Fix it so that it prints these five lines, with no warnings:

  ```text
  Shopping list
  Apples: 6
  Eggs: 12
  Lemons: 3
  Items in the bag: 21
  ```
hints:
  - "Read the first error: which name does it say it cannot find, and on which line? Where is that name made?"
  - "Once it builds, the compiler warns about a name that is not in snake_case. The `help:` line says what to call it, and every place that uses the name has to change too."
folder: /home/learner/lab/variables-and-state/shopping_list
setup: |
  @include shared/naming.sh
checks:
  - name: The program prints the shopping list
    run: sy-run /home/learner/lab/variables-and-state/shopping_list
    expect: |-
      Shopping list
      Apples: 6
      Eggs: 12
      Lemons: 3
      Items in the bag: 21
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/shopping_list
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/shopping_list
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Shopping list");
      let apples = 6;
      println!("Apples: {apples}");
      let eggs = 12;
      println!("Eggs: {eggs}");
      let lemons = 3;
      println!("Lemons: {lemons}");
      let items = apples + eggs + lemons;
      println!("Items in the bag: {items}");
  }
  RS
  cargo run
```

```task
id: name-the-recipe
title: Give the numbers names
goal: |
  `~/lab/variables-and-state/pancakes` prints a recipe with every number written straight into the text. Give each of the four numbers a name with its own `let` line (say `people`, `flour_grams`, `milk_ml` and `eggs`), and print each one through its name, so that no number is left in any `println!` line. The program must still print exactly:

  ```text
  Pancakes for 4 people
  Flour: 200 grams
  Milk: 300 millilitres
  Eggs: 2
  ```
hints:
  - "Put the four `let` lines at the top of `main`, before the first `println!`."
  - "Then replace each number in the text with its name in curly brackets: `Pancakes for {people} people`."
folder: /home/learner/lab/variables-and-state/pancakes
setup: |
  @include shared/naming.sh
checks:
  - name: The program prints the recipe
    run: sy-run /home/learner/lab/variables-and-state/pancakes
    expect: |-
      Pancakes for 4 people
      Flour: 200 grams
      Milk: 300 millilitres
      Eggs: 2
  - name: src/main.rs has at least four let lines, and no number in a println! line
    run: |
      grep -c -E '^[[:space:]]*let ' /home/learner/lab/variables-and-state/pancakes/src/main.rs
      grep 'println' /home/learner/lab/variables-and-state/pancakes/src/main.rs | grep -c -E '(^|[^A-Za-z0-9_])[0-9]'
    match: '([4-9]|[1-9][0-9])\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/pancakes
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/pancakes
  cat > src/main.rs <<'RS'
  fn main() {
      let people = 4;
      let flour_grams = 200;
      let milk_ml = 300;
      let eggs = 2;
      println!("Pancakes for {people} people");
      println!("Flour: {flour_grams} grams");
      println!("Milk: {milk_ml} millilitres");
      println!("Eggs: {eggs}");
  }
  RS
  cargo run
```

## Mistakes to watch for

```mistakes
- **Using a name before its `let` line.** Lines run from the top down. The compiler says ``error[E0425]: cannot find value `eggs` in this scope`` and underlines the use; move the `let` line above it.
- **Misspelling a name.** `{temprature}` for `temperature` is a name that was never made, so it is E0425 again, ``cannot find value `temprature` in this scope``. Here the compiler adds `help: a local variable with a similar name exists` and shows the right spelling.
- **Forgetting `let`.** `total = 5;` without `let` does not make a variable. The compiler says ``cannot find value `total` in this scope`` and suggests `help: you might have meant to introduce a new binding`, with `let` added.
- **Forgetting the semicolon.** `let apples = 6` with nothing after it is ``error: expected `;`, found `println` ``, pointing at the start of the next line, since that is where the compiler noticed. The ``help: add `;` here`` marks the real spot.
- **A space or a dash in a name.** `let first name = "Ada";` is ``error: expected one of `:`, `;`, `=`, `@`, or `|`, found `name` ``, and `let total-price = 5;` is `error: expected a pattern, found an expression`. Join the words with an underscore: `first_name`, `total_price`.
- **Starting a name with a digit.** `let 2nd_place = "Ada";` is ``error: expected identifier, found `2nd_place` ``, with `help: identifiers cannot start with a number`. Write `second_place`.
- **A sum inside the braces.** `println!("Total: {price * count}");` is ``error: invalid format string: expected `}`, found `*` ``: only a plain name goes between the braces. Make a variable for the result, or write `println!("Total: {}", price * count);`.
- **A value that does not fit the type you wrote.** `let eggs: u32 = 12.5;` is `error[E0308]: mismatched types`, ``expected `u32`, found floating-point number``. Change the value or the type, whichever is wrong.
```

## Words from this lesson

- **variable**: a name that stands for a value, like a labelled box with the value inside.
- **`let`**: the keyword that makes a new variable: `let name = value;`.
- **keyword**: a word Rust keeps for itself, with a fixed meaning, such as `let` or `fn`; it cannot be a name.
- **statement**: one complete instruction in a program; most end with `;`.
- **bind**: to tie a name to a value; `let` binds the name to the value on its right.
- **scope**: the part of a program where a name can be used.
- **type inference**: Rust working out a variable's type from its value, so you need not write it.
- **type annotation**: a type you write yourself after the name, as in `let eggs: u32 = 12;`.
- **identifier**: the compiler's word for a name: letters, digits and underscores, not starting with a digit.
- **style**: the way of writing code that every Rust programmer follows, so that code looks the same everywhere.
- **snake_case**: small letters with underscores between words, the style for Rust variable names.
- **warning**: a message from the compiler about code that builds but looks wrong; the program still runs.
