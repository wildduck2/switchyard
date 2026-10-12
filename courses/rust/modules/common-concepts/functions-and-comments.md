---
id: functions-and-comments
title: Functions and comments
summary: "Define functions with typed parameters and a return type, and read the errors for each way a call can go wrong. Learn the distinction Rust's grammar rests on, statements and expressions, which decides what a block and a function return, and why one semicolon too many is an error. Then comment code three ways, document it with `///` and `//!`, and make the compiler insist on documentation."
minutes: 35
objectives:
  - Define and call functions with typed parameters, and read the errors for a missing type, a wrong number of arguments and arguments out of order
  - Tell statements from expressions, and use a block's final expression as its value
  - Return a value from a function's final expression or with `return`, and fix the `()` error a stray semicolon causes
  - Write line, block and doc comments, build documentation with `cargo doc`, and require it with `#![deny(missing_docs)]`
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: The Rust Programming Language, Comments
    url: https://doc.rust-lang.org/book/ch03-04-comments.html
  - title: The Rust Programming Language, Making Useful Documentation Comments
    url: https://doc.rust-lang.org/book/ch14-02-publishing-to-crates-io.html#making-useful-documentation-comments
  - title: The Rust Reference, Comments
    url: https://doc.rust-lang.org/reference/comments.html
resources:
  - title: The rustdoc book
    url: https://doc.rust-lang.org/rustdoc/what-is-rustdoc.html
    kind: book
    note: How `cargo doc` turns doc comments into HTML, how to link between items, and how doc tests run.
  - title: Rust API Guidelines, Documentation
    url: https://rust-lang.github.io/api-guidelines/documentation.html
    kind: guide
    note: What the documentation of a public crate is expected to have, such as examples and the sections for errors and panics.
---

## Defining and calling a function

"Functions are prevalent in Rust code." `main` is one, and `fn` declares more. This lesson's packages are under `~/lab/functions`, starting with the Book's:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new functions
    Creating binary (application) `functions` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd functions
$ cat src/main.rs
fn main() {
    println!("Hello, world!");

    another_function();
}

fn another_function() {
    println!("Another function.");
}
$ cargo run
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.22s
     Running `target/debug/functions`
Hello, world!
Another function.
```

- `fn another_function() { … }` defines a function: `fn`, a name, parentheses for its parameters, and the body in curly brackets.
- `another_function();` calls it: the name, then parentheses.
- `another_function` is defined after `main` and called from it. "Rust doesn’t care where you define your functions, only that they’re defined somewhere in a scope that can be seen by the caller."
- The lines run in order: `main` prints its line, then calls `another_function`, which prints its own.

"Rust code uses _snake case_ as the conventional style for function and variable names, in which all letters are lowercase and underscores separate words." The compiler checks the convention:

```console runnable
$ cat src/main.rs
fn main() {
    anotherFunction();
}

fn anotherFunction() {
    println!("Another function.");
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
warning: function `anotherFunction` should have a snake case name
 --> src/main.rs:5:4
  |
5 | fn anotherFunction() {
  |    ^^^^^^^^^^^^^^^ help: convert the identifier to snake case: `another_function`
  |
  = note: `#[warn(non_snake_case)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: `functions` (bin "functions") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.16s
```

A warning, not an error, from the lint `non_snake_case`, and the help gives the name to use.

## Parameters

A **parameter** is a variable in the function's signature; the value a call passes for it is an **argument**:

```console runnable
$ cat src/main.rs
fn main() {
    another_function(5);
}

fn another_function(x: i32) {
    println!("The value of x is: {x}");
}
$ cargo run -q
The value of x is: 5
$ cat src/main.rs
fn main() {
    print_labeled_measurement(5, 'h');
}

fn print_labeled_measurement(value: i32, unit_label: char) {
    println!("The measurement is: {value}{unit_label}");
}
$ cargo run -q
The measurement is: 5h
```

`x: i32` declares a parameter `x` of type `i32`, and two parameters are separated by a comma. The types are not optional: "In function signatures, you _must_ declare the type of each parameter. This is a deliberate decision in Rust’s design: Requiring type annotations in function definitions means the compiler almost never needs you to use them elsewhere in the code to figure out what type you mean." Leave a type out and the parser stops:

```console runnable
$ cat src/main.rs
fn main() {
    another_function(5);
}

fn another_function(x) {
    println!("The value of x is: {x}");
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error: expected one of `:`, `@`, or `|`, found `)`
 --> src/main.rs:5:22
  |
5 | fn another_function(x) {
  |                      ^ expected one of `:`, `@`, or `|`
  |
help: if this is a parameter name, give it a type
  |
5 | fn another_function(x: TypeName) {
  |                      ++++++++++
help: if this is a type, explicitly ignore the parameter name
  |
5 | fn another_function(_: x) {
  |                     ++

error: could not compile `functions` (bin "functions") due to 1 previous error
```

The parser expected a `:` and a type after the name. The first help is the fix, with `TypeName` standing in for the type you choose. The second covers the other reading of `x`, as a type with no name, written `_: x`.

A call must pass exactly the arguments the signature lists, in order and of the right types: Rust has no default values for parameters and no second function of the same name with other parameters.

```console runnable
$ cat src/main.rs
fn main() {
    another_function(5, 6);
    print_labeled_measurement('h', 5);
}

fn another_function(x: i32) {
    println!("The value of x is: {x}");
}

fn print_labeled_measurement(value: i32, unit_label: char) {
    println!("The measurement is: {value}{unit_label}");
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error[E0061]: this function takes 1 argument but 2 arguments were supplied
 --> src/main.rs:2:5
  |
2 |     another_function(5, 6);
  |     ^^^^^^^^^^^^^^^^    - unexpected argument #2 of type `{integer}`
  |
note: function defined here
 --> src/main.rs:6:4
  |
6 | fn another_function(x: i32) {
  |    ^^^^^^^^^^^^^^^^
help: remove the extra argument
  |
2 -     another_function(5, 6);
2 +     another_function(5);
  |

error[E0308]: arguments to this function are incorrect
  --> src/main.rs:3:5
   |
 3 |     print_labeled_measurement('h', 5);
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^ ---  - unexpected argument #2 of type `u8`
   |                               |
   |                               argument #1 of type `i32` is missing
   |
note: function defined here
  --> src/main.rs:10:4
   |
10 | fn print_labeled_measurement(value: i32, unit_label: char) {
   |    ^^^^^^^^^^^^^^^^^^^^^^^^^ ----------
help: did you mean
   |
 3 -     print_labeled_measurement('h', 5);
 3 +     print_labeled_measurement(/* i32 */, 'h');
   |

Some errors have detailed explanations: E0061, E0308.
For more information about an error, try `rustc --explain E0061`.
error: could not compile `functions` (bin "functions") due to 2 previous errors
```

- [E0061](https://doc.rust-lang.org/error_codes/E0061.html): `another_function` takes 1 argument and got 2. The note shows the definition and the help removes the extra argument.
- [E0308](https://doc.rust-lang.org/error_codes/E0308.html), arguments to this function are incorrect: rustc lines the arguments up against the parameters. `'h'` fits the second parameter, `unit_label`, so it reports the first, an `i32`, as missing and the `5` as an extra argument, and its help writes the call it thinks you meant, with `/* i32 */` where the missing value goes.

## Statements and expressions

"Function bodies are made up of a series of statements optionally ending in an expression." The difference matters more in Rust than in most languages:

- "_Statements_ are instructions that perform some action and do not return a value."
- "_Expressions_ evaluate to a resultant value."

`let y = 6;` is a statement, and so is a function definition. `6`, `5 + 6`, a variable's name, a function call and a macro call are expressions. Since a `let` statement has no value, it cannot be assigned:

```console runnable
$ cat src/main.rs
fn main() {
    let x = (let y = 6);
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error: expected expression, found `let` statement
 --> src/main.rs:2:14
  |
2 |     let x = (let y = 6);
  |              ^^^
  |
  = note: only supported directly in conditions of `if` and `while` expressions

warning: unnecessary parentheses around assigned value
 --> src/main.rs:2:13
  |
2 |     let x = (let y = 6);
  |             ^         ^
  |
  = note: `#[warn(unused_parens)]` (part of `#[warn(unused)]`) on by default
help: remove these parentheses
  |
2 -     let x = (let y = 6);
2 +     let x = let y = 6;
  |

warning: `functions` (bin "functions") generated 1 warning
error: could not compile `functions` (bin "functions") due to 1 previous error; 1 warning emitted
```

`let` is not an expression, and the note names the two places a `let` may appear as part of one, the conditions of `if` and `while`, which [[enums-and-patterns]] covers. The warning is a side effect: the parentheses around the attempt are unneeded too. "In those languages, you can write `x = y = 6` and have both `x` and `y` have the value `6`; that is not the case in Rust."

"A new scope block created with curly brackets is an expression":

```console runnable
$ cat src/main.rs
fn main() {
    let y = {
        let x = 3;
        x + 1
    };

    println!("The value of y is: {y}");
}
$ cargo run -q
The value of y is: 4
```

The block runs its statement, `let x = 3;`, and its value is its last line, `x + 1`, which has no semicolon. "Expressions do not include ending semicolons. If you add a semicolon to the end of an expression, you turn it into a statement, and it will then not return a value." Add one and see:

```console runnable
$ cat src/main.rs
fn main() {
    let y = {
        let x = 3;
        x + 1;
    };

    println!("The value of y is: {y:?}");
}
$ cargo run -q
warning: unused arithmetic operation that must be used
 --> src/main.rs:4:9
  |
4 |         x + 1;
  |         ^^^^^ the arithmetic operation produces a value
  |
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
4 |         let _ = x + 1;
  |         +++++++

The value of y is: ()
```

Now the block ends with a statement, so its value is `()`, the unit value from the Compound types lesson, and `y` is a `()`. It still builds, since `y` can hold a `()`, but the warning notices that `x + 1;` computes a value and throws it away. The `{y:?}` is there because `()` has `Debug` formatting and no `Display`.

## Return values

A function's return type follows an arrow, `->`, and "the return value of the function is synonymous with the value of the final expression in the block of the body of a function":

```console runnable
$ cat src/main.rs
fn five() -> i32 {
    5
}

fn main() {
    let x = five();

    println!("The value of x is: {x}");
}
$ cargo run -q
The value of x is: 5
$ cat src/main.rs
fn main() {
    let x = plus_one(5);

    println!("The value of x is: {x}");
}

fn plus_one(x: i32) -> i32 {
    x + 1
}
$ cargo run -q
The value of x is: 6
```

`five` returns `5`, the body's final expression, so `let x = five();` is the same as `let x = 5;`. `plus_one` returns `x + 1`. Put a semicolon after `x + 1` and the body has no final expression:

```console runnable
$ cat src/main.rs
fn main() {
    let x = plus_one(5);

    println!("The value of x is: {x}");
}

fn plus_one(x: i32) -> i32 {
    x + 1;
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error[E0308]: mismatched types
 --> src/main.rs:7:24
  |
7 | fn plus_one(x: i32) -> i32 {
  |    --------            ^^^ expected `i32`, found `()`
  |    |
  |    implicitly returns `()` as its body has no tail or `return` expression
8 |     x + 1;
  |          - help: remove this semicolon to return this value

For more information about this error, try `rustc --explain E0308`.
error: could not compile `functions` (bin "functions") due to 1 previous error
```

The signature promises an `i32`, the body "implicitly returns `()` as its body has no tail or `return` expression", and the help points at the semicolon to remove. This is the error to expect each time a function's last line ends in a semicolon it should not have.

"You can return early from a function by using the `return` keyword and specifying a value, but most functions return the last expression implicitly." A function with no `->` returns `()`:

```console runnable
$ cat src/main.rs
fn percent(part: u32, whole: u32) -> u32 {
    if whole == 0 {
        return 0;
    }
    part * 100 / whole
}

fn greet(name: &str) {
    println!("Hello, {name}!");
}

fn main() {
    println!("{} {}", percent(1, 4), percent(3, 0));
    let result = greet("Ferris");
    println!("{result:?}");
}
$ cargo run -q
25 0
Hello, Ferris!
()
```

- `percent` returns `0` as soon as `whole` is 0, before it would divide by zero; otherwise its final expression is the result. The `if` is the Control flow lesson's, next in this module.
- `greet` has no return type, so it returns `()`, and `result` holds it.

`return` on the last line works, but it is not how Rust is written, and Clippy, the linter from the Getting started module, says so:

```console runnable
$ cat src/main.rs
fn main() {
    let total = add(2, 3);
    println!("{total}");
}

fn add(a: i32, b: i32) -> i32 {
    return a + b;
}
$ cargo clippy -q
warning: unneeded `return` statement
 --> src/main.rs:7:5
  |
7 |     return a + b;
  |     ^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_return
  = note: `#[warn(clippy::needless_return)]` on by default
help: remove `return`
  |
7 -     return a + b;
7 +     a + b
  |
```

## Comments

Comments are text "that the compiler will ignore but that people reading the source code may find useful". "In Rust, the idiomatic comment style starts a comment with two slashes, and the comment continues until the end of the line." The Reference adds the C-style block comment, `/* … */`, and one rule C does not have: "Nested block comments are supported."

```console runnable
$ cat src/main.rs
// A line comment runs to the end of the line.
fn main() {
    let lucky_number = 7; // I'm feeling lucky today
    /* A block comment can span lines,
       /* and nest */ inside another. */
    let x = 5 /* even inside an expression */ + 1;
    println!("{lucky_number} {x}");
}
$ cargo run -q
7 6
```

A comment can sit on its own line, at the end of a line of code, or, as a block comment, in the middle of an expression: "Non-doc comments are interpreted as a form of whitespace." The nested `/* and nest */` does not end the outer comment; the second `*/` does. That nesting is also why a block comment with one `*/` too few never ends:

```console runnable
$ cat src/main.rs
fn main() {
    /* The outer comment /* holds an inner one */
    println!("never built");
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error[E0758]: unterminated block comment
 --> src/main.rs:2:5
  |
2 |       /* The outer comment /* holds an inner one */
  |       ^-                   --                    -- ...and last nested comment terminates here.
  |       |                    |
  |       |                    ...as last nested comment starts here, maybe you want to close this instead?
  |  _____unterminated block comment
  | |
3 | |     println!("never built");
4 | | }
  | |__^

For more information about this error, try `rustc --explain E0758`.
error: could not compile `functions` (bin "functions") due to 1 previous error
```

[E0758](https://doc.rust-lang.org/error_codes/E0758.html): the inner `/*` opened a second comment, and its `*/` closed only that one. The labels show where each one starts and ends. `//` is the idiomatic style for comments; a block comment is most useful for switching a stretch of code off for a moment.

## Doc comments

"Rust also has a particular kind of comment for documentation, known conveniently as a _documentation comment_, that will generate HTML documentation." There are two kinds:

- `///` documents the item that comes after it, such as a function. The Reference: "Line doc comments beginning with exactly _three_ slashes (`///`) … are interpreted as a special syntax for `doc` attributes", so `/// Foo` is the same as `#[doc = " Foo"]`, an attribute attached to that item.
- `//!` documents the item the comment is inside: at the top of `src/lib.rs`, the crate itself. "Line comments beginning with `//!` and block comments `/*! ... */` are doc comments that apply to the parent of the comment, rather than the item that follows."

Because a doc comment is attached to an item, it must have one to attach to:

```console runnable
$ cat src/main.rs
fn main() {
    /// The answer.
    let answer = 42;
    println!("{answer}");
}
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
warning: unused doc comment
 --> src/main.rs:2:5
  |
2 |     /// The answer.
  |     ^^^^^^^^^^^^^^^
3 |     let answer = 42;
  |     ---------------- rustdoc does not generate documentation for statements
  |
  = help: use `//` for a plain comment
  = note: `#[warn(unused_doc_comments)]` (part of `#[warn(unused)]`) on by default

warning: `functions` (bin "functions") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
$ cat src/main.rs
fn main() {
    println!("hello");
}

/// Where is my item?
$ cargo build
   Compiling functions v0.1.0 (/home/learner/lab/functions/functions)
error: expected item after doc comment
 --> src/main.rs:5:1
  |
5 | /// Where is my item?
  | ^^^^^^^^^^^^^^^^^^^^^ this doc comment doesn't document anything

error: could not compile `functions` (bin "functions") due to 1 previous error
```

A doc comment on a statement builds, with the warning that rustdoc ignores it and the help to use `//`. A doc comment with nothing after it is an error.

Documentation is for a library's users, so a library is where to require it. The lint `missing_docs` is off by default; `#![deny(missing_docs)]` at the top of `src/lib.rs` turns it on for the whole crate, as an error:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new --lib temps
    Creating library `temps` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd temps
$ cat src/lib.rs
#![deny(missing_docs)]

pub fn to_celsius(fahrenheit: f64) -> f64 {
    (fahrenheit - 32.0) * 5.0 / 9.0
}
$ cargo build
   Compiling temps v0.1.0 (/home/learner/lab/functions/temps)
error: missing documentation for the crate
 --> src/lib.rs:1:1
  |
1 | / #![deny(missing_docs)]
2 | |
3 | | pub fn to_celsius(fahrenheit: f64) -> f64 {
4 | |     (fahrenheit - 32.0) * 5.0 / 9.0
5 | | }
  | |_^
  |
note: the lint level is defined here
 --> src/lib.rs:1:9
  |
1 | #![deny(missing_docs)]
  |         ^^^^^^^^^^^^

error: missing documentation for a function
 --> src/lib.rs:3:1
  |
3 | pub fn to_celsius(fahrenheit: f64) -> f64 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: could not compile `temps` (lib) due to 2 previous errors
```

Two errors: the crate has no `//!` documentation, and the public function has no `///`. The `#!` makes the attribute apply to the item it is inside, the crate, as `//!` does for a doc comment. With both comments written, the crate builds, and `cargo doc` turns them into HTML:

```console runnable
$ cat src/lib.rs
//! Temperature conversions.
#![deny(missing_docs)]

/// Converts degrees Fahrenheit to degrees Celsius.
///
/// # Examples
///
/// ```
/// assert_eq!(temps::to_celsius(212.0), 100.0);
/// ```
pub fn to_celsius(fahrenheit: f64) -> f64 {
    (fahrenheit - 32.0) * 5.0 / 9.0
}
$ cargo build
   Compiling temps v0.1.0 (/home/learner/lab/functions/temps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ cargo doc --no-deps
 Documenting temps v0.1.0 (/home/learner/lab/functions/temps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.15s
   Generated /home/learner/lab/functions/temps/target/doc/temps/index.html
$ grep -o '<p>Converts[^<]*</p>' target/doc/temps/fn.to_celsius.html
<p>Converts degrees Fahrenheit to degrees Celsius.</p>
```

Doc comments are Markdown. `# Examples` is a heading, and the fenced code under it is an example that `cargo test` compiles and runs, so an example that stops working fails the tests: "Nothing is better than documentation with examples. But nothing is worse than examples that don’t work because the code has changed since the documentation was written."

```console runnable
$ cargo test --doc
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
   Doc-tests temps

running 1 test
test src/lib.rs - to_celsius (line 8) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.38s; merged doctests compilation took 0.38s
```

The doc test calls the function by its full path, `temps::to_celsius`, because it runs as a separate program that uses the crate. [[testing]] covers doc tests with the other kinds of test.

## Check yourself

```quiz
id: semicolon-return
question: "`fn plus_one(x: i32) -> i32 { x + 1; }` What does rustc say?"
options:
  - text: "E0308, expected `i32`, found `()`, with help to remove the semicolon"
    correct: true
  - text: Nothing; it returns `x + 1`
    why: The semicolon makes `x + 1;` a statement, so the body has no final expression to return.
  - text: A warning that the value of `x + 1` is unused, and it returns 0
    why: Rust has no default return value. A body without a final expression returns `()`.
explain: The body "implicitly returns `()` as its body has no tail or `return` expression". Remove the semicolon.
```

```quiz
id: block-value
question: "`let y = { let x = 3; x + 1 };` What is `y`?"
options:
  - text: "4"
    correct: true
  - text: "3"
    why: The block's value is its final expression, `x + 1`.
  - text: "`()`"
    why: That would be the value if `x + 1` ended with a semicolon.
explain: A block is an expression, and its value is its final expression, the one without a semicolon.
```

```quiz
id: block-semicolon
question: "`let y = { let x = 3; x + 1; };` What is `y`?"
options:
  - text: "`()`, with a warning that the result of `x + 1` is unused"
    correct: true
  - text: "4"
    why: The semicolon turns `x + 1` into a statement, which has no value.
  - text: It does not build
    why: "A variable can hold `()`. It builds, with the warning \"unused arithmetic operation that must be used\"."
explain: A block that ends with a statement has the value `()`.
```

```quiz
id: signature
question: Which of these is a valid function signature?
options:
  - text: "`fn area(width: u32, height: u32) -> u32`"
    correct: true
  - text: "`fn area(width, height) -> u32`"
    why: Every parameter needs a type; rustc stops at the `,` expecting `:`.
  - text: "`fn area(u32 width, u32 height): u32`"
    why: The name comes first, then `:` and the type, and the return type follows `->`.
explain: "`name: Type` for each parameter, and `-> Type` for the return value."
```

```quiz
id: let-value
question: "Why does `let x = (let y = 6);` not build?"
options:
  - text: "`let` is a statement, which has no value to assign"
    correct: true
  - text: "`y` is declared but never used"
    why: That would be a warning. This is an error from the parser.
  - text: "Parentheses cannot hold a value"
    why: "`(6)` is fine, if unneeded; the `let` inside is the problem."
explain: "\"expected expression, found `let` statement\". In Rust, `x = y = 6` does not give both the value 6 either."
```

```quiz
id: doc-kinds
question: "At the top of `src/lib.rs`, what does a `//!` comment document?"
options:
  - text: The crate, the item the comment is inside
    correct: true
  - text: The first function after it
    why: "That is what `///` does."
  - text: Nothing; it is a plain comment
    why: "`//!` is a doc comment, and `cargo doc` shows it on the crate's page."
explain: "`///` documents the item after it; `//!` documents the item it is inside."
```

```quiz
id: nested-comments
question: "What is left of `let x = 1 /* a /* b */ c */ + 2;` once comments are removed?"
options:
  - text: "`let x = 1  + 2;`"
    correct: true
  - text: "`let x = 1  c */ + 2;`, which does not build"
    why: That is C's rule. Rust's block comments nest, so the inner `*/` closes only the inner comment.
  - text: "`let x = 1;`"
    why: The comment ends at the second `*/`, and `+ 2` is code.
explain: Block comments nest, and a comment counts as whitespace, so `x` is 3.
```

```command
id: doc-tests-only
question: "Run only the doc tests of the library in the current folder."
accept: [cargo test --doc]
pattern: '^cargo test --doc$'
placeholder: cargo test …
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its package in `~/lab/functions`, if it is not there: `area`, `fahrenheit` and `rooms`.

```task
id: fix-area
title: A function that returns nothing
goal: |
  `~/lab/functions/area` should print `The area is 42`, but its `area` function does not build. Fix the function, without changing `main`, so that the program prints that line with no warnings.
hints:
  - "Build it and read where rustc says the function returns `()`."
  - "A function returns its final expression, which has no semicolon."
folder: /home/learner/lab/functions/area
setup: |
  @include shared/functions.sh
checks:
  - name: The program prints The area is 42
    run: sy-run /home/learner/lab/functions/area
    expect: The area is 42
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/area
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/area
  sed -i 's/width \* height;/width * height/' src/main.rs
  cargo run
```

```task
id: write-to-fahrenheit
title: Write a function
goal: |
  `~/lab/functions/fahrenheit` calls a function `to_fahrenheit` that does not exist yet. Write it in `src/main.rs`: it takes a temperature in degrees Celsius as an `f64` and returns it in degrees Fahrenheit, C × 9 ÷ 5 + 32, as an `f64`. The program then prints `-40 °C is -40 °F`, `0 °C is 32 °F` and `100 °C is 212 °F`, with no warnings.
hints:
  - "rustc's error names the function it cannot find."
  - "A signature with one `f64` parameter that returns an `f64`: `fn to_fahrenheit(celsius: f64) -> f64`."
  - "Float literals need a point: `9.0`, not `9`, since Rust will not mix an `f64` with an integer."
folder: /home/learner/lab/functions/fahrenheit
setup: |
  @include shared/functions.sh
checks:
  - name: The program prints the three temperatures in Fahrenheit
    run: sy-run /home/learner/lab/functions/fahrenheit
    expect: |-
      -40 °C is -40 °F
      0 °C is 32 °F
      100 °C is 212 °F
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/fahrenheit
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/fahrenheit
  cat >> src/main.rs <<'RS'

  fn to_fahrenheit(celsius: f64) -> f64 {
      celsius * 9.0 / 5.0 + 32.0
  }
  RS
  cargo run
```

```task
id: document-rooms
title: Document a library
goal: |
  `~/lab/functions/rooms` is a library with `#![deny(missing_docs)]` at the top of `src/lib.rs`, so it does not build until it is documented. Write the documentation it asks for, with `//!` and `///` comments, so that it builds. Keep the `deny` line, keep both functions public, and do not switch the lint off with `allow`.
hints:
  - "`cargo build` lists what is missing documentation: the crate and each public function."
  - "`//!` at the top of `src/lib.rs` documents the crate; `///` just above a function documents the function."
folder: /home/learner/lab/functions/rooms
setup: |
  @include shared/functions.sh
checks:
  - name: src/lib.rs still denies missing docs, with no allow
    run: |
      grep -c '^#!\[deny(missing_docs)\]' /home/learner/lab/functions/rooms/src/lib.rs
      grep -c 'allow' /home/learner/lab/functions/rooms/src/lib.rs
    expect: |-
      1
      0
  - name: area and perimeter are still public functions
    run: grep -c -E '^pub fn (area|perimeter)\(' /home/learner/lab/functions/rooms/src/lib.rs
    expect: "2"
  - name: The library builds
    run: sy-build /home/learner/lab/functions/rooms
    expect: ok
solution: |
  cd /home/learner/lab/functions/rooms
  cat > src/lib.rs <<'RS'
  //! Measurements of rectangular rooms.
  #![deny(missing_docs)]

  /// The floor area of a room `width` by `height`.
  pub fn area(width: u32, height: u32) -> u32 {
      width * height
  }

  /// The length of wall around a room `width` by `height`.
  pub fn perimeter(width: u32, height: u32) -> u32 {
      2 * (width + height)
  }
  RS
  cargo build
```
