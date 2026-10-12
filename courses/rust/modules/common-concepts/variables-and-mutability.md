---
id: variables-and-mutability
title: Variables and mutability
summary: "A variable in Rust cannot change unless you say so. Make one that can with `mut`, read the warnings for a `mut` you do not need and a variable you never use, give a variable its value later, and see what rustc says when it is used before it has one. Then name values with `const` and `static`, and reuse a name by shadowing it, even for a value of another type."
minutes: 35
objectives:
  - Declare variables with `let` and `let mut`, and read E0384, E0381 and the `unused_mut` and `unused_variables` warnings
  - Give a variable its value later, on every path through the code
  - Declare constants and statics, and tell `const` from `static` and both from `let`
  - Shadow a variable, also with a value of another type, and tell shadowing from `mut`
sources:
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: The Rust Reference, Variables
    url: https://doc.rust-lang.org/reference/variables.html
  - title: The Rust Reference, Constant items
    url: https://doc.rust-lang.org/reference/items/constant-items.html
  - title: The Rust Reference, Static items
    url: https://doc.rust-lang.org/reference/items/static-items.html
resources:
  - title: let statements
    url: https://doc.rust-lang.org/reference/statements.html#let-statements
    kind: reference
    note: The grammar of `let`, with its pattern, its optional type and its optional value.
  - title: Constant evaluation
    url: https://doc.rust-lang.org/reference/const_eval.html
    kind: reference
    note: What a constant's value may be computed with, at compile time.
  - title: E0133
    url: https://doc.rust-lang.org/error_codes/E0133.html
    kind: reference
    note: The error for unsafe code, a mutable static among it, outside an `unsafe` block.
---

## A variable cannot change

`let` makes a **variable**: it binds a name to a value. Make the Book's `variables` package in the sandbox's terminal and try changing one:

```console runnable
$ cd /home/learner/lab
$ cargo new variables
    Creating binary (application) `variables` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd variables
$ cat src/main.rs
fn main() {
    let x = 5;
    println!("The value of x is: {x}");
    x = 6;
    println!("The value of x is: {x}");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0384]: cannot assign twice to immutable variable `x`
 --> src/main.rs:4:5
  |
2 |     let x = 5;
  |         - first assignment to `x`
3 |     println!("The value of x is: {x}");
4 |     x = 6;
  |     ^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
2 |     let mut x = 5;
  |         +++

For more information about this error, try `rustc --explain E0384`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0384](https://doc.rust-lang.org/error_codes/E0384.html) is one of the errors [[getting-started]]'s compiler errors lesson read: `x` got its value on line 2, and line 4 gives it another. Variables are **immutable** by default, and the Book says why the compiler holds you to that: "If one part of our code operates on the assumption that a value will never change and another part of our code changes that value, it’s possible that the first part of the code won’t do what it was designed to do. The cause of this kind of bug can be difficult to track down after the fact, especially when the second piece of code changes the value only _sometimes_."

Nothing ran: the program was never built. An immutable variable is a promise the compiler checks before the program exists, not a check that runs while it does.

## `mut`

The help gives the fix: `mut` after `let` makes a **mutable** variable.

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 5;
    println!("The value of x is: {x}");
    x = 6;
    println!("The value of x is: {x}");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.18s
     Running `target/debug/variables`
The value of x is: 5
The value of x is: 6
```

`x` holds 5, then 6. "Adding `mut` also conveys intent to future readers of the code by indicating that other parts of the code will be changing this variable’s value": a reader who sees `let` without `mut` knows the value is the same on every line below it.

## A `mut` you do not need, a variable you do not use

The compiler also tells you when you say more than you need. Here `width` is `mut` but never changes, and `depth` is never read:

```console runnable
$ cat src/main.rs
fn main() {
    let mut width = 30;
    let height = 50;
    let depth = 2;
    println!("The area is {}", width * height);
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
warning: variable does not need to be mutable
 --> src/main.rs:2:9
  |
2 |     let mut width = 30;
  |         ----^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `depth`
 --> src/main.rs:4:9
  |
4 |     let depth = 2;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_depth`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `variables` (bin "variables") generated 2 warnings (run `cargo fix --bin "variables" -p variables` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.15s
```

Two **warnings**, and the build still finishes. Each is a **lint**, a check rustc runs on code that compiles, and its note names it:

- `unused_mut`: `width` never changes, so `mut` promises a change that never comes. The primary span, `^^^^^`, is the variable; the help's span, `----`, is the four characters to remove, `mut` and the space after it.
- `unused_variables`: nothing reads `depth`. A variable you mean to keep unused, for now, starts with an underscore: `_depth` silences the warning.

Both lints are `part of #[warn(unused)]`, a group of lints for code that does nothing. Cargo's summary line counts the warnings and offers to apply the two suggestions with `cargo fix`. Make the changes by hand instead, `let width` and `let _depth`, and build again:

```console runnable
$ sed -i 's/let mut width/let width/; s/let depth/let _depth/' src/main.rs
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
```

A clean build prints nothing between `Compiling` and `Finished`. Keep yours that way: a warning you leave in is one more line to read past, every build.

## A value later, but before use

`let` does not need a value. A variable declared without one has a type, here `i32`, and no value yet:

```console runnable
$ cat src/main.rs
fn main() {
    let total: i32;
    println!("The total is {total}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0381]: used binding `total` isn't initialized
 --> src/main.rs:3:29
  |
2 |     let total: i32;
  |         ----- binding declared here but left uninitialized
3 |     println!("The total is {total}");
  |                             ^^^^^ `total` used here but it isn't initialized
  |
help: consider assigning a value
  |
2 |     let total: i32 = 42;
  |                    ++++

For more information about this error, try `rustc --explain E0381`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0381](https://doc.rust-lang.org/error_codes/E0381.html): ``used binding `total` isn't initialized``. A **binding** is what `let` makes, a name bound to a value; this one was "declared here but left uninitialized". Rust has no default value for a variable: no `0`, no `null`. The help suggests a value, `42`, which is only an example of where one goes.

A value given later is fine, as long as every path through the code gives one before the variable is read. The Reference's rule: "Local variables can be used only after they have been initialized through all reachable control flow paths."

```console runnable
$ cat src/main.rs
fn main() {
    let temperature = 31;
    let advice;
    if temperature > 25 {
        advice = "shorts";
    } else {
        advice = "a coat";
    }
    println!("Wear {advice}.");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/variables`
Wear shorts.
```

`advice` gets its value in the `if` or in the `else`, and either way it has one at the `println!`. The type is not written either: rustc infers `&str`, text in double quotes, from the values given.

All paths means every path the compiler can see, including ones that never run. Take the `else` away:

```console runnable
$ cat src/main.rs
fn main() {
    let temperature = 31;
    let advice;
    if temperature > 25 {
        advice = "shorts";
    }
    println!("Wear {advice}.");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0381]: used binding `advice` is possibly-uninitialized
 --> src/main.rs:7:21
  |
3 |     let advice;
  |         ------ binding declared here but left uninitialized
4 |     if temperature > 25 {
  |        ---------------- if this `if` condition is `false`, `advice` is not initialized
5 |         advice = "shorts";
6 |     }
  |      - an `else` arm might be missing here, initializing `advice`
7 |     println!("Wear {advice}.");
  |                     ^^^^^^ `advice` used here but it is possibly-uninitialized
  |
  = note: when checking initialization, the compiler describes possible control-flow paths without evaluating whether branch conditions can actually have the values shown

For more information about this error, try `rustc --explain E0381`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

`temperature` is always 31, so the `if` always runs, and the note says why that does not count: the compiler "describes possible control-flow paths without evaluating whether branch conditions can actually have the values shown". The labels walk the path that fails: the condition false on line 4, the `else` that might be missing after line 6's `}`, the use on line 7. On one path `advice` has a value and on the other not, so it is *possibly*-uninitialized, and that is enough to stop the build.

The variable is still immutable: it gets one value, once. Put the `else` back, give `advice` another value after the `if`, and see:

```console runnable
$ cat src/main.rs
fn main() {
    let temperature = 31;
    let advice;
    if temperature > 25 {
        advice = "shorts";
    } else {
        advice = "a coat";
    }
    advice = "both";
    println!("Wear {advice}.");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0384]: cannot assign twice to immutable variable `advice`
 --> src/main.rs:9:5
  |
5 |         advice = "shorts";
  |         ----------------- first assignment to `advice`
...
9 |     advice = "both";
  |     ^^^^^^^^^^^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
3 |     let mut advice;
  |         +++

warning: value assigned to `advice` is never read
 --> src/main.rs:7:9
  |
7 |         advice = "a coat";
  |         ^^^^^^^^^^^^^^^^^ this value is reassigned later and never used
8 |     }
9 |     advice = "both";
  |     --------------- `advice` is overwritten here before the previous value is read
  |
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `advice` is never read
 --> src/main.rs:5:9
  |
5 |         advice = "shorts";
  |         ^^^^^^^^^^^^^^^^^ this value is reassigned later and never used
...
9 |     advice = "both";
  |     --------------- `advice` is overwritten here before the previous value is read

For more information about this error, try `rustc --explain E0384`.
warning: `variables` (bin "variables") generated 2 warnings
error: could not compile `variables` (bin "variables") due to 1 previous error; 2 warnings emitted
```

E0384 again, now with a first assignment on line 5 instead of a `let`. Whichever branch ran, `advice` already had a value when line 9 gave it a second. Two warnings follow, both from the `unused_assignments` lint: the values from lines 5 and 7 are overwritten before anything reads them. When an error and warnings come together, read the error first; here, the warnings go away with it.

## Constants

A **constant** is a name for a value that never changes, computed while the program is compiled. The Book's example:

```console runnable
$ cat src/main.rs
const THREE_HOURS_IN_SECONDS: u32 = 60 * 60 * 3;

fn main() {
    println!("Three hours is {THREE_HOURS_IN_SECONDS} seconds");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/variables`
Three hours is 10800 seconds
```

`const` declares it, and it differs from a `let` variable in five ways, each of which rustc enforces.

**A constant always has a type.** `let` can infer one; `const` cannot:

```console runnable
$ cat src/main.rs
const MAX_POINTS = 100_000;

fn main() {
    println!("{MAX_POINTS}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error: missing type for `const` item
 --> src/main.rs:1:17
  |
1 | const MAX_POINTS = 100_000;
  |                 ^ help: provide a type for the constant: `: i32`

error: could not compile `variables` (bin "variables") due to 1 previous error
```

There is no code in brackets this time: this error comes from the parser, the first stage of the compiler, which reads the text before any types are known. The help suggests `i32`, the type an integer gets when nothing says otherwise; this module's Scalar types lesson covers it.

**A constant's value is computed at compile time**, so it may use only what the compiler can run: literals, operators, other constants and **const functions**, functions marked `const fn`. Parsing a string is not one of them:

```console runnable
$ cat src/main.rs
const PORT: u16 = "8080".parse().unwrap();

fn main() {
    println!("{PORT}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0015]: cannot call non-const method `core::str::<impl str>::parse::<u16>` in constants
 --> src/main.rs:1:26
  |
1 | const PORT: u16 = "8080".parse().unwrap();
  |                          ^^^^^^^
  |
  = note: calls in constants are limited to constant functions, tuple structs and tuple variants

error[E0015]: cannot call non-const method `Result::<u16, ParseIntError>::unwrap` in constants
 --> src/main.rs:1:34
  |
1 | const PORT: u16 = "8080".parse().unwrap();
  |                                  ^^^^^^^^
  |
  = note: calls in constants are limited to constant functions, tuple structs and tuple variants

For more information about this error, try `rustc --explain E0015`.
error: could not compile `variables` (bin "variables") due to 2 previous errors
```

[E0015](https://doc.rust-lang.org/error_codes/E0015.html), twice: `parse` and `unwrap` are ordinary methods, and "calls in constants are limited to constant functions, tuple structs and tuple variants". Write the number, `const PORT: u16 = 8080;`.

Because the compiler computes the value, a mistake in it stops the build, not the program. A year has more seconds than a `u16`, a 16-bit integer, can hold:

```console runnable
$ cat src/main.rs
const SECONDS_PER_YEAR: u16 = 60 * 60 * 24 * 365;

fn main() {
    println!("{SECONDS_PER_YEAR}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0080]: attempt to compute `3600_u16 * 24_u16`, which would overflow
 --> src/main.rs:1:31
  |
1 | const SECONDS_PER_YEAR: u16 = 60 * 60 * 24 * 365;
  |                               ^^^^^^^^^^^^ evaluation of `SECONDS_PER_YEAR` failed here

note: erroneous constant encountered
 --> src/main.rs:4:16
  |
4 |     println!("{SECONDS_PER_YEAR}");
  |                ^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0080`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0080](https://doc.rust-lang.org/error_codes/E0080.html): the evaluation of `SECONDS_PER_YEAR` failed. rustc names the step that went wrong: `3600_u16 * 24_u16` is 86 400, and a `u16` holds at most 65 535. The `note` points at the place that used the constant. A wider type, `u32`, fixes it.

**A constant is named in upper case**, by convention: "Rust’s naming convention for constants is to use all uppercase with underscores between words". The compiler checks the convention with a lint:

```console runnable
$ cat src/main.rs
const max_points: u32 = 100_000;

fn main() {
    println!("{max_points}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
warning: constant `max_points` should have an upper case name
 --> src/main.rs:1:7
  |
1 | const max_points: u32 = 100_000;
  |       ^^^^^^^^^^
  |
  = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default
help: convert the identifier to upper case
  |
1 - const max_points: u32 = 100_000;
1 + const MAX_POINTS: u32 = 100_000;
  |

warning: `variables` (bin "variables") generated 1 warning (run `cargo fix --bin "variables" -p variables` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
```

A warning, from `non_upper_case_globals`, and the help shows the change: a line starting `-` is the line as it is, a line starting `+` the line as it would be.

**A constant may be declared anywhere**, including outside every function, where a `let` may not:

```console runnable
$ cat src/main.rs
let limit = 5;

fn main() {
    println!("{limit}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error: expected item, found keyword `let`
 --> src/main.rs:1:1
  |
1 | let limit = 5;
  | ^^^
  | |
  | `let` cannot be used for global variables
  | help: consider using `static` or `const` instead of `let`
  |
  = note: for a full list of items that can appear in modules, see <https://doc.rust-lang.org/reference/items.html>

error: could not compile `variables` (bin "variables") due to 1 previous error
```

The labels say it: "`let` cannot be used for global variables", and the help suggests `static` or `const`. "Constants are valid for the entire time a program runs, within the scope in which they were declared", says the Book. Declared outside every function, as here, that scope is the whole file.

**A constant is never mutable**:

```console runnable
$ cat src/main.rs
const mut LIMIT: u32 = 5;

fn main() {
    println!("{LIMIT}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error: const globals cannot be mutable
 --> src/main.rs:1:7
  |
1 | const mut LIMIT: u32 = 5;
  |       ^^^ cannot be mutable
  |
help: you might want to declare a static instead
  |
1 - const mut LIMIT: u32 = 5;
1 + static mut LIMIT: u32 = 5;
  |

error: could not compile `variables` (bin "variables") due to 1 previous error
```

The help suggests a `static`, the subject of the next section.

One more difference shows up only when a `let` uses a constant's name. A constant's name is a value wherever it appears, and on the left of `let` that makes it a pattern, not a new variable:

```console runnable
$ cat src/main.rs
const LIMIT: u32 = 5;

fn main() {
    let limit = 10;
    println!("{LIMIT} {limit}");
    let LIMIT = 3;
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0005]: refutable pattern in local binding
 --> src/main.rs:6:9
  |
1 | const LIMIT: u32 = 5;
  | ---------------- missing patterns are not covered because `LIMIT` is interpreted as a constant pattern, not a new variable
...
6 |     let LIMIT = 3;
  |         ^^^^^ patterns `0_u32..=4_u32` and `6_u32..=u32::MAX` not covered
  |
  = note: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant
  = note: for more information, visit https://doc.rust-lang.org/book/ch19-02-refutability.html
  = note: the matched value is of type `u32`
help: introduce a variable instead
  |
6 |     let LIMIT_var = 3;
  |              ++++

For more information about this error, try `rustc --explain E0005`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0005](https://doc.rust-lang.org/error_codes/E0005.html). The left of `let` is a **pattern**, and a name there usually binds a new variable. `LIMIT` names a constant, so `let LIMIT = 3` reads "3 must match the value 5", which fails for every other `u32`: `0_u32..=4_u32` and `6_u32..=u32::MAX`. [[enums-and-patterns]] covers patterns; the upper-case convention is what keeps variable names and constant names apart.

"Naming hardcoded values used throughout your program as constants is useful in conveying the meaning of that value to future maintainers of the code", the Book says, and one constant is one place to change when the value does.

## Statics

A **static** looks like a constant: it is declared with `static`, needs a type, and its value is computed at compile time:

```console runnable
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error: missing type for `static` item
 --> src/main.rs:1:16
  |
1 | static GREETING = "Hello";
  |                ^ help: provide a type for the static variable: `: &str`

error: could not compile `variables` (bin "variables") due to 1 previous error
```

The difference is in memory. The Reference: "Constants are essentially inlined wherever they are used, meaning that they are copied directly into the relevant context when used." A static is one place in memory instead: it "represents an allocation in the program that is initialized with the initializer expression. All references and raw pointers to the static refer to the same allocation."

One place for the whole program means a static can be mutable, as `static mut`. Changing one is **unsafe**:

```console runnable
$ cat src/main.rs
static GREETING: &str = "Hello";
static mut VISITS: u32 = 0;

fn main() {
    VISITS += 1;
    println!("{GREETING}, visitor");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0133]: use of mutable static is unsafe and requires unsafe block
 --> src/main.rs:5:5
  |
5 |     VISITS += 1;
  |     ^^^^^^ use of mutable static
  |
  = note: mutable statics can be mutated by multiple threads: aliasing violations or data races will cause undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0133](https://doc.rust-lang.org/error_codes/E0133.html). The note gives the reason: a program can run several threads, and two that change `VISITS` at the same moment would corrupt it. The compiler cannot check that they do not, so it asks you to promise it, in an `unsafe` block:

```console runnable
$ cat src/main.rs
static GREETING: &str = "Hello";
static mut VISITS: u32 = 0;

fn main() {
    unsafe {
        VISITS += 1;
    }
    let n = unsafe { VISITS };
    println!("{GREETING}, visitor {n}");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/variables`
Hello, visitor 1
```

Reading a mutable static is unsafe too, so `n` gets a copy of its value inside one. [[unsafe-rust]] covers what an `unsafe` block promises, and [[concurrency]] the safe ways to share a changing value between threads, atomics and mutexes. Until then, the Reference's advice settles most choices: "Constants should, in general, be preferred over statics unless one of the following are true: Large amounts of data are being stored. The single-address property of statics is required. Interior mutability is required."

The three side by side:

| | `let` | `const` | `static` |
| --- | --- | --- | --- |
| Declared | inside a function | anywhere | anywhere |
| Type | inferred, or written | must be written | must be written |
| Value computed | when the program runs | when it is compiled | when it is compiled |
| Can change | with `let mut` | never | `static mut`, only in `unsafe` code |
| In memory | a new one each time the function runs | copied into each place that uses it | one place for the whole program |
| Named | `snake_case` | `UPPER_SNAKE_CASE` | `UPPER_SNAKE_CASE` |

## Shadowing

A second `let` with a name already in use makes a new variable that **shadows** the first: from there on, the name means the new one. The Book's example:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;

    let x = x + 1;

    {
        let x = x * 2;
        println!("The value of x in the inner scope is: {x}");
    }

    println!("The value of x is: {x}");
}
$ cargo run
   Compiling variables v0.1.0 (/home/learner/lab/variables)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.15s
     Running `target/debug/variables`
The value of x in the inner scope is: 12
The value of x is: 6
```

Line by line:

- `let x = 5;` binds `x` to 5.
- `let x = x + 1;` makes a new `x`. The right side is computed first, with the old `x`, so the new one is 6.
- The curly brackets start a **scope**, a block of code. Inside it, `let x = x * 2;` makes a third `x`, 12, which shadows the second until the block ends.
- After the `}`, the third `x` is gone, and `x` is the second one again: 6.

None of the three changed: each `x` holds its one value. "Shadowing is different from marking a variable as `mut` because we’ll get a compile-time error if we accidentally try to reassign to this variable without using the `let` keyword. By using `let`, we can perform a few transformations on a value but have the variable be immutable after those transformations have completed."

The new variable may have another type, which `mut` cannot do: "because we’re effectively creating a new variable when we use the `let` keyword again, we can change the type of the value but reuse the same name."

```console runnable
$ cat src/main.rs
fn main() {
    let spaces = "   ";
    let spaces = spaces.len();
    println!("{spaces} spaces");
}
$ cargo run -q
3 spaces
```

The first `spaces` is the text `"   "`, a `&str`; the second is its length, 3, a `usize`. Try it with `mut` and one variable:

```console runnable
$ cat src/main.rs
fn main() {
    let mut spaces = "   ";
    spaces = spaces.len();
    println!("{spaces} spaces");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0308]: mismatched types
 --> src/main.rs:3:14
  |
2 |     let mut spaces = "   ";
  |                      ----- expected due to this value
3 |     spaces = spaces.len();
  |              ^^^^^^^^^^^^ expected `&str`, found `usize`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

E0308, mismatched types: a variable has one type for its whole life. The first value, a `&str`, fixed it ("expected due to this value"), so `spaces.len()`, a `usize`, cannot go in.

Shadowing is not free of mistakes either. A variable that is shadowed before anything reads it was never needed:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let x = "five";
    println!("{x}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
warning: unused variable: `x`
 --> src/main.rs:2:9
  |
2 |     let x = 5;
  |         ^ help: if this is intentional, prefix it with an underscore: `_x`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `variables` (bin "variables") generated 1 warning (run `cargo fix --bin "variables" -p variables` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
```

The first `x` is unused: `println!` reads the second.

## Scope

A variable lives until the end of the block it was declared in. After that its name means nothing, or the variable it shadowed:

```console runnable
$ cat src/main.rs
fn main() {
    {
        let inner = 1;
    }
    println!("{inner}");
}
$ cargo build
   Compiling variables v0.1.0 (/home/learner/lab/variables)
error[E0425]: cannot find value `inner` in this scope
 --> src/main.rs:5:16
  |
5 |     println!("{inner}");
  |                ^^^^^
  |
help: the binding `inner` is available in a different scope in the same function
 --> src/main.rs:3:13
  |
3 |         let inner = 1;
  |             ^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `variables` (bin "variables") due to 1 previous error
```

[E0425](https://doc.rust-lang.org/error_codes/E0425.html): ``cannot find value `inner` in this scope``. The help finds a variable with that name in another block of the same function, line 3's, which ended at line 4's `}`. To use `inner` after the block, declare it before the block, as `advice` was declared before its `if`.

## Check yourself

```quiz
id: why-immutable
question: "`let x = 5;` and, three lines later, `x = 6;`. When does Rust stop this?"
options:
  - text: At compile time, with E0384; the program is never built
    correct: true
  - text: At run time, when the program reaches `x = 6;`
    why: Nothing runs. Immutability is checked by the compiler, before there is a program.
  - text: Never; it prints a warning and `x` becomes 6
    why: It is an error. Warnings are for code that is allowed but probably not what you meant.
explain: The fix is `let mut x = 5;`, if the value is meant to change.
```

```quiz
id: unused-mut
question: "A variable declared `let mut width = 30;` is never changed. What does `cargo build` do?"
options:
  - text: It builds the program, with an `unused_mut` warning and a help to remove `mut`
    correct: true
  - text: It stops with an error
    why: An unneeded `mut` is allowed, only pointless, so it is a warning.
  - text: It builds without a word
    why: The `unused_mut` lint is on by default.
explain: "Warnings never stop a build. Their notes name the lint, here `unused_mut`, part of the `unused` group."
```

```quiz
id: later-value
question: "`let advice;` and then an `if` that sets `advice` in its `if` branch only, with no `else`. Then `println!(\"{advice}\");`. What happens?"
options:
  - text: E0381, because when the condition is false `advice` has no value at the `println!`
    correct: true
  - text: It prints an empty line when the condition is false
    why: Rust has no default value for a variable. Every path must give it one before it is read.
  - text: E0384, because `advice` is assigned after its `let`
    why: An immutable variable may get its one value after the `let`; E0384 is for a second value.
explain: "\"Local variables can be used only after they have been initialized through all reachable control flow paths.\" An `else` that also sets it fixes the error."
```

```quiz
id: const-type
question: "Why does `const MAX_POINTS = 100_000;` not build, while `let max_points = 100_000;` does?"
options:
  - text: "A constant must have its type written, such as `const MAX_POINTS: u32 = 100_000;`"
    correct: true
  - text: A constant's value cannot contain underscores
    why: "`100_000` is a valid number literal anywhere; the underscore only groups digits."
  - text: A constant must be declared inside `main`
    why: A constant may be declared anywhere, including outside every function.
explain: rustc stops with "missing type for `const` item" and suggests a type.
```

```quiz
id: const-or-static
question: Which is true of a `static` and not of a `const`?
options:
  - text: Every use of it refers to the same place in memory
    correct: true
  - text: Its value is computed at compile time
    why: Both are computed at compile time.
  - text: Its type may be left out
    why: Both need their type written.
  - text: It may be declared outside every function
    why: Both may.
explain: A constant is copied into each place that uses it. A static is one allocation, which is also why `static mut` exists, and why changing one is unsafe.
```

```quiz
id: shadow-or-mut
question: "`let mut spaces = \"   \";` and then `spaces = spaces.len();` fails with E0308. Which change makes it build, with `spaces` holding 3 at the end?"
options:
  - text: "`let spaces = \"   \";` and `let spaces = spaces.len();`, shadowing the first variable with a new one"
    correct: true
  - text: "`let mut spaces: usize = \"   \";`"
    why: "\"   \" is a `&str`, so it cannot go in a `usize` variable: E0308 again, on the first line."
  - text: "`spaces = spaces.len() as &str;`"
    why: "A number cannot be cast to text with `as`; E0605, a non-primitive cast."
explain: A variable keeps one type for its whole life. A second `let` makes a second variable, which can have another type and the same name.
```

```quiz
id: const-pattern
question: "A file declares `const LIMIT: u32 = 5;`, and `main` says `let LIMIT = 3;`. What does rustc say?"
options:
  - text: E0005, a refutable pattern, because `LIMIT` on the left of `let` is the constant's value, not a new variable
    correct: true
  - text: Nothing; the `let` shadows the constant inside `main`
    why: A `let` can shadow a variable, but a constant's name in a pattern means the constant's value.
  - text: E0384, because a constant cannot be assigned
    why: "`let` is not an assignment. It is a pattern match, and `3` does not match the pattern `5`."
explain: rustc's help suggests a variable with another name. Upper-case constants and lower-case variables never meet this way.
```

```command
id: explain-e0381
question: Print the error index's explanation of E0381 in the terminal.
accept: [rustc --explain E0381]
pattern: '^rustc --explain E0381$'
placeholder: rustc …
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its package in `~/lab/vars`, if it is not there: `counter`, `letters` and `speed`. None of them builds. Fix each from the compiler's messages, and press **Check** to grade it.

```task
id: count-days
title: Count the days
goal: |
  `~/lab/vars/counter` counts the days it prints, but does not build. Fix it so that `cargo run` prints the three days and then `3 days`.
hints:
  - "Build it and read the error: which variable is assigned twice?"
  - "A variable that changes is declared `let mut`."
folder: /home/learner/lab/vars/counter
setup: |
  @include shared/vars.sh
checks:
  - name: cargo run prints Mon, Tue, Wed and 3 days
    run: sy-run /home/learner/lab/vars/counter
    expect: |-
      Mon
      Tue
      Wed
      3 days
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/vars/counter
    expect: no warnings
solution: |
  cd /home/learner/lab/vars/counter
  sed -i 's/let count = 0/let mut count = 0/' src/main.rs
  cargo run
```

```task
id: shadow-letters
title: Count the letters
goal: |
  `~/lab/vars/letters` trims the spaces from a name and prints how many letters are left, but `name` cannot hold a text and then a number. Make it print `6 letters` by **shadowing** `name`, not by renaming it, with no warnings.
hints:
  - "Each `let name = …;` makes a new `name`, which may have another type."
  - "A `let` that is never changed does not need `mut`."
folder: /home/learner/lab/vars/letters
setup: |
  @include shared/vars.sh
checks:
  - name: cargo run prints 6 letters
    run: sy-run /home/learner/lab/vars/letters
    expect: 6 letters
  - name: name is declared with let more than once
    run: grep -c -E '^\s*let (mut )?name\b' /home/learner/lab/vars/letters/src/main.rs
    match: '[2-9]'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/vars/letters
    expect: no warnings
solution: |
  cd /home/learner/lab/vars/letters
  sed -i 's/let mut name =/let name =/; s/^    name = /    let name = /' src/main.rs
  cargo run
```

```task
id: speed-limit
title: A constant speed limit
goal: |
  `~/lab/vars/speed` keeps the speed limit in a constant, written wrong. Fix the constant so it is named `MAX_SPEED`, has the type `u32` and the value `120`, and the program builds with no warnings and prints `15 km/h over the limit`.
hints:
  - "A constant needs its type written after its name: `const NAME: TYPE = value;`."
  - "The `non_upper_case_globals` warning's help shows the name it wants."
folder: /home/learner/lab/vars/speed
setup: |
  @include shared/vars.sh
checks:
  - name: The constant is const MAX_SPEED u32 120
    run: |
      grep -c -E '^const MAX_SPEED: u32 = 120;' /home/learner/lab/vars/speed/src/main.rs
    expect: "1"
  - name: cargo run prints 15 km/h over the limit
    run: sy-run /home/learner/lab/vars/speed
    expect: 15 km/h over the limit
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/vars/speed
    expect: no warnings
solution: |
  cd /home/learner/lab/vars/speed
  sed -i 's/max_speed = 120/MAX_SPEED: u32 = 120/; s/max_speed/MAX_SPEED/g' src/main.rs
  cargo run
```
