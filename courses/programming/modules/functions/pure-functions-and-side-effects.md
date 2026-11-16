---
id: pure-functions-and-side-effects
title: Pure functions and side effects
summary: Some functions only work out an answer from their arguments and hand it back; others also change something outside themselves, such as what is on the screen. Learn to tell the two apart, why the first kind is easier to trust, test and reuse, and how to keep a program's printing at its edges.
minutes: 35
objectives:
  - Say what a side effect is, and find the side effects in a function
  - Tell a pure function from one with side effects by its signature and its body
  - Turn a function that prints its answer into one that returns it, and let the caller print
  - Build a bigger answer by passing one pure function's result to another
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: Wikipedia, Pure function
    url: https://en.wikipedia.org/wiki/Pure_function
  - title: Wikipedia, Side effect (computer science)
    url: https://en.wikipedia.org/wiki/Side_effect_(computer_science)
  - title: The rustc error index, E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
resources:
  - title: Gary Bernhardt, Functional Core, Imperative Shell
    url: https://www.destroyallsoftware.com/screencasts/catalog/functional-core-imperative-shell
    kind: video
    note: The talk that named the idea of keeping pure code in the middle and side effects at the edges.
  - title: How to Design Programs
    url: https://htdp.org/
    kind: book
    note: A whole book of programs built from pure functions first, with the world added at the edges.
---

## A calculator and a printer

A calculator and a receipt printer can both multiply 3 by 1.20. The calculator shows you 3.60 and lets you go on: add
the bread, take off a discount, compare it with your budget. The printer puts 3.60 on paper, and the paper is no use
for further sums. Functions come in the same two kinds. Some hand their answer back so the program can keep working
with it; others do something to the world, such as printing, and hand back nothing. Both are needed, and a good
program keeps them apart.

## The idea: side effects and pure functions

A **side effect** is anything a function does that can be seen from outside it, other than handing back its return
value. So far you have met one: printing on the screen. Later you will meet others: reading what someone types,
reading and writing files ([[input-and-output]]), and changing a value that the caller lends the function
([[memory-and-ownership]]).

A **pure function** is a function that

1. works out its return value only from its arguments, so the same arguments always give the same result, and
2. has no side effects: calling it does nothing except hand back that result.

Many functions in this module are pure: `floor_area`, `to_fahrenheit`, `letter_grade` and `weighted_average` take
numbers, work out a number or a letter, and hand it back. Others are not: `print_rule` and `print_report` are called
for their side effect, the text they put on the screen, and return `()`.

```text
  pure:                arguments  --->  [ letter_grade ]  --->  return value
                                                                 and nothing else happens

  with a side effect:  arguments  --->  [ print_report ]  --->  ()
                                               |
                                               v
                                         text on the screen
```

Printing is output, as in [[what-programming-is]]: something the program shows to the world. A return value is not
output; it is handed back to the code that called the function, and nobody sees it unless that code prints it.

## Printed is not returned

Make this lesson's project:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new basket
    Creating binary (application) `basket` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd basket
```

A shopping basket holds 3 apples at 120 cents and 2 loaves at 250 cents. This function prints what one line of the
basket costs:

```rust
fn main() {
    print_line_total(3, 120);
    print_line_total(2, 250);
}

/// Prints what a line of the basket costs, in cents.
fn print_line_total(quantity: u32, price: u32) {
    println!("{} x {} = {}", quantity, price, quantity * price);
}
```

```console runnable
$ cargo run
   Compiling basket v0.1.0 (/home/learner/lab/functions/basket)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/basket`
3 x 120 = 360
2 x 250 = 500
```

It looks fine until you need the total of the basket. The numbers 360 and 500 went to the screen, not back to `main`:

```rust
fn main() {
    let apples = print_line_total(3, 120);
    let bread = print_line_total(2, 250);
    println!("Basket: {}", apples + bread);
}

/// Prints what a line of the basket costs, in cents.
fn print_line_total(quantity: u32, price: u32) {
    println!("{} x {} = {}", quantity, price, quantity * price);
}
```

```console runnable
$ cargo build
   Compiling basket v0.1.0 (/home/learner/lab/functions/basket)
error[E0369]: cannot add `()` to `()`
 --> src/main.rs:4:35
  |
4 |     println!("Basket: {}", apples + bread);
  |                            ------ ^ ----- ()
  |                            |
  |                            ()

For more information about this error, try `rustc --explain E0369`.
error: could not compile `basket` (bin "basket") due to 1 previous error
```

`E0369` says `+` cannot work on these values. `apples` and `bread` are both `()`, the "nothing" that a function with
no return type hands back, and there is no adding nothing to nothing. The function did its job, printing, and kept
the number to itself.

## The pure version

Make the function hand the number back, and let `main` decide what to do with it:

```rust
fn main() {
    let apples = line_total(3, 120);
    let bread = line_total(2, 250);
    println!("Apples: {}", apples);
    println!("Bread: {}", bread);
    println!("Basket: {}", apples + bread);
}

/// What a line of the basket costs, in cents.
fn line_total(quantity: u32, price: u32) -> u32 {
    quantity * price
}
```

```console runnable
$ cargo run
   Compiling basket v0.1.0 (/home/learner/lab/functions/basket)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/basket`
Apples: 360
Bread: 500
Basket: 860
```

`line_total` is pure: two numbers in, one number out, nothing else. Its name changed too. A function called for its
side effect is named for what it does, `print_line_total`; a pure one is named for the value it gives,
`line_total`.

## Side effects hide inside calls

A function can return a value and have a side effect as well. This `line_total` prints a note each time it runs:

```rust
fn main() {
    let apples = line_total(3, 120);
    let bread = line_total(2, 250);
    println!("Basket: {}", apples + bread);
}

/// What a line of the basket costs, in cents, and a note on the screen.
fn line_total(quantity: u32, price: u32) -> u32 {
    println!("adding {} x {}", quantity, price);
    quantity * price
}
```

```console runnable
$ cargo run
   Compiling basket v0.1.0 (/home/learner/lab/functions/basket)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/basket`
adding 3 x 120
adding 2 x 250
Basket: 860
```

Nothing in `main` says it prints those notes; you only find out by reading the body of `line_total`. Now every caller
gets the notes whether it wants them or not, and a program that works out a hundred baskets prints a hundred notes.
The side effect leaks out of every call.

## Why prefer pure functions

- **You can trust them.** The same arguments always give the same answer, so if `letter_grade(85)` is `'B'` once, it is
  `'B'` every time, anywhere in the program. You can trace a call by hand with only its arguments.
- **You can check them.** Calling a pure function with chosen arguments and comparing the result is all it takes to
  check it. That is how this course's checks grade your functions, and how you will write your own in [[testing]].
- **Callers decide.** A returned number can be printed, added up, compared or thrown away. A printed number can only
  be read.
- **They fit together.** One pure function's result can be another's argument, as in `add_tax(subtotal(2, 5))`, so
  small functions build big answers. The second task below does exactly that.
- **A call can be replaced by its value.** If `line_total(3, 120)` is pure, writing `360` in its place changes
  nothing about the program, and calling it twice is the same as calling it once and using the answer twice. That is
  not true of a function that prints.

## Keep side effects at the edges

A useful program must have side effects, or nobody would see its results. The aim is not to remove them but to keep
them in a few obvious places. A good shape for a program is a **pure core** that does all the working out, with a thin
layer around it, here `main`, that talks to the world:

```text
  +---- main: the edge, where the printing happens ------------------------------+
  |                                                                              |
  |   println!("Apples: {}", ...)   println!("Bread: {}", ...)   println!(...)   |
  |               ^                             ^                     ^          |
  |   +-----------|-----------------------------|---------------------|------+   |
  |   |   line_total(3, 120)        line_total(2, 250)        apples + bread |   |
  |   |   the pure core: values in, values out, nothing else                 |   |
  |   +----------------------------------------------------------------------+   |
  |                                                                              |
  +------------------------------------------------------------------------------+
```

Programmers call this shape "functional core, imperative shell": the core is made of pure functions, and the shell
around it gives the world its orders, such as "print this line". With it, the parts most likely to have bugs, the
calculations, are the easiest to check, and the parts that touch the world are short enough to read at a glance.

Rust helps here more than most languages. In many languages any function can change a variable anywhere in the
program, so any call might have changed anything. In Rust, as the lesson on scope showed, a function can see only its
parameters, its own variables and the file's constants and functions, none of which it can change behind the caller's
back. A Rust function that changes the caller's data has to be handed it on purpose, and the signature shows it, as
[[memory-and-ownership]] explains.

## Check yourself

```quiz
id: which-are-pure
question: Which of these functions are pure?
options:
  - text: "`fn floor_area(width: u32, length: u32) -> u32 { width * length }`"
    correct: true
    why: Its result depends only on its arguments, and it does nothing else.
  - text: "`fn is_even(n: u32) -> bool { n % 2 == 0 }`"
    correct: true
    why: A `bool` worked out from the argument, and no side effect.
  - text: "`fn print_rule() { println!(\"-----\"); }`"
    why: Printing is a side effect, and printing is all it does.
  - text: "`fn double_with_note(n: u32) -> u32 { println!(\"doubling\"); n * 2 }`"
    why: It returns a value worked out from its argument, but it also prints, and that is a side effect.
explain: A pure function's whole effect is its return value. Any printing makes a function impure, even one that also returns a value.
```

```rust
fn main() {
    println!("Total: {}", add_with_note(2, 3));
}

fn add_with_note(a: u32, b: u32) -> u32 {
    println!("adding {} and {}", a, b);
    a + b
}
```

```quiz
id: predict-note-first
question: What does the program above print?
options:
  - text: "`adding 2 and 3`, then `Total: 5`"
    correct: true
  - text: "`Total: 5`, then `adding 2 and 3`"
    why: "`println!` needs the value of `add_with_note(2, 3)` before it can print its line, so the call, and its note, run first."
  - text: "`Total: adding 2 and 3 5`"
    why: "The note is printed by its own `println!` on its own line. Only the return value, 5, goes into `Total: {}`."
explain: The arguments of a `println!` are worked out before it prints, so a side effect inside one comes out first.
```

```rust
fn main() {
    let first = add_with_note(1, 1);
    let second = add_with_note(1, 1);
    println!("{}", first + second);
}

fn add_with_note(a: u32, b: u32) -> u32 {
    println!("adding {} and {}", a, b);
    a + b
}
```

```quiz
id: predict-note-twice
question: What does the program above print?
options:
  - text: "`adding 1 and 1`, `adding 1 and 1`, `4`"
    correct: true
  - text: "`adding 1 and 1`, `4`"
    why: The side effect happens on every call. Two calls print two notes, even with the same arguments.
  - text: "`4`"
    why: "`add_with_note` prints each time it runs, before it returns."
explain: Calling a function with a side effect twice is not the same as calling it once and using the result twice.
```

```quiz
id: replace-by-value
question: "`line_total` is pure and `line_total(3, 120)` returns 360. A program has `let a = line_total(3, 120) + line_total(3, 120);`. Which line can replace it without changing what the program does?"
options:
  - text: "`let a = 720;`"
    correct: true
    why: A pure call can be replaced by its value, so two calls are 360 + 360.
  - text: "`let a = 2 * line_total(3, 120);`"
    correct: true
    why: Calling a pure function once and using the answer twice is the same as calling it twice.
  - text: "`let a = line_total(6, 240);`"
    why: "That is 1440. The same arguments give the same result, but doubling both arguments is not the same as doubling the result."
explain: "This is what makes pure functions easy to reason about: a call means exactly its value."
```

```mistakes
- **Using the result of a function that prints.** `apples + bread`, where both came from `print_line_total`, is
  `E0369`, "cannot add `()` to `()`". Make the function return the value with `-> u32`, and print it in the caller.
- **Trying to change a caller's variable from a function.** `total = total + amount;` in `add_to_total` is `E0425`,
  "cannot find value `total` in this scope", twice, once for each `total`, with a warning in `main` that `total`
  "does not need to be mutable", since nothing changes it there. Return the new value and assign it in the caller:
  `total = total + line_total(3, 120);`.
- **A note printed from inside a calculation.** It comes out before the caller's own line, and once per call. Print in
  the caller instead, or remove the note when you are done looking.
- **A name that hides a side effect.** A function named `line_total` that also prints surprises every caller. Name a
  function that prints for what it does, `print_...`, and keep the ones named for a value pure.
```

## Practice

**Prepare the sandbox for this task** makes this lesson's projects in `~/lab/functions`, if they are not there yet:
`shipping` and `highest`.

```task
id: return-the-shipping
title: Return the shipping cost
goal: |
  `~/lab/functions/shipping` should print an order, its shipping and the total, but the total is wrong, because `print_shipping` prints the cost and gives nothing back. Replace it with a pure function, `fn shipping_cost(weight_kg: u32) -> u32`, that returns the cost (500 cents for the first kilogram, and 150 for each one after it) and prints nothing. Make `main` print all three lines, so the program prints exactly this, with no warnings:

  ```text
  Order: 2400 cents
  Shipping: 800 cents
  Total: 3200 cents
  ```

  The checks also call `shipping_cost` with weights of their own.
hints:
  - "The body of `shipping_cost` is the calculation from `print_shipping`, with no `let` and no `println!`: `500 + (weight_kg - 1) * 150`."
  - "In `main`, keep the cost in a variable, `let shipping = shipping_cost(3);`, then print it and use it in the total."
  - "Delete `print_shipping`, or rustc warns that it is never used."
folder: /home/learner/lab/functions/shipping
setup: |
  @include shared/pure.sh
checks:
  - name: The program prints the order, the shipping and the right total, with no warnings
    run: |
      @include shared/warns.sh
      sy-run /home/learner/lab/functions/shipping
      warns /home/learner/lab/functions/shipping
    expect: |-
      Order: 2400 cents
      Shipping: 800 cents
      Total: 3200 cents
      no warnings
  - name: shipping_cost returns the cost for 1, 2, 3 and 10 kilograms
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/shipping <<'RS'
      #[test]
      fn light() { assert_eq!(shipping_cost(1), 500); assert_eq!(shipping_cost(2), 650); }
      #[test]
      fn heavier() { assert_eq!(shipping_cost(3), 800); assert_eq!(shipping_cost(10), 1850); }
      RS
    expect: ok
  - name: shipping_cost is defined, and its body prints nothing
    run: |
      grep -c '^fn shipping_cost(' /home/learner/lab/functions/shipping/src/main.rs
      awk '/^fn shipping_cost/{f=1} f{print} f&&/^}/{exit}' /home/learner/lab/functions/shipping/src/main.rs | grep -c 'print'
    expect: |-
      1
      0
solution: |
  cd /home/learner/lab/functions/shipping
  cat > src/main.rs <<'RS'
  fn main() {
      let order = 2400;
      let shipping = shipping_cost(3);
      println!("Order: {} cents", order);
      println!("Shipping: {} cents", shipping);
      println!("Total: {} cents", order + shipping);
  }

  /// What shipping a parcel costs: 500 cents for the first kilogram, and 150 for each one after it.
  fn shipping_cost(weight_kg: u32) -> u32 {
      500 + (weight_kg - 1) * 150
  }
  RS
  cargo run
```

```task
id: highest-from-larger
title: The highest of three, from the larger of two
goal: |
  `~/lab/functions/highest` has a pure function `larger`, which returns the larger of two temperatures, and an unfinished `highest`, which always returns 0. Make `highest` return the highest of its three temperatures by calling `larger` twice, with no `if` of its own and no printing. The program must then print `Warmer of Monday and Tuesday: 19` and `Warmest of the three days: 19`, with no warnings. The checks also call `highest` with temperatures of their own, below zero too.
hints:
  - "`larger(a, b)` is the larger of the first two. The highest of all three is the larger of that and `c`."
  - "One call's result can be another call's argument: `larger(larger(a, b), c)`."
folder: /home/learner/lab/functions/highest
setup: |
  @include shared/pure.sh
checks:
  - name: The program prints 19 twice
    run: sy-run /home/learner/lab/functions/highest
    expect: |-
      Warmer of Monday and Tuesday: 19
      Warmest of the three days: 19
  - name: highest gives the highest of three, wherever it is and below zero too
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/highest <<'RS'
      #[test]
      fn any_position() { assert_eq!(highest(1, 2, 3), 3); assert_eq!(highest(3, 2, 1), 3); assert_eq!(highest(2, 3, 1), 3); }
      #[test]
      fn below_zero() { assert_eq!(highest(-5, -2, -9), -2); assert_eq!(highest(-1, 0, -3), 0); }
      #[test]
      fn ties() { assert_eq!(highest(4, 4, 4), 4); assert_eq!(highest(7, 2, 7), 7); }
      RS
    expect: ok
  - name: "The body of highest calls larger twice, and has no if and no printing"
    run: |
      awk '/^fn highest/{f=1} f{print} f&&/^}/{exit}' /home/learner/lab/functions/highest/src/main.rs | grep -o 'larger(' | wc -l
      awk '/^fn highest/{f=1} f{print} f&&/^}/{exit}' /home/learner/lab/functions/highest/src/main.rs | grep -c -w -E 'if|print|println'
    expect: |-
      2
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/highest
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/highest
  cat > src/main.rs <<'RS'
  fn main() {
      let monday = 14;
      let tuesday = 19;
      let wednesday = 17;
      println!("Warmer of Monday and Tuesday: {}", larger(monday, tuesday));
      let warmest = highest(monday, tuesday, wednesday);
      println!("Warmest of the three days: {}", warmest);
  }

  /// The larger of two temperatures.
  fn larger(a: i32, b: i32) -> i32 {
      if a > b { a } else { b }
  }

  /// The highest of three temperatures.
  fn highest(a: i32, b: i32, c: i32) -> i32 {
      larger(larger(a, b), c)
  }
  RS
  cargo run
```

## Words from this lesson

- **side effect**: anything a function does that can be seen outside it, other than returning its value, such as
  printing.
- **pure function**: a function whose result depends only on its arguments and which has no side effects.
- **pure core**: the part of a program made of pure functions, which does the working out, with the side effects kept
  in a thin layer around it.
