---
id: expressions-and-statements
title: Expressions and statements
summary: Some code gives a value and some code does something. Tell the two apart, meet `()`, the value that means "nothing", and use a block in curly brackets as a value of its own, with the semicolon that changes everything.
minutes: 30
objectives:
  - Tell an expression, which has a value, from a statement, which does not
  - Say what the value `()` is and where it comes from
  - Use a block as a value, and keep helper variables inside it
  - Read the errors a stray semicolon at the end of a block causes
sources:
  - title: The Rust Programming Language, Statements and Expressions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html#statements-and-expressions
  - title: The Rust Reference, Statements
    url: https://doc.rust-lang.org/reference/statements.html
  - title: The Rust Reference, Block expressions
    url: https://doc.rust-lang.org/reference/expressions/block-expr.html
resources:
  - title: Rust by Example, Expressions
    url: https://doc.rust-lang.org/rust-by-example/expression.html
    kind: guide
    note: A block as a value, and the semicolon that turns its value into `()`, in one short program.
  - title: Primitive type unit
    url: https://doc.rust-lang.org/std/primitive.unit.html
    kind: reference
    note: "The `()` type: what it is for, and why a block without a final value has it."
---

You have written two kinds of code in this module without a name for the difference. `3 * 45` works something out and gives a value. `let total = 3 * 45;` does something: it gives a name to a value, and gives nothing back. Rust is strict about which is which, and once you see the difference, semicolons stop being a mystery and a whole family of error messages makes sense.

## Two kinds of code

An **expression**, as you saw in the first lesson, is code that is worked out to a value. A **statement** is code that does something and has no value. A program is a list of statements, run one after another from the top. Expressions sit inside them:

| Code | What it is | Its value |
| --- | --- | --- |
| `5` | an expression | 5 |
| `price * 2` | an expression | twice `price` |
| `days > 14` | an expression | `true` or `false` |
| `price` | an expression | the value of `price` |
| `let total = price * 2;` | a statement | none |
| `println!("hi");` | a statement | none |

The two statements you use most:

- A **`let` statement** makes a new variable: `let`, a name, `=`, an expression, and a semicolon.
- An **expression statement** is an expression with a semicolon after it, such as `println!("hi");` or `count += 1;`. Rust works the expression out, does what it does, and throws its value away.

The semicolon is what ends a statement. That is why almost every line inside `main` ends with one.

A `let` statement is not an expression, so it cannot go where a value is expected. Make a project for this lesson and try:

```console runnable
$ cd ~/lab/expressions-and-operators
$ cargo new blocks
    Creating binary (application) `blocks` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd blocks
```

```rust
fn main() {
    let total = let price = 5;
    println!("{total}");
}
```

```console runnable
$ cargo run
   Compiling blocks v0.1.0 (/home/learner/lab/expressions-and-operators/blocks)
error: expected expression, found `let` statement
 --> src/main.rs:2:17
  |
2 |     let total = let price = 5;
  |                 ^^^
  |
  = note: only supported directly in conditions of `if` and `while` expressions

error: could not compile `blocks` (bin "blocks") due to 1 previous error
```

"Expected expression, found `let` statement": after `let total =`, rustc wants something with a value, and a `let` has none. Some languages let you set two variables in one line; in Rust, a `let` is always a line of its own.

## `()`, the value that means nothing

Some expressions are worked out only for what they do, and have nothing useful to give back. `println!(...)` prints, and changing a variable with `=` or `+=` changes it. Their value is `()`, said "unit": an empty pair of brackets. It is a real value, with its own type, also written `()`, and it means "there is nothing here". `{}` cannot print it, but `{:?}`, the debug form, can:

```rust
fn main() {
    let mut count = 0;
    let changed = count += 1;
    println!("{changed:?} {count}");

    let printed = println!("hello");
    println!("{printed:?}");
}
```

```console runnable
$ cargo run -q
() 1
hello
()
```

`{changed:?}` is the debug form with the name inside the braces, the same as `{:?}` with `changed` after the comma. `count += 1` did its work, so `count` is 1, and its value, stored in `changed`, is `()`. `println!("hello")` printed `hello`, and its value is `()` too. You will rarely store a `()` on purpose. You will meet it often in error messages, as the value of something that did not give the value you expected.

## A block is an expression

A **block** is code between curly brackets, `{` and `}`. It can hold statements, and it can end with one expression without a semicolon. The block as a whole is an expression: Rust runs its statements in order, and the **value of the block** is the value of that last expression.

That lets you work a value out in steps, with names for the steps. A shop's order costs 3 apples at 45 cents and 2 loaves at 250 cents, plus 300 cents for delivery:

```rust
fn main() {
    let total = {
        let subtotal = 3 * 45 + 2 * 250;
        let delivery = 300;
        subtotal + delivery
    };
    println!("total: {total} cents");
}
```

```console runnable
$ cargo run
   Compiling blocks v0.1.0 (/home/learner/lab/expressions-and-operators/blocks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/blocks`
total: 935 cents
```

Here is how Rust reads it:

```text
let total = {                                 <- the block starts
    let subtotal = 3 * 45 + 2 * 250;          statement: subtotal is 635
    let delivery = 300;                       statement: delivery is 300
    subtotal + delivery                       no semicolon: the block's value, 935
};                                            <- the block ends, total is 935
```

The last line inside has no semicolon: that is what makes it the block's value. The semicolon after the `}` belongs to the `let total = ...;` statement, which the block sits inside.

The `fn main() { ... }` you write in every program has a block too, the one between its curly brackets. In [[decisions]] you will see that the two branches of an `if` are blocks with values, and in [[functions]] that a function gives back the value of its block in the same way.

## Names inside a block stay inside

As you saw in [[variables-and-state]], a variable made inside a block exists only until the block's closing `}`. The part of a program where a name can be used is called its **scope**. Try to use `subtotal` after the block:

```rust
fn main() {
    let total = {
        let subtotal = 3 * 45 + 2 * 250;
        let delivery = 300;
        subtotal + delivery
    };
    println!("total: {total} cents");
    println!("subtotal: {subtotal} cents");
}
```

```console runnable
$ cargo run
   Compiling blocks v0.1.0 (/home/learner/lab/expressions-and-operators/blocks)
error[E0425]: cannot find value `subtotal` in this scope
 --> src/main.rs:8:26
  |
8 |     println!("subtotal: {subtotal} cents");
  |                          ^^^^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `blocks` (bin "blocks") due to 1 previous error
```

E0425, "cannot find value `subtotal` in this scope". That is not a nuisance, it is the point: `subtotal` and `delivery` were steps on the way to `total`, and once `total` is known, nothing else can use them by mistake. The rest of `main` only sees the result. [[functions]] has more to say about scope.

```figure expressions-and-operators-block-scope
Only the block's value, 935, comes out into total; subtotal and delivery end at the closing bracket.
```

## The semicolon that changes everything

Put a semicolon after the block's last expression and it becomes an expression statement: worked out and thrown away. The block then has no final expression, and a block like that has the value `()`:

```rust
fn main() {
    let total = {
        let subtotal = 3 * 45 + 2 * 250;
        let delivery = 300;
        subtotal + delivery;
    };
    println!("total: {total} cents");
}
```

```console runnable
$ cargo run
   Compiling blocks v0.1.0 (/home/learner/lab/expressions-and-operators/blocks)
error[E0277]: `()` doesn't implement `std::fmt::Display`
 --> src/main.rs:7:22
  |
7 |     println!("total: {total} cents");
  |                      ^^^^^^^ `()` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `()`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `blocks` (bin "blocks") due to 1 previous error
```

The error points at the `println!`, two lines after the real mistake. It says `total` is a `()`, which `{}` cannot print. Whenever you see `()` where you expected a number, look for a semicolon at the end of a block. The note suggests `{:?}`, which would print `()`, but that would hide the mistake rather than fix it.

When you write down the type you expect, rustc can point at the cause instead:

```rust
fn main() {
    let total: i32 = {
        let subtotal = 3 * 45 + 2 * 250;
        let delivery = 300;
        subtotal + delivery;
    };
    println!("total: {total} cents");
}
```

```console runnable
$ cargo run
   Compiling blocks v0.1.0 (/home/learner/lab/expressions-and-operators/blocks)
error[E0308]: mismatched types
 --> src/main.rs:2:22
  |
2 |       let total: i32 = {
  |  ______________________^
3 | |         let subtotal = 3 * 45 + 2 * 250;
4 | |         let delivery = 300;
5 | |         subtotal + delivery;
  | |                            - help: remove this semicolon to return this value
6 | |     };
  | |_____^ expected `i32`, found `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `blocks` (bin "blocks") due to 1 previous error
```

The line down the left side marks the whole block, from line 2 to line 6: "expected `i32`, found `()`". And the help points at the very semicolon to remove.

## Predict the output

```rust
fn main() {
    // tiles for a square floor 4 tiles wide, and one spare
    let tiles = {
        let side = 4;
        side * side + 1
    };
    println!("{tiles}");
}
```

```quiz
id: predict-block-value
question: What does this program print?
options:
  - text: "17"
    correct: true
  - text: "4"
    why: "`side` is 4, but the block's value is its last expression, `side * side + 1`."
  - text: "()"
    why: "The last line has no semicolon, so it is the block's value, not `()`."
explain: "4 * 4 is 16, plus 1 is 17, and that is the value of the block."
```

```rust
fn main() {
    let price = 10;
    let total = {
        let price = price * 2;
        price + 1
    };
    println!("{price} {total}");
}
```

```quiz
id: predict-block-shadow
question: What does this program print?
options:
  - text: "10 21"
    correct: true
  - text: "20 21"
    why: The `price` made inside the block ends at its `}`. After it, `price` is the first one again, 10.
  - text: "10 11"
    why: "Inside the block, the new `price` is 10 * 2, which is 20, so the block's value is 21."
explain: "The inner `let price` shadows the outer one only inside the block: 20, plus 1 is 21. Outside, `price` is still 10."
```

```rust
fn main() {
    // two cups for each of 3 guests, and one for the host
    let cups = {
        let guests = 3;
        guests * 2
    } + 1;
    println!("{cups}");
}
```

```quiz
id: predict-block-in-sum
question: What does this program print?
options:
  - text: "7"
    correct: true
  - text: "6"
    why: "The block is an expression with the value 6, and `+ 1` adds to it."
  - text: Nothing, it does not build
    why: A block is an expression, so it can be an operand like any other value.
explain: "The block's value is 3 * 2, which is 6, and 6 + 1 is 7."
```

```rust
fn main() {
    let apples = { 2 + 3; };
    println!("{apples:?}");
}
```

```quiz
id: predict-block-unit
question: What does this program print? (It builds, with a warning that the result of `2 + 3` is unused.)
options:
  - text: "()"
    correct: true
  - text: "5"
    why: "The semicolon after `2 + 3` makes it a statement, and the 5 is thrown away."
explain: "A block that ends with a statement has no final expression, so its value is `()`, and `{:?}` prints it as `()`."
```

```quiz
id: which-is-a-statement
question: Which of these is a statement, with no value of its own?
options:
  - text: "`let tax = subtotal / 10;`"
    correct: true
  - text: "`subtotal / 10`"
    why: That is an expression; its value is the result of the division.
  - text: "`{ let a = 2; a + 1 }`"
    why: A block is an expression; its value is 3.
  - text: "`days > 14`"
    why: A comparison is an expression; its value is a `bool`.
explain: "A `let` statement gives a name to a value and has no value itself, which is why `let total = let price = 5;` does not build."
```

## Practice

```task
id: block-value
title: The block that lost its value
goal: |
  `~/lab/expressions-and-operators/cake_price` works out what a cake costs to bake inside a block, but it does not build. Fix the block, keeping it, so that the program prints `the cake costs 920 cents`, with no warnings. The check changes the oven time and runs it again.
hints:
  - "rustc says `()` cannot be printed. Which value turned out to be `()`?"
  - "A block's value is its last expression, and only if no semicolon follows it."
folder: /home/learner/lab/expressions-and-operators/cake_price
setup: |
  @include shared/blocks.sh
checks:
  - name: The program prints the cake costs 920 cents
    run: sy-run /home/learner/lab/expressions-and-operators/cake_price
    expect: "the cake costs 920 cents"
  - name: With 3 hours in the oven, it prints 965 cents
    run: |
      p=/home/learner/lab/expressions-and-operators/cake_price
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-cake-price
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/45 \* 2/45 * 3/' $d/src/main.rs
      sy-run $d
    expect: "the cake costs 965 cents"
  - name: cake still gets its value from a block
    run: grep -c -E 'let cake = \{' /home/learner/lab/expressions-and-operators/cake_price/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/cake_price
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/cake_price
  cat > src/main.rs <<'RS'
  fn main() {
      // what a cake costs to bake, in cents: the ingredients and the oven
      let cake = {
          let ingredients = 4 * 120 + 350;
          let oven = 45 * 2;
          ingredients + oven
      };
      println!("the cake costs {cake} cents");
  }
  RS
  cargo run
```

```task
id: keep-helpers-inside
title: Keep the steps inside a block
goal: |
  `~/lab/expressions-and-operators/pancakes` works out how much flour pancakes for 6 people need, in three steps: `needed`, `spare` and `flour`. Only `flour` is used after that. Rewrite it so that `flour` gets its value from a block, with `needed` and `spare` made inside the block, so that they no longer exist after it. It must still print `flour: 825 g`, with no warnings. Keep the `people` line and the `println!` line as they are: the check changes the number of people, and it adds a line that uses `needed` and `spare` after the block, which must then not build.
hints:
  - "Start with `let flour = {` and end with `};`. The steps go inside."
  - "The block's last line is the value for `flour`, `needed + spare`, with no semicolon."
folder: /home/learner/lab/expressions-and-operators/pancakes
setup: |
  @include shared/blocks.sh
checks:
  - name: The program prints flour 825 g
    run: sy-run /home/learner/lab/expressions-and-operators/pancakes
    expect: "flour: 825 g"
  - name: For 4 people, it prints flour 550 g
    run: |
      p=/home/learner/lab/expressions-and-operators/pancakes
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-pancakes
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let people = 6;/let people = 4;/' $d/src/main.rs
      sy-run $d
    expect: "flour: 550 g"
  - name: needed and spare cannot be used after the block
    run: |
      p=/home/learner/lab/expressions-and-operators/pancakes
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-pancakes-scope
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/^\( *\)println!("flour: {flour} g");/\1println!("{needed} {spare}");\n&/' $d/src/main.rs
      sy-build $d
    expect: E0425
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/pancakes
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/pancakes
  cat > src/main.rs <<'RS'
  fn main() {
      // flour for pancakes: 125 g for each person, plus a tenth extra for spills
      let people = 6;
      let flour_per_person = 125;
      let flour = {
          let needed = people * flour_per_person;
          let spare = needed / 10;
          needed + spare
      };
      println!("flour: {flour} g");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **A semicolon after the block's last expression.** The block's value becomes `()`. Without a type on the variable, the error shows up where the value is used, as ``error[E0277]: `()` doesn't implement `std::fmt::Display` ``. With one, it is ``error[E0308]: mismatched types``, "expected `i32`, found `()`", and a help that says "remove this semicolon to return this value".
- **Forgetting the semicolon after the `}`.** `let total = { ... }` is still a `let` statement, and it needs its `;` after the closing bracket. Without it, the build stops with ``error: expected `;`, found `println` `` and a help, "add `;` here", that points just past the `}`.
- **Using a name after its block.** A variable made inside a block is gone at its `}`: using it later stops with ``error[E0425]: cannot find value `subtotal` in this scope``. Make it before the block if you need it after.
- **Using `let` as a value.** `let total = let price = 5;` stops with ``error: expected expression, found `let` statement``. Write two lines.
- **Printing a `()` with `{:?}` to make an error go away.** It builds, and prints `()`, but the value you wanted is still missing.
```

## Words from this lesson

- **statement**: code that does something and has no value, such as `let total = 5;`.
- **`let` statement**: a statement that makes a new variable from a name and an expression.
- **expression statement**: an expression followed by `;`, worked out for what it does, its value thrown away.
- **unit**, `()`: the value, and the type, that means "nothing here".
- **block**: code between `{` and `}`; it is an expression, and its value is its last expression.
- **value of a block**: the value of the expression at the end of a block, with no semicolon after it, or `()` if there is none.
- **scope**: the part of a program where a name can be used; a name made in a block ends at its `}`.
