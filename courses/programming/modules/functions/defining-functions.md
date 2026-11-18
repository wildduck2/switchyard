---
id: defining-functions
title: Defining and calling a function
summary: Give a piece of code a name with `fn`, run it from anywhere in the program by calling that name, and follow the program as it jumps into the function and back. Then leave notes for the next reader with comments.
minutes: 30
objectives:
  - Define a function with `fn` and call it as many times as the program needs
  - Follow the order in which a program's lines run when it calls a function
  - Name functions in snake case, and read the error and the warnings rustc gives about calls
  - Explain code to its next reader with `//`, `///` and `//!` comments
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: The Rust Programming Language, Comments
    url: https://doc.rust-lang.org/book/ch03-04-comments.html
  - title: Rust by Example, Functions
    url: https://doc.rust-lang.org/rust-by-example/fn.html
  - title: The rustc error index, E0425
    url: https://doc.rust-lang.org/error_codes/E0425.html
resources:
  - title: The Rust Reference, Comments
    url: https://doc.rust-lang.org/reference/comments.html
    kind: reference
    note: Every kind of comment Rust has, with the exact rules for the doc comments `///` and `//!`.
  - title: Rustlings, functions exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/02_functions
    kind: lab
    note: Five small broken programs about functions to fix, in the same style as this module's tasks.
---

## The same four lines, again and again

A shop's receipt has a line of dashes above the shop's name, under it, under the list of items and under the total.
That is the same line in four places. If the shop decides the line should be made of `=` signs, you have to find and
change all four, and the day you miss one, the receipt looks wrong. Programmers solve this with a function: write the
line once, give it a name, and use the name wherever the line is needed.

## What a function is

You met the word in [[what-programming-is]]: a **function** is a piece of code with a name. Writing the code and
giving it its name is called **defining** the function, and the code you write is its **definition**. Running the
function's code by its name is called **calling** it, and the line that does it is a **call**. You define a function
once and call it as many times as you like.

A recipe book works the same way. A lasagne recipe does not explain how to make white sauce in the middle of its
steps; it says "make the white sauce (page 12)". Page 12 is the definition, written once. "Make the white sauce" is a
call, and any recipe that needs the sauce can make the same call.

You have been writing a function since your first program: `main`. When you run a program, Rust calls `main` for you,
and the program ends when `main` reaches its last line. Now you write functions of your own and call them from `main`.

Here are the parts of a definition and of a call:

```text
fn print_rule() {                     the word fn, the function's name, then ( )
    println!("---------------");      the body: the code a call runs
}                                     the body ends at the closing bracket

print_rule();                         a call: the name, then ( ), then ;
```

- `fn` is a keyword, like `let` in [[variables-and-state]]: a word Rust keeps for one job. `fn` starts a definition.
- `print_rule` is the name you chose. A call has to spell it exactly the same way.
- The **parentheses** `( )`, the round brackets after the name, are empty here. In the next lesson they hold values
  handed to the function.
- The curly brackets `{ }` hold the function's body: the lines that run each time the function is called. The body is
  a block, like the blocks you met in [[expressions-and-operators]].

## The receipt, without a function

Make a project for this lesson's examples. `mkdir -p` makes the folder `lab/functions` in your home folder, along with
`lab` if it is not there yet, and prints nothing:

```console runnable
$ mkdir -p /home/learner/lab/functions
$ cd /home/learner/lab/functions
$ cargo new receipt
    Creating binary (application) `receipt` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd receipt
```

Open `src/main.rs` from the `receipt` folder in the editor and replace what is there with this receipt:

```rust
fn main() {
    println!("---------------");
    println!("Corner Shop");
    println!("---------------");
    println!("Milk       1.20");
    println!("Bread      2.10");
    println!("Apples     0.95");
    println!("---------------");
    println!("Total      4.25");
    println!("---------------");
}
```

```console runnable
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/receipt`
---------------
Corner Shop
---------------
Milk       1.20
Bread      2.10
Apples     0.95
---------------
Total      4.25
---------------
```

It works, and the dashes appear in four places in the code, just as they do on the paper.

## The receipt, with a function

Now the same receipt with the line of dashes in a function named `print_rule`. Replace `src/main.rs` with this:

```rust
fn main() {
    print_rule();
    println!("Corner Shop");
    print_rule();
    println!("Milk       1.20");
    println!("Bread      2.10");
    println!("Apples     0.95");
    print_rule();
    println!("Total      4.25");
    print_rule();
}

fn print_rule() {
    println!("---------------");
}
```

```console runnable
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/receipt`
---------------
Corner Shop
---------------
Milk       1.20
Bread      2.10
Apples     0.95
---------------
Total      4.25
---------------
```

The output is exactly the same. What changed is the code:

- `fn print_rule() { ... }`, below `main`, is the definition. Its body is one line, the `println!` that draws the rule.
- Each `print_rule();` in `main` is a call. It runs the body of `print_rule`, which prints the dashes.
- `print_rule` is defined after `main`, and `main` calls it anyway. The compiler reads the whole file before it builds
  the program, so a function can be defined above or below the code that calls it. Most Rust programs put `main`
  first, so a reader sees what the program does before the details.
- The dashes are written once. To change the rule to `=` signs, you change one line, and all four rules change.

## Following the program as it runs

In [[what-programming-is]] you met the flow of control, the order in which a program's lines run. An `if` changes it
by skipping lines, and a loop by running them again. A call changes it in a new way. When the program reaches a call,
it jumps to the first line of the function's body, runs the body to the end, then comes back and carries on with the
line after the call. Here are the first steps of the receipt, numbered in the order they happen:

```text
  in main                               in print_rule
  -------                               -------------
  1. print_rule();          ------->    2. println!("---------------");
                            <-------       end of the body: go back to main
  3. println!("Corner Shop");
  4. print_rule();          ------->    5. println!("---------------");
                            <-------       end of the body: go back to main
  6. println!("Milk       1.20");
```

Every call is a trip there and back. `main` waits while `print_rule` runs, and carries on from where it was when
`print_rule` is done.

## A function can call another function

The body of a function can call other functions too. The top of the receipt, a rule, the shop's name and another
rule, is one job of its own, so here it is in a function named `print_header`, which calls `print_rule` twice. The rule
is now made of `=` signs, changed in one place:

```rust
//! Prints the receipt for one shopping trip at the corner shop.

fn main() {
    print_header();
    println!("Milk       1.20");
    println!("Bread      2.10");
    println!("Apples     0.95");
    print_rule();
    // the total is worked out by hand for now
    println!("Total      4.25");
    print_rule();
}

/// Prints the shop's name between two rules.
fn print_header() {
    print_rule();
    println!("Corner Shop");
    print_rule();
}

/// Prints a line as wide as the receipt.
fn print_rule() {
    println!("===============");
}
```

```console runnable
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/receipt`
===============
Corner Shop
===============
Milk       1.20
Bread      2.10
Apples     0.95
===============
Total      4.25
===============
```

The first line of `main` calls `print_header`. Its body calls `print_rule`, which prints the first rule and goes back
to `print_header`, which prints the name, calls `print_rule` again, and then goes back to `main`. Only then does `main`
print the milk. A call inside a call is a trip inside a trip: the program always comes back the way it went. The
lesson on the call stack, later in this module, draws how the computer keeps track of the way back.

## Comments: notes for the next reader

The new program has three comments. You met comments in [[variables-and-state]]: notes for the people reading the
code, which the compiler skips, so they change nothing about what the program does. Rust has three kinds:

- `// the total is worked out by hand for now` is the kind you already know. It starts at `//` and runs to the end of
  the line. Use it for a note to the reader at that spot in the code.
- `/// Prints the shop's name between two rules.` is a **doc comment**, short for documentation comment. It has three
  slashes and goes on the line just above a function, and it describes that function: what it does and what it is for.
  The editor shows it when you hold the mouse pointer over the function's name, anywhere it is called, so the reader
  does not have to go and find the definition. In [[organizing-code]] you turn these comments into web pages.
- `//! Prints the receipt for one shopping trip at the corner shop.` is a doc comment too, with `//!`, and it sits at
  the top of the file. It describes the whole file it is in, here the whole program, so it is the first thing a new
  reader sees.

A good comment says what the code is for, or why it is the way it is: things the reader cannot see in the code. A
comment that repeats the code, such as `// print the rule` above `print_rule();`, only gives the reader more to read.

## Naming a function

Functions are named in snake case, the style you use for variables since [[variables-and-state]]: all lowercase,
with an underscore `_` between the words, as in `print_rule` and `print_header`. Choose a name that says what the
function does, usually starting with a verb: `print_header` tells you what a call does without opening the
definition.

The compiler checks the style. Here is the receipt with the function named `printRule`, in the style some other
languages use:

```rust
fn main() {
    printRule();
    println!("Corner Shop");
}

fn printRule() {
    println!("---------------");
}
```

```console
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions/receipt)
warning: function `printRule` should have a snake case name
 --> src/main.rs:6:4
  |
6 | fn printRule() {
  |    ^^^^^^^^^ help: convert the identifier to snake case: `print_rule`
  |
  = note: `#[warn(non_snake_case)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: `receipt` (bin "receipt") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/receipt`
---------------
Corner Shop
```

This is a warning, as in [[variables-and-state]]: the code is allowed, but the compiler thinks it is probably not
what you want. The program still builds and runs, and prints its two lines at the end. The warning points at line 6,
column 4, where the name is, and its help line gives the name to use instead. "Identifier" is the word for a name
you chose, which you met in the same module. [[errors-and-debugging]] has a lesson on warnings; for now, fix each
one, because a program with no warnings is one where a new warning stands out.

## Check yourself

```rust
fn main() {
    println!("Pack the bag");
    check_tickets();
    println!("Leave the house");
}

fn check_tickets() {
    println!("Tickets: yes");
}
```

```quiz
id: predict-one-call
question: What does the program above print?
options:
  - text: "`Pack the bag`, then `Tickets: yes`, then `Leave the house`"
    correct: true
  - text: "`Pack the bag`, then `Leave the house`, then `Tickets: yes`"
    why: The call runs the body of `check_tickets` straight away, before `main` goes on to its next line.
  - text: "`Tickets: yes`, then `Pack the bag`, then `Leave the house`"
    why: A program starts at `main`, not at the first function in the file. `check_tickets` runs when it is called.
explain: The call jumps into `check_tickets`, prints its line, and comes back to the line after the call.
```

```rust
fn main() {
    println!("Boil the water");
    println!("Pour the tea");
}

fn add_milk() {
    println!("Add the milk");
}
```

```quiz
id: predict-never-called
question: What does the program above print when you run it?
options:
  - text: "`Boil the water`, then `Pour the tea`, and rustc warns that `add_milk` is never used"
    correct: true
  - text: "`Boil the water`, then `Pour the tea`, then `Add the milk`"
    why: Defining a function does not run it. Its body runs only when something calls it, and nothing does.
  - text: Nothing, because the program does not build
    why: A function nobody calls is allowed. rustc warns about it and builds the program anyway.
explain: "The warning is \"function `add_milk` is never used\". A definition is only a recipe; a call is what cooks it."
```

```rust
fn main() {
    for day in 1..=3 {
        println!("Day {}", day);
        water_plants();
    }
    println!("Done");
}

fn water_plants() {
    println!("Water the plants");
}
```

```quiz
id: predict-call-in-a-loop
question: How many lines does the program above print?
options:
  - text: "7"
    correct: true
  - text: "4"
    why: "`water_plants()` is inside the loop, so it is called once on every turn, three times in all."
  - text: "6"
    why: "Three `Day` lines and three `Water the plants` lines are 6, and `Done` after the loop makes 7."
explain: "`Day 1`, `Water the plants`, `Day 2`, `Water the plants`, `Day 3`, `Water the plants`, `Done`: a call in a loop runs on every turn."
```

```rust
fn main() {
    lay_table();
    lay_table();
}

fn lay_table() {
    println!("plate");
    lay_cutlery();
}

fn lay_cutlery() {
    println!("knife");
    println!("fork");
}
```

```quiz
id: predict-call-in-a-call
question: What does the program above print?
options:
  - text: "`plate`, `knife`, `fork`, `plate`, `knife`, `fork`"
    correct: true
  - text: "`plate`, `plate`, `knife`, `fork`"
    why: Each call of `lay_table` runs its whole body, and its body includes the call of `lay_cutlery`.
  - text: "`plate`, `knife`, `fork`"
    why: "`main` calls `lay_table` twice, and each call runs the whole body again."
explain: Each of the two calls of `lay_table` prints `plate` and then calls `lay_cutlery`, which prints two lines.
```

```mistakes
- **A name spelled differently in the call.** Calling `print_rul();` when the function is `print_rule` is error
  `E0425`, "cannot find function `print_rul` in this scope". "In this scope" means "from here"; the lesson on where a
  name lives explains it. rustc also points at the function it thinks you meant, with "help: a function with a similar
  name exists".
- **A call without parentheses.** `print_rule;` names the function but does not call it. The program builds, nothing is
  printed for that line, and rustc warns "path statement with no effect". A call always ends in `()`.
- **A definition without `fn`.** `print_rule() { ... }` on its own is the error "missing `fn` for function
  definition", with "help: add `fn` here to parse `print_rule` as a function".
- **A function you forgot to call.** Its output never appears, and rustc warns "function `add_milk` is never used".
  Read that warning as a question: did you mean to call it somewhere?
- **A name in the wrong style.** `fn printRule()` builds, with the warning "function `printRule` should have a snake
  case name". Rename it to what the help line suggests, and rename every call too.
```

## Practice

The **Prepare the sandbox for this task** button on each task makes its project in `~/lab/functions`, if it is not
there yet: `ticket` and `labels`. Press it, then **Open in the editor** to open the project.

```task
id: fix-the-ticket
title: Fix the ticket printer
goal: |
  `~/lab/functions/ticket` prints a train ticket with a border above the title, one under the journey and one at the bottom. It does not build, and once it does, the bottom border is missing. Fix both calls so that it prints exactly this, with no warnings:

  ```text
  +------------------+
  Return ticket
  Riverside to Hilltop
  +------------------+
  Adult      12.40
  +------------------+
  ```
hints:
  - "Run `cargo run` in the project and read the first error: rustc names the call it cannot find, and suggests the function it thinks you meant."
  - "Once it builds, read the warning. A call is the name followed by `()`."
folder: /home/learner/lab/functions/ticket
setup: |
  @include shared/defining.sh
checks:
  - name: The program prints the ticket with three borders
    run: sy-run /home/learner/lab/functions/ticket
    expect: |-
      +------------------+
      Return ticket
      Riverside to Hilltop
      +------------------+
      Adult      12.40
      +------------------+
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/ticket
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/ticket
  cat > src/main.rs <<'RS'
  fn main() {
      print_border();
      println!("Return ticket");
      println!("Riverside to Hilltop");
      print_border();
      println!("Adult      12.40");
      print_border();
  }

  fn print_border() {
      println!("+------------------+");
  }
  RS
  cargo run
```

```task
id: one-return-address
title: Write the return address once
goal: |
  `~/lab/functions/labels` prints two parcel labels, and the shop's return address, three lines starting with `From: Corner Shop`, is written out twice. Move those three lines into a function named `print_return_address`, with a `///` doc comment on the line above it that says what it prints, and call it in both places. The output must stay exactly the same, with no warnings.
hints:
  - "Start with the definition below `main`: `fn print_return_address() {`, the three `println!` lines, then `}`."
  - "Replace each group of three lines in `main` with one call, `print_return_address();`."
  - "The doc comment is one line that starts with `///`, right above the `fn` line."
folder: /home/learner/lab/functions/labels
setup: |
  @include shared/defining.sh
checks:
  - name: The program prints the same two labels from two calls of print_return_address, with no warnings
    run: |
      @include shared/warns.sh
      sy-run /home/learner/lab/functions/labels
      grep -c '^ *print_return_address();' /home/learner/lab/functions/labels/src/main.rs
      warns /home/learner/lab/functions/labels
    expect: |-
      Parcel 1 of 2
      From: Corner Shop
      12 Station Road
      Hilltop
      Parcel 2 of 2
      From: Corner Shop
      12 Station Road
      Hilltop
      2
      no warnings
  - name: "print_return_address is defined once, with a /// doc comment on the line above, and the address is written once"
    run: |
      grep -c 'fn print_return_address()' /home/learner/lab/functions/labels/src/main.rs
      grep -B1 'fn print_return_address' /home/learner/lab/functions/labels/src/main.rs | grep -c '^///'
      grep -c 'Station Road' /home/learner/lab/functions/labels/src/main.rs
    expect: |-
      1
      1
      1
solution: |
  cd /home/learner/lab/functions/labels
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Parcel 1 of 2");
      print_return_address();
      println!("Parcel 2 of 2");
      print_return_address();
  }

  /// Prints the shop's address, where a parcel goes back to if it cannot be delivered.
  fn print_return_address() {
      println!("From: Corner Shop");
      println!("12 Station Road");
      println!("Hilltop");
  }
  RS
  cargo run
```

## Words from this lesson

- **function**: a piece of code with a name, which runs each time something calls it.
- **define**: write a function's code and give it its name; what you write is its **definition**.
- **call**: run a function by writing its name and `()`; the line that does it is a call.
- **parentheses**: the round brackets `( )` after a function's name, in its definition and in every call.
- **doc comment**: a comment that describes the code it belongs to: `///` above a function, or `//!` at the top of a
  file for the whole file.
