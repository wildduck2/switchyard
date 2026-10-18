---
id: macro-basics
title: "Macro basics"
summary: "`println!` and `vec!` are macros: code that writes code, run by the compiler before it checks types. This lesson writes macros with `macro_rules!` in `~/lab/first-macros`: a macro with one rule, called with `()`, `[]` and `{}`; a macro with several rules and literal tokens, and the errors when no rule matches; an `expr` metavariable, and why `square!(next())` calls `next` twice; and the places a macro can be called, an expression, a statement, an item, a type and a pattern. `cargo expand` shows the code each one becomes."
minutes: 40
objectives:
  - "Define a macro with `macro_rules!`, with rules made of a matcher and a transcriber, and call it with `()`, `[]` or `{}`"
  - "Match literal tokens and capture an expression with `$name:expr`, and read the errors when no rule matches"
  - "Explain why a metavariable used twice evaluates its expression twice, and bind it once with `let`"
  - "Call a macro where an expression, a statement, an item, a type or a pattern goes, with the semicolon an item needs"
  - "Read a macro's expansion with `cargo expand`, for the whole crate or one item, with and without rustfmt"
sources:
  - title: "The Rust Programming Language, Macros"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html
  - title: "The Rust Reference, Macros"
    url: https://doc.rust-lang.org/reference/macros.html
  - title: "The Rust Reference, Macros By Example"
    url: https://doc.rust-lang.org/reference/macros-by-example.html
  - title: "cargo-expand, README"
    url: https://github.com/dtolnay/cargo-expand
resources:
  - title: "The Little Book of Rust Macros, A Methodical Introduction"
    url: https://lukaswirth.dev/tlborm/decl-macros/macros-methodical.html
    kind: guide
    note: "`macro_rules!` piece by piece: rules, matching, metavariables and repetitions, with an example for each."
  - title: "std, Macro std::println"
    url: https://doc.rust-lang.org/std/macro.println.html
    kind: reference
    note: "The macro this lesson expands first, and what it prints with."
  - title: "std, Macro std::format_args"
    url: https://doc.rust-lang.org/std/macro.format_args.html
    kind: reference
    note: "The macro `println!` expands to: built into the compiler, it doesn't expand any further."
---

## Code that writes code

`println!("{}", x)` and `vec![1, 2, 3]` end in `!` because they're macros, not functions. The Book: "macros are a way of writing code that writes other code, which is known as metaprogramming". A macro call is replaced, at compile time, by the code the macro writes, and that code is compiled as if you'd written it yourself.

What a macro can do that a function can't:

- Take any number of arguments, of any type: `println!("hello")` and `println!("hello {}", name)` are both fine. A function's signature fixes how many parameters it has, and their types.
- Write items: a struct, an impl, a function. "macros are expanded before the compiler interprets the meaning of the code, so a macro can, for example, implement a trait on a given type. A function can't, because it gets called at runtime and a trait needs to be implemented at compile time."

What it costs: "macro definitions are generally more difficult to read, understand, and maintain than function definitions." And a macro must be defined before it's used in a file, where a function can be defined anywhere.

Rust has two kinds of macro. This module is about declarative macros, written with `macro_rules!`, also called macros by example. The next module is about procedural macros, the `#[derive]`, attribute and function-like macros written as Rust functions. A declarative macro works like a `match`: "the value is the literal Rust source code passed to the macro; the patterns are compared with the structure of that source code; and the code associated with each pattern, when matched, replaces the code passed to the macro."

## A first macro

A new project for this lesson:

```console runnable
$ cargo new first-macros
    Creating binary (application) `first-macros` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

A macro that prints a line, called three times:

```console runnable
$ cat src/main.rs
macro_rules! hello {
    () => {
        println!("hello from a macro")
    };
}

fn main() {
    hello!();
    hello![];
    hello! {}
}
$ cargo run
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/first-macros`
hello from a macro
hello from a macro
hello from a macro
```

- `macro_rules! hello { … }` defines a macro named `hello`. The name has no `!` here; calls have it.
- Inside the braces are the macro's rules. This one has one: `() => { println!("hello from a macro") };`. The part before `=>` is the matcher, which says what input the rule accepts; the part after is the transcriber, the code the call becomes. The Reference: "Each rule has two parts: a matcher, describing the syntax that it matches, and a transcriber, describing the syntax that will replace a successfully matched invocation. Both the matcher and the transcriber must be surrounded by delimiters."
- The matcher `()` matches empty input, and nothing else: `hello!(x)` would fail.
- `hello!()`, `hello![]` and `hello! {}` all printed the line. The delimiters of the call aren't part of the input: the macro sees what's between them, and any of `()`, `[]` and `{}` will do. That's why `vec![1, 2, 3]` is written with brackets: a convention for a list, nothing more.
- `hello!();` and `hello![];` end in `;`, and `hello! {}` doesn't need one: a call with braces is complete on its own, as a block is.
- `macro_rules!` comes before `main`. A macro can only be used after its definition in the file: hygiene-and-scoping explains this order.

## What the call became: `cargo expand`

`cargo expand` prints the crate after every macro in it has been expanded:

```console runnable
$ cargo expand
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s

#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
fn main() {
    {
        ::std::io::_print(format_args!("hello from a macro\n"));
    };
    {
        ::std::io::_print(format_args!("hello from a macro\n"));
    };
    {
        ::std::io::_print(format_args!("hello from a macro\n"));
    }
}
```

- `Checking first-macros …` and `Finished …` are cargo's lines: `cargo expand` checks the crate, it doesn't build it.
- `extern crate std;` and `use std::prelude::rust_2024::*;` are added to every crate by the compiler: the standard library, and the 2024 edition's prelude, the names every module has without a `use`: `Vec`, `String`, `Option` and the rest. `#![feature(prelude_import)]` and `#[prelude_import]` mark that import, with an unstable feature: the expansion is for reading, and it isn't always code that compiles. The README: "There should be no expectation that the expanded code can be compiled successfully, nor that if it compiles then it behaves the same as the original code."
- The `macro_rules!` definition isn't in the output. `--ugly`, below, keeps it.
- Each `hello!` became a block, `{ ::std::io::_print(format_args!("hello from a macro\n")); }`. `println!` is a macro too, and expansion goes on until no macro is left: `println!` added the `\n` and called `_print`, a function std hides from its docs. `format_args!` stays: it's a built-in macro, which the compiler handles itself instead of expanding it to Rust code. Its docs: "All other formatting macros (format!, write!, println!, etc) are proxied through this one."
- Every path starts with `::std` or `::core`: an absolute path, which works wherever the code ends up, even in a module with its own `std`.
- The first two blocks end in `;`, as the calls did. The last doesn't: `hello! {}` had none.

`cargo expand` writes the code to standard output and cargo's lines to standard error, so `2>/dev/null` keeps only the code:

```console runnable
$ cargo expand 2>/dev/null | head -n 4
#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
```

`--ugly` skips rustfmt, and prints what the compiler printed:

```console runnable
$ cargo expand --ugly
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s

#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
macro_rules! hello { () => { println!("hello from a macro") }; }

fn main() {
    { ::std::io::_print(format_args!("hello from a macro\n")); };
    { ::std::io::_print(format_args!("hello from a macro\n")); };
    { ::std::io::_print(format_args!("hello from a macro\n")); }
}
```

- The `macro_rules!` definition is there, on one line.
- Each block is on one line: the compiler's printer doesn't lay code out as rustfmt does.

`cargo expand` is "a wrapper around the more verbose compiler command": `cargo rustc --profile=check -- -Zunpretty=expanded`, which passes `-Zunpretty=expanded` to rustc, asking it to print the expanded crate. That command on its own fails:

```console runnable
$ cargo rustc --profile=check -- -Zunpretty=expanded
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
error: the option `Z` is only accepted on the nightly compiler

help: consider switching to a nightly toolchain: `rustup default nightly`

note: selecting a toolchain with `+toolchain` arguments require a rustup proxy; see <https://rust-lang.github.io/rustup/concepts/index.html>

note: for more information about Rust's stability policy, see <https://doc.rust-lang.org/book/appendix-07-nightly-rust.html#unstable-features>

error: 1 nightly option were parsed

error: could not compile `first-macros` (bin "first-macros")

…
```

- "the option `Z` is only accepted on the nightly compiler": `-Z` options are unstable, and 1.99.0 is a stable release. "1 nightly option were parsed": the one, `-Zunpretty`.
- The rest, after `…`, is the rustc command line cargo ran, cut here.

`--verbose` shows what `cargo expand` runs instead, each line cut at 120 characters:

```console runnable
$ cargo expand --verbose 2>&1 | head -n 3 | cut -c 1-120
     Running `cargo +nightly rustc --verbose --color=never --profile=check -- -o /tmp/cargo-expandefgjlD/expanded -Zunpr
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
     Running `/home/learner/.cargo/bin/cargo-expand /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bi
```

- The first `Running` line: `cargo +nightly rustc … --profile=check -- -o /tmp/cargo-expand…/expanded -Zunpretty=expanded`. `+nightly` picks the sandbox's pinned nightly, the toolchain installed beside 1.99.0; that's the cargo that runs. `-o` writes the expansion to a file in a temporary folder, which `cargo expand` formats and prints.
- The second `Running` line is the compiler that cargo ran: `/home/learner/.cargo/bin/cargo-expand` followed by the 1.99.0 toolchain's `rustc`. `cargo expand` runs the compiler through itself, and the compiler is the stable one: the expansion is the one 1.99.0 makes, the one `cargo build` compiles.

## Rules and literal tokens

A macro with three rules:

```console runnable
$ cat src/main.rs
macro_rules! greet {
    () => {
        println!("hello, world")
    };
    (to $name:expr) => {
        println!("hello, {}", $name)
    };
    (loudly to $name:expr) => {
        println!("HELLO, {}!", $name.to_uppercase())
    };
}

fn main() {
    greet!();
    greet!(to "Ferris");
    let who = String::from("Corro");
    greet!(loudly to who);
}
$ cargo run
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/first-macros`
hello, world
hello, Ferris
HELLO, CORRO!
```

- The rules are separated by `;`. Each is `(matcher) => { transcriber }`. Parentheses around the matcher and braces around the transcriber are the custom; any delimiters work.
- `()` matches empty input: `greet!()`.
- `(to $name:expr)` matches the token `to`, then an expression, which it calls `$name`. `to` is neither a keyword nor a variable: in a matcher, any token but `$` and the delimiters matches itself, and only itself. `(loudly to $name:expr)` starts with two such tokens.
- `$name:expr` is a metavariable: `$`, a name, `:` and a fragment specifier, `expr`, which says what it matches, here any expression. In the transcriber it's written `$name`, without the `:expr`.
- The rules are tried in order, and the first that matches is used: "When a macro is invoked, the macro expander looks up macro invocations by name, and tries each macro rule in turn. It transcribes the first successful match".
- `greet!(to "Ferris")`: the second rule, with `$name` the expression `"Ferris"`.
- `greet!(loudly to who)`: the third rule, with `$name` the expression `who`. `$name.to_uppercase()` calls a method on it: `HELLO, CORRO!`.

`cargo expand ITEM` expands one item only, here `main`:

```console runnable
$ cargo expand main
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s

fn main() {
    {
        ::std::io::_print(format_args!("hello, world\n"));
    };
    {
        ::std::io::_print(format_args!("hello, {0}\n", "Ferris"));
    };
    let who = String::from("Corro");
    {
        ::std::io::_print(format_args!("HELLO, {0}!\n", who.to_uppercase()));
    };
}
```

- `greet!()` became the `println!` of the first rule, and that the `_print` block.
- `"Ferris"` is the argument of `{0}`. `println!` numbered its `{}`.
- `who.to_uppercase()`: `$name` replaced by `who`.

Calls that no rule matches, all in one `cargo build`:

```console runnable
$ cargo build
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
error: unexpected end of macro invocation
  --> src/main.rs:14:14
   |
 1 | macro_rules! greet {
   | ------------------ when calling this macro
...
14 |     greet!(to);
   |              ^ missing tokens in macro arguments
   |
note: while trying to match meta-variable `$name:expr`
  --> src/main.rs:5:9
   |
 5 |     (to $name:expr) => {
   |         ^^^^^^^^^^

error: no rules expected `quietly`
  --> src/main.rs:15:12
   |
 1 | macro_rules! greet {
   | ------------------ when calling this macro
...
15 |     greet!(quietly to "Ferris");
   |            ^^^^^^^ no rules expected this token in macro call
   |
   = note: while trying to match end of macro

error: no rules expected `"Corro"`
  --> src/main.rs:16:24
   |
 1 | macro_rules! greet {
   | ------------------ when calling this macro
...
16 |     greet!(to "Ferris" "Corro");
   |                        ^^^^^^^ no rules expected this token in macro call
   |
note: while trying to match meta-variable `$name:expr`
  --> src/main.rs:5:9
   |
 5 |     (to $name:expr) => {
   |         ^^^^^^^^^^

error: could not compile `first-macros` (bin "first-macros") due to 3 previous errors
```

- `greet!(to)`: "unexpected end of macro invocation", with "missing tokens in macro arguments" under the `)`. The rule `(to $name:expr)` matched `to`, then wanted an expression, and the input ended. The `note:` names the metavariable it was matching, and where it's defined: line 5.
- `greet!(quietly to "Ferris")`: "no rules expected `quietly`". No rule starts with `quietly`. The note, "while trying to match end of macro", comes from the rule `()`, which wanted the input to end there.
- `greet!(to "Ferris" "Corro")`: "no rules expected `"Corro"`". The second rule matched `to` and the expression `"Ferris"`, and had nothing left to match, but the input went on. A matcher must match the whole input, not a start of it.
- Every error has a `when calling this macro` line at the definition, and none has an error code: the macro's matching failed, before any code was written.

## Metavariables are expressions, not text

A macro that squares a number:

```console runnable
$ cat src/main.rs
macro_rules! square {
    ($x:expr) => {
        $x * $x
    };
}

fn next(n: &mut i32) -> i32 {
    *n += 1;
    *n
}

fn main() {
    println!("{}", square!(2 + 3));
    let mut n = 0;
    println!("{}", square!(next(&mut n)));
    println!("n = {n}");
}
$ cargo run
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/first-macros`
25
2
n = 2
```

- `square!(2 + 3)` printed `25`. If `$x` were pasted as text, the transcriber would read `2 + 3 * 2 + 3`, 11. A metavariable holds what it matched as one piece of syntax: The Little Book of Rust Macros, "metavariables are substituted as complete AST nodes. This means that no matter what sequence of tokens is captured by $e, it will be interpreted as a single, complete expression."
- `square!(next(&mut n))` printed `2`, and `n = 2`: `next` was called twice, giving 1 and then 2, and the macro multiplied the two.

The expansion shows both:

```console runnable
$ cargo expand main
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s

fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", (2 + 3) * (2 + 3)));
    };
    let mut n = 0;
    {
        ::std::io::_print(format_args!("{0}\n", next(&mut n) * next(&mut n)));
    };
    {
        ::std::io::_print(format_args!("n = {0}\n", n));
    };
}
```

- `(2 + 3) * (2 + 3)`: the printer adds the parentheses to show the grouping the compiler kept.
- `next(&mut n) * next(&mut n)`: the transcriber has `$x` twice, and each `$x` is the whole expression, call included. The Reference: "Metavariables can be transcribed more than once or not at all." A function's argument is evaluated once, before the call; a macro's is evaluated where, and as often as, the transcriber puts it.

The fix is to evaluate it once, into a variable:

```console runnable
$ cat src/main.rs
macro_rules! square {
    ($x:expr) => {{
        let x = $x;
        x * x
    }};
}

fn next(n: &mut i32) -> i32 {
    *n += 1;
    *n
}

fn main() {
    let mut n = 0;
    println!("{}", square!(next(&mut n)));
    println!("n = {n}");
    let x = 3;
    println!("{}", square!(x + 1));
}
$ cargo run
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/first-macros`
1
n = 1
16
```

- `{{ … }}`: the outer braces delimit the transcriber; the inner ones are a block expression, which is part of the output. A block holds the `let` and gives the value of its last expression, so the call is still one expression.
- `let x = $x;` evaluates the argument once. `x * x` squares the value.
- `next` ran once: `1` and `n = 1`.
- `square!(x + 1)`, in `main`, where `x` is 3: `16`. The macro's own `x` doesn't get in the way of the caller's.

```console runnable
$ cargo expand main
    Checking first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s

fn main() {
    let mut n = 0;
    {
        ::std::io::_print(
            format_args!(
                "{0}\n",
                {
                    let x = next(&mut n);
                    x * x
                },
            ),
        );
    };
    {
        ::std::io::_print(format_args!("n = {0}\n", n));
    };
    let x = 3;
    {
        ::std::io::_print(
            format_args!(
                "{0}\n",
                {
                    let x = x + 1;
                    x * x
                },
            ),
        );
    };
}
```

- Each call is now a block: `{ let x = next(&mut n); x * x }`. rustfmt laid `format_args!` out over several lines, as the block is long.
- The second reads `let x = x + 1; x * x`. The `x` in `x + 1` is `main`'s, and the other two are the macro's. They look the same in the expansion, and here they'd work as plain code too, with the new `x` shadowing the old. The compiler doesn't rely on that: it keeps a macro's own local variables apart from the caller's, and hygiene-and-scoping shows a case where the expansion, read as plain code, gives another answer.

## An error in the code a macro writes

`square!("ab")` matches the rule: `"ab"` is an expression. The code it writes isn't valid:

```console runnable
$ cargo build
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
error[E0369]: cannot multiply `&str` by `&str`
 --> src/main.rs:4:11
  |
4 |         x * x
  |         - ^ - &str
  |         |
  |         &str
...
9 |     println!("{}", square!("ab"));
  |                    ------------- in this macro invocation
  |
  = note: this error originates in the macro `square` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0369`.
error: could not compile `first-macros` (bin "first-macros") due to 1 previous error
```

- [E0369](https://doc.rust-lang.org/error_codes/E0369.html), "cannot multiply `&str` by `&str`", has an error code: it's the type checker's, run on the expansion, after the macro did its work. `expr` matches any expression; the matcher knows nothing of types.
- The error points at line 4, `x * x`, in the macro's definition, and at the call, line 9, "in this macro invocation".
- "this error originates in the macro `square` (in Nightly builds, run with -Z macro-backtrace for more info)": `-Z macro-backtrace` would list each macro the code went through on its way.

## Where a macro can be called

The Reference lists where a macro call may go: expressions and statements, patterns, types, items including associated items, `macro_rules` transcribers, and external blocks. Three new macros, each for one of these places:

```console runnable
$ cat src/main.rs
macro_rules! newtype {
    ($name:ident, $inner:ty) => {
        #[derive(Debug, Clone, Copy, PartialEq)]
        struct $name($inner);
    };
}

macro_rules! pair_of {
    ($t:ty) => {
        ($t, $t)
    };
}

macro_rules! some_of {
    ($p:pat) => {
        Some($p)
    };
}

newtype!(Meters, f64);
newtype! { Seconds, f64 }

fn main() {
    let d = Meters(100.0);
    let t = Seconds(9.58);
    let p: pair_of!(i32) = (1, 2);
    if let some_of!(v) = Some(d.0 / t.0) {
        println!("{d:?} in {t:?}: {v:.2} m/s");
    }
    println!("{p:?}");
}
$ cargo run
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/first-macros`
Meters(100.0) in Seconds(9.58): 10.44 m/s
(1, 2)
```

- `newtype!(Meters, f64);` is called where an item goes, outside any function, and writes a struct: `#[derive(Debug, Clone, Copy, PartialEq)] struct Meters(f64);`. A function call can't define a type. `$name:ident` matches an identifier, the new type's name, and `$inner:ty` a type. The next lesson goes through every fragment specifier.
- `newtype! { Seconds, f64 }`: the same, with braces and no `;`.
- `let p: pair_of!(i32)` calls a macro where a type goes: `($t, $t)` is `(i32, i32)`.
- `if let some_of!(v) = …` calls one in a pattern: `$p:pat` matches a pattern, and `Some($p)` is `Some(v)`, which binds `v`.
- `Meters(100.0) in Seconds(9.58): 10.44 m/s`: the derived `Debug` printed each struct, and 100 divided by 9.58 is 10.44.

```console runnable
$ cargo expand
…
struct Meters(f64);
#[automatically_derived]
impl ::core::fmt::Debug for Meters {
    #[inline]
    fn fmt(&self, f: &mut ::core::fmt::Formatter) -> ::core::fmt::Result {
        ::core::fmt::Formatter::debug_tuple_field1_finish(f, "Meters", &&self.0)
    }
}
#[automatically_derived]
#[doc(hidden)]
unsafe impl ::core::clone::TrivialClone for Meters {}
#[automatically_derived]
impl ::core::clone::Clone for Meters {
    #[inline]
    fn clone(&self) -> Meters {
        let _: ::core::clone::AssertParamIsClone<f64>;
        *self
    }
}
#[automatically_derived]
impl ::core::marker::Copy for Meters {}
#[automatically_derived]
impl ::core::marker::StructuralPartialEq for Meters {}
#[automatically_derived]
impl ::core::cmp::PartialEq for Meters {
    #[inline]
    fn eq(&self, other: &Meters) -> bool {
        self.0 == other.0
    }
}
…
fn main() {
    let d = Meters(100.0);
    let t = Seconds(9.58);
    let p: (i32, i32) = (1, 2);
    if let Some(v) = Some(d.0 / t.0) {
        {
            ::std::io::_print(format_args!("{0:?} in {1:?}: {2:.2} m/s\n", d, t, v));
        };
    }
    {
        ::std::io::_print(format_args!("{0:?}\n", p));
    };
}
```

- `struct Meters(f64);`, then an `impl` for each trait in the `derive`: `#[derive]` is a macro too, a procedural one, and the next module writes some. `#[automatically_derived]` marks the impls it wrote. `TrivialClone` and `StructuralPartialEq` are internal, unstable traits the derives implement as well. The same impls for `Seconds` are cut here.
- In `main`: `let p: (i32, i32)` and `if let Some(v)`. No macro is left.

Called with parentheses where an item goes, and without the `;`:

```console runnable
$ cargo build
   Compiling first-macros v0.1.0 (/home/learner/lab/first-macros)
error: macros that expand to items must be delimited with braces or followed by a semicolon
  --> src/main.rs:20:9
   |
20 | newtype!(Meters, f64)
   |         ^^^^^^^^^^^^^
   |
help: change the delimiters to curly braces
   |
20 - newtype!(Meters, f64)
20 + newtype!{Meters, f64}
   |
help: add a semicolon
   |
20 | newtype!(Meters, f64);
   |                      +

error: could not compile `first-macros` (bin "first-macros") due to 1 previous error
```

- "macros that expand to items must be delimited with braces or followed by a semicolon". rustc suggests both fixes: braces, or a `;`. The Reference: "When used as an item or a statement, the MacroInvocationSemi form is used where a semicolon is required at the end when not using curly braces."

## `cargo expand`'s options

```console runnable
$ cargo expand --help | head -n 12
Show the result of macro expansion

Usage: cargo expand [OPTIONS] [ITEM]

Arguments:
  [ITEM]  Local path to module or other named item to expand, e.g. os::unix::ffi

Options:
      --ugly                Do not attempt to run rustfmt
      --theme <NAME>        Select syntax highlighting theme
      --themes              Print available syntax highlighting theme names
      --verbose             Print command lines as they are executed
```

- `[ITEM]`: "Local path to module or other named item to expand": `main`, a module such as `parser`, or a path such as `parser::tokens`.
- `--ugly`: no rustfmt.
- `--theme` and `--themes`: the colours of the syntax highlighting.
- `-q`, past the cut: "Do not print cargo log messages", the `Checking` and `Finished` lines, as `2>/dev/null` did.

The lines after these, not shown, are cargo's usual ones: `--lib`, `--bin NAME`, `--test NAME` and `--tests` to expand another target, `--release`, `--features`, `-p` for a package in a workspace. `cargo expand --tests` expands the `#[cfg(test)]` code too, which a plain `cargo expand` leaves out.

Expansion is a debugging aid, and loses things on the way. The README, again: "Be aware that macro expansion to text is a lossy process."

## Check yourself

```quiz
id: delimiters
question: "`hello!` has one rule, `() => { … }`. Which calls match it?"
options:
  - text: "`hello!()`, `hello![]` and `hello! {}`, all three"
    correct: true
  - text: "Only `hello!()`: the matcher is written with parentheses"
    why: "The call's delimiters aren't part of the input: the lesson's three calls printed three lines."
  - text: "`hello!()` and `hello![]`; braces would make it an item"
    why: "`hello! {}` printed its line too. Braces only spare it the `;`."
explain: "Whichever delimiters the call uses, the macro sees what's between them: here, nothing."
```

```quiz
id: first-rule
question: "A macro has the rules `($x:expr) => { … };` then `(zero) => { … };`. What does `m!(zero)` do?"
options:
  - text: "It uses the first rule, with `$x` the expression `zero`, a variable name; the second rule is never used"
    correct: true
  - text: "It uses the second rule, which matches more closely"
    why: "Rules are tried in order, and the first that matches is used. `zero` is an expression, a path."
  - text: "It's an error: two rules match"
    why: "There's no such error: \"It transcribes the first successful match\"."
explain: "Put the rules that match literal tokens before the ones that capture anything."
```

```quiz
id: whole-expression
question: "`square!` is `($x:expr) => { $x * $x }`. Why does `square!(2 + 3)` give 25 and not 11?"
options:
  - text: "`$x` holds the expression `2 + 3` as one piece of syntax, so the product is of two whole expressions"
    correct: true
  - text: "The compiler evaluates `2 + 3` before calling the macro"
    why: "Nothing is evaluated at expansion: `square!(next(&mut n))` called `next` twice, at run time."
  - text: "rustfmt adds the parentheses"
    why: "The parentheses in `cargo expand`'s output show the grouping the compiler kept. The program printed 25 before anything was formatted."
explain: "A text substitution would give `2 + 3 * 2 + 3`. A metavariable is substituted as a complete node."
```

```quiz
id: twice
question: "`square!(next(&mut n))` with `n` at 0 printed `2`, and `n = 2`. Why?"
options:
  - text: "The transcriber has `$x` twice, so `next(&mut n)` was written, and called, twice: 1 × 2"
    correct: true
  - text: "Macros evaluate their arguments twice, once to match them"
    why: "Matching looks at tokens; nothing runs. The expansion, `next(&mut n) * next(&mut n)`, has two calls."
  - text: "`next` adds 2"
    why: "It adds 1. It ran twice."
explain: "`let x = $x;` in a block evaluates the argument once: `1` and `n = 1`."
```

```quiz
id: double-braces
question: "In `($x:expr) => {{ let x = $x; x * x }};`, what are the two pairs of braces?"
options:
  - text: "The outer pair delimits the transcriber; the inner pair is a block, part of the code the macro writes"
    correct: true
  - text: "Both delimit the transcriber; one pair would do"
    why: "With one pair, the call would become `let x = …; x * x`, which isn't an expression. The block makes it one."
  - text: "The inner pair makes `x` a static"
    why: "It makes the `let` and `x * x` one block expression, whose value is `x * x`."
explain: "The expansion shows the block: `{ let x = next(&mut n); x * x }`."
```

```quiz
id: error-code
question: "`square!(\"ab\")` fails with E0369, and `greet!(to)` fails with no error code. Why the difference?"
options:
  - text: "`\"ab\"` matched the rule, and the code it became failed type checking; `greet!(to)` matched no rule, so no code was written"
    correct: true
  - text: "E0369 is a warning"
    why: "It's an error: \"cannot multiply `&str` by `&str`\", and the build failed."
  - text: "Macros with literal tokens give no codes"
    why: "The code comes with what failed: matching has none, type checking does."
explain: "The type error points at the macro's `x * x` and at the call, \"in this macro invocation\"."
```

```quiz
id: item-semicolon
question: "`newtype!(Meters, f64)` outside any function, without a `;`, fails. What fixes it?"
options:
  - text: "A `;` after the call, or braces: `newtype! { Meters, f64 }`"
    correct: true
  - text: "Moving the call into `main`"
    why: "That would define the struct inside `main`, where the rest of the crate can't name it. rustc suggested braces or a `;`."
  - text: "`#[macro_export]` on the macro"
    why: "That's about using the macro from other crates. The error is about the call: \"macros that expand to items must be delimited with braces or followed by a semicolon\"."
explain: "Where an item or a statement goes, a call with `()` or `[]` ends in `;`; a call with `{}` doesn't need one."
```

```quiz
id: expand-stable
question: "`cargo rustc --profile=check -- -Zunpretty=expanded` fails on 1.99.0. What does `cargo expand` do?"
options:
  - text: "It runs that command with the nightly's cargo, `cargo +nightly rustc`, and formats the expansion it writes"
    correct: true
  - text: "It parses the crate itself, without rustc"
    why: "`--verbose` showed the `rustc` it ran: the 1.99.0 toolchain's, through `cargo-expand`."
  - text: "It needs the nightly to be the default toolchain"
    why: "1.99.0 stayed the default; `+nightly` picked the nightly for that one command."
explain: "`-Z` options are unstable: \"the option `Z` is only accepted on the nightly compiler\"."
```

```command
id: expand-main
question: Print the expansion of the function `main` only, formatted.
accept: [cargo expand main]
pattern: '^cargo expand( -q| --quiet)? main$'
placeholder: cargo expand …
```

```command
id: expand-ugly
question: Print the whole crate's expansion as the compiler prints it, without rustfmt.
accept: [cargo expand --ugly]
pattern: '^cargo expand( -q| --quiet)? --ugly$'
placeholder: cargo expand …
```

## Practice

```task
id: square-once
title: Evaluate it once
goal: |
  `~/lab/square-once` is a library with the lesson's first `square!`, which writes its argument twice: `square!(next())` calls `next` twice, and multiplies two different numbers.

  Make `square!` evaluate its argument once, so that:

  - `square!(7)` is 49, `square!(2 + 3)` is 25, and `square!(1.5)` is 2.25;
  - `square!(next())`, with a `next` that counts its calls, calls it once.

  Keep the `#[macro_export]`: it lets the tests, which are another crate, use the macro. hygiene-and-scoping explains it. To see what a call becomes, write a test in `src/lib.rs` that calls it, and run `cargo expand --tests`.
hints:
  - "Evaluate `$x` into a variable, and multiply the variable: `let x = $x; x * x`."
  - "A call to `square!` is an expression, so the transcriber must be one: put the `let` and the `x * x` in a block, with a second pair of braces, `($x:expr) => {{ … }};`."
folder: /home/learner/lab/square-once
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/square-once/Cargo.toml ]; then
    pkg /home/learner/lab/square-once
    cat > /home/learner/lab/square-once/src/lib.rs <<'RS'
  /// The square of `$x`, an expression of any type that `*` works on.
  #[macro_export]
  macro_rules! square {
      ($x:expr) => {
          $x * $x
      };
  }
  RS
  fi
checks:
  - name: square! gives the square, and evaluates its argument once
    run: |
      sy-test /home/learner/lab/square-once <<'RS'
      use square_once::square;

      #[test]
      fn squares() {
          assert_eq!(square!(7), 49);
          assert_eq!(square!(2 + 3), 25);
          assert_eq!(square!(-4i64), 16);
          assert_eq!(square!(1.5), 2.25);
      }

      #[test]
      fn evaluates_once() {
          let mut calls = 0;
          let mut next = || {
              calls += 1;
              calls * 3
          };
          assert_eq!(square!(next()), 9);
          assert_eq!(calls, 1);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/square-once
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/square-once
  cat > src/lib.rs <<'RS'
  /// The square of `$x`, an expression of any type that `*` works on. `$x` is evaluated once.
  #[macro_export]
  macro_rules! square {
      ($x:expr) => {{
          let x = $x;
          x * x
      }};
  }
  RS
  cargo build
```

```task
id: status-order
title: Rules in the right order
goal: |
  In `~/lab/status`, `status!` gives an HTTP status code as a `u16`: `status!(ok)` is meant to be 200, `status!(not_found)` 404 and `status!(teapot)` 418, and any other expression, such as `status!(503)` or `status!(code)`, is meant to pass through as it is. Its rules are in the wrong order, and `status!(ok)` doesn't compile.

  Fix the order, so that the names give their codes and every other expression passes through. Don't change what the rules match or what they give.
hints:
  - "Rules are tried in order, and the first that matches is used. `ok` is an expression, a path, so `($code:expr)`, first, takes it, and the code becomes `ok`, a variable no one defined."
  - "Put the rules for `ok`, `not_found` and `teapot` before `($code:expr)`. Numbers and other expressions still reach it, last."
folder: /home/learner/lab/status
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/status/Cargo.toml ]; then
    pkg /home/learner/lab/status
    cat > /home/learner/lab/status/src/lib.rs <<'RS'
  /// An HTTP status code, as a `u16`: a name this macro knows, or any expression that gives one.
  #[macro_export]
  macro_rules! status {
      ($code:expr) => {{
          let code: u16 = $code;
          code
      }};
      (ok) => {
          200u16
      };
      (not_found) => {
          404u16
      };
      (teapot) => {
          418u16
      };
  }
  RS
  fi
checks:
  - name: The names give their codes, and other expressions pass through
    run: |
      sy-test /home/learner/lab/status <<'RS'
      use status::status;

      #[test]
      fn names() {
          assert_eq!(status!(ok), 200);
          assert_eq!(status!(not_found), 404);
          assert_eq!(status!(teapot), 418);
      }

      #[test]
      fn expressions() {
          assert_eq!(status!(503), 503);
          let code = 302;
          assert_eq!(status!(code), 302);
          assert_eq!(status!(400 + 1), 401);
          let n: u16 = status!(ok);
          assert_eq!(n, 200);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/status
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/status
  cat > src/lib.rs <<'RS'
  /// An HTTP status code, as a `u16`: a name this macro knows, or any expression that gives one.
  #[macro_export]
  macro_rules! status {
      (ok) => {
          200u16
      };
      (not_found) => {
          404u16
      };
      (teapot) => {
          418u16
      };
      ($code:expr) => {{
          let code: u16 = $code;
          code
      }};
  }
  RS
  cargo build
```

```task
id: unit-macro
title: One macro for every unit
goal: |
  `~/lab/units` has three types, `Meters`, `Grams` and `Seconds`, each a struct around one number with the same derives and the same two methods, `new` and `value`, written out three times. A fourth is wanted, `Liters`, around an `f64`.

  Write a macro, `unit!`, that writes one such type, and use it for all four:

  - `unit!(Meters, f64);` defines `pub struct Meters(f64)`, with the same derives, and `Meters::new(value)` and `.value()`;
  - `Meters`, `Grams`, `Seconds` and `Liters` are all defined by `unit!`, with their inner types: `f64`, `u32`, `f64`, `f64`;
  - `struct` is written once in `src/lib.rs`, in the macro.

  The macro needs no `#[macro_export]`: it's only called in `src/lib.rs`. The types it defines are `pub`, as before.
hints:
  - "Two metavariables: `($name:ident, $inner:ty)`. The transcriber is the code of one type, with `$name` for `Meters` and `$inner` for `f64`."
  - "The transcriber can hold several items: the struct with its `#[derive(…)]`, then `impl $name { … }`. `Self` works inside the impl as usual."
  - "Calls go where items go, after the macro, each ending in `;`: `unit!(Grams, u32);`."
folder: /home/learner/lab/units
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/units/Cargo.toml ]; then
    pkg /home/learner/lab/units
    cat > /home/learner/lab/units/src/lib.rs <<'RS'
  // a length
  #[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
  pub struct Meters(f64);

  impl Meters {
      pub fn new(value: f64) -> Self {
          Self(value)
      }

      pub fn value(self) -> f64 {
          self.0
      }
  }

  // a weight
  #[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
  pub struct Grams(u32);

  impl Grams {
      pub fn new(value: u32) -> Self {
          Self(value)
      }

      pub fn value(self) -> u32 {
          self.0
      }
  }

  // a duration
  #[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
  pub struct Seconds(f64);

  impl Seconds {
      pub fn new(value: f64) -> Self {
          Self(value)
      }

      pub fn value(self) -> f64 {
          self.0
      }
  }
  RS
  fi
checks:
  - name: The four types work as before
    run: |
      sy-test /home/learner/lab/units <<'RS'
      use units::{Grams, Liters, Meters, Seconds};

      #[test]
      fn new_and_value() {
          assert_eq!(Meters::new(3.5).value(), 3.5);
          assert_eq!(Grams::new(7).value(), 7u32);
          assert_eq!(Seconds::new(9.58).value(), 9.58);
          assert_eq!(Liters::new(1.5).value(), 1.5f64);
      }

      #[test]
      fn derives() {
          assert!(Grams::new(7) < Grams::new(9));
          assert_eq!(format!("{:?}", Meters::new(1.0)), "Meters(1.0)");
          assert_eq!(format!("{:?}", Liters::new(0.5)), "Liters(0.5)");
          let a = Liters::new(2.0);
          let b = a;
          assert_eq!(a, b);
      }
      RS
    expect: ok
    timeout: 120
  - name: struct is written once, in the macro
    run: grep -c -E '^\s*(pub )?struct ' /home/learner/lab/units/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/units
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/units
  cat > src/lib.rs <<'RS'
  /// Defines `$name`, a unit around one `$inner`, with `new` and `value`.
  macro_rules! unit {
      ($name:ident, $inner:ty) => {
          #[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
          pub struct $name($inner);

          impl $name {
              pub fn new(value: $inner) -> Self {
                  Self(value)
              }

              pub fn value(self) -> $inner {
                  self.0
              }
          }
      };
  }

  // a length
  unit!(Meters, f64);
  // a weight
  unit!(Grams, u32);
  // a duration
  unit!(Seconds, f64);
  // a volume
  unit!(Liters, f64);
  RS
  cargo build
```
