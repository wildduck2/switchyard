---
id: advanced-types
title: "Advanced types"
summary: "A newtype makes a new type, and a type alias only a new name: this lesson shows what each catches and allows, down to E0390 for an impl on an alias. It shortens long and generic types with aliases, as `std::io::Result` does, and sees that bounds on an alias aren't checked. It follows the never type `!` through `continue`, `panic!`, `exit` and `loop`, and the uninhabited `Infallible` into a `let` with no `else`. And it puts dynamically sized types behind pointers: their sizes, `?Sized` parameters, a struct whose last field is unsized, and traits implemented for `str`."
minutes: 55
objectives:
  - "Use a newtype to keep values of one representation apart, and say what a type alias doesn't catch, and can't have"
  - "Name long and generic types with type aliases, and read the type_alias_bounds warning"
  - "Use `!` in diverging functions and match arms, read E0308 for a function that returns, and use an uninhabited error type in an irrefutable pattern"
  - "Handle dynamically sized types behind pointers, write `?Sized` functions, structs and impls, and read the E0277s that keep them sized"
sources:
  - title: The Rust Programming Language, 20.3 Advanced Types
    url: https://doc.rust-lang.org/book/ch20-03-advanced-types.html
  - title: The Rust Reference, Type aliases
    url: https://doc.rust-lang.org/reference/items/type-aliases.html
  - title: The Rust Reference, Never type
    url: https://doc.rust-lang.org/reference/types/never.html
  - title: The Rust Reference, Dynamically sized types
    url: https://doc.rust-lang.org/reference/dynamically-sized-types.html
  - title: The Rust Reference, Type coercions
    url: https://doc.rust-lang.org/reference/type-coercions.html#unsized-coercions
  - title: The standard library, Infallible
    url: https://doc.rust-lang.org/std/convert/enum.Infallible.html
  - title: The standard library, never
    url: https://doc.rust-lang.org/std/primitive.never.html
  - title: The standard library, size_of_val
    url: https://doc.rust-lang.org/std/mem/fn.size_of_val.html
  - title: Rust error codes, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
  - title: Rust error codes, E0390
    url: https://doc.rust-lang.org/error_codes/E0390.html
  - title: Rust error codes, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
  - title: Rust error codes, E0658
    url: https://doc.rust-lang.org/error_codes/E0658.html
  - title: Rust error codes, E0005
    url: https://doc.rust-lang.org/error_codes/E0005.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
resources:
  - title: Rust API Guidelines, C-NEWTYPE
    url: https://rust-lang.github.io/api-guidelines/type-safety.html#c-newtype
    kind: guide
    note: "\"Newtypes can statically distinguish between different interpretations of an underlying type.\" Its example is this lesson's in other units, `Miles(pub f64)` and `Kilometers(pub f64)`, and a function that takes `Miles` \"cannot accidentally be called with a Kilometers value. The compiler will remind us to perform the conversion, thus averting certain catastrophic bugs.\""
---

## Newtypes that keep values apart

The previous lesson wrapped a `Vec<String>` to put a trait on it. The Book: "The newtype pattern is also useful for tasks beyond those we’ve discussed so far, including statically enforcing that values are never confused and indicating the units of a value." Two lengths, both `f64` inside, in a new package:

```console runnable
$ cargo new units
    Creating binary (application) `units` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `cargo new units` makes a binary package. Every package in this lesson is in `~/lab`, and each is a binary.

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone, Copy)]
struct Meters(f64);

#[derive(Debug, Clone, Copy)]
struct Feet(f64);

fn climb(height: Meters, step: Meters) -> Meters {
    Meters(height.0 + step.0)
}

fn main() {
    let wall = Meters(3.0);
    let ladder = Feet(10.0);
    println!("{:?}", climb(wall, ladder));
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:14:34
   |
14 |     println!("{:?}", climb(wall, ladder));
   |                      -----       ^^^^^^ expected `Meters`, found `Feet`
   |                      |
   |                      arguments to this function are incorrect
   |
note: function defined here
  --> src/main.rs:7:4
   |
 7 | fn climb(height: Meters, step: Meters) -> Meters {
   |    ^^^^^                 ------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `units` (bin "units") due to 1 previous error
```

- `struct Meters(f64)` and `struct Feet(f64)` hold the same `f64`, and are different types. `#[derive(Debug, Clone, Copy)]` lets them be printed with `{:?}` and copied, as an `f64` is.
- `climb` takes two `Meters`. `climb(wall, ladder)` passes a `Feet` as the second: E0308, "Expected type did not match the received type." `expected `Meters`, found `Feet``, and `arguments to this function are incorrect`.
- The `note:` shows the function, with the parameter that didn't match underlined: `step: Meters`.

A ladder measured in feet is still a length, and a conversion makes it one in meters:

```console runnable
$ sed -n '11,22p' src/main.rs
impl From<Feet> for Meters {
    fn from(feet: Feet) -> Meters {
        Meters(feet.0 * 0.3048)
    }
}

fn main() {
    let wall = Meters(3.0);
    let ladder = Feet(10.0);
    println!("{:?}", climb(wall, ladder.into()));
}
$ cargo run -q
Meters(6.048)
```

- `sed -n '11,22p'` shows the new lines: `impl From<Feet> for Meters`, which multiplies by 0.3048, the meters in a foot, and a `main` that passes `ladder.into()`.
- `into()` comes from the standard library's blanket impl of `Into` for every `From`, which [[generics-and-traits]] found in its source. The parameter's type, `Meters`, says what to convert into.
- `Meters(6.048)`: 3 and 10 × 0.3048. `{:?}` prints the struct's name and its field.

The conversion is in the code where it happens, and can't be forgotten: leaving out `.into()` is the error above.

## Type aliases

The Book: "Rust provides the ability to declare a type alias to give an existing type another name." The Reference: "A type alias defines a new name for an existing type in the type namespace of the module or block where it is located." The Book's `Kilometers`, and a `Miles` alongside it:

```console runnable
$ cargo new aliases
    Creating binary (application) `aliases` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
type Kilometers = i32;
type Miles = i32;

fn double(distance: Kilometers) -> Kilometers {
    distance * 2
}

fn main() {
    let x: i32 = 5;
    let y: Kilometers = 5;
    println!("x + y = {}", x + y);
    let trip: Miles = 30;
    println!("{}", double(trip));
}
$ cargo run -q
x + y = 10
60
```

- `type Kilometers = i32;` and `type Miles = i32;` declare two names for `i32`. Neither is a new type.
- `x + y = 10`: `x` is an `i32` and `y` a `Kilometers`, and they add as two `i32`s. The Book: "Because Kilometers and i32 are the same type, we can add values of both types and can pass Kilometers values to functions that take i32 parameters."
- `double(trip)` passes a `Miles` to a function that takes `Kilometers`: no error, and `60`. The Book: "if we mix up Kilometers and i32 values somewhere, the compiler will not give us an error." The newtypes above caught the same mistake.

### An alias has no impls of its own

A method for `Kilometers`, in an `impl` block of its own:

```console runnable
$ sed -n '8,17p' src/main.rs
impl Kilometers {
    fn to_miles(self) -> f64 {
        f64::from(self) * 0.621
    }
}

fn main() {
    let trip: Kilometers = 30;
    println!("{}", trip.to_miles());
}
$ cargo build -q
error[E0390]: cannot define inherent `impl` for primitive types
 --> src/main.rs:8:1
  |
8 | impl Kilometers {
  | ^^^^^^^^^^^^^^^
  |
  = help: consider using an extension trait instead

error[E0599]: no method named `to_miles` found for type `i32` in the current scope
  --> src/main.rs:16:25
   |
16 |     println!("{}", trip.to_miles());
   |                         ^^^^^^^^
   |
help: there is a method `to_le` with a similar name
   |
16 -     println!("{}", trip.to_miles());
16 +     println!("{}", trip.to_le());
   |

Some errors have detailed explanations: E0390, E0599.
For more information about an error, try `rustc --explain E0390`.
error: could not compile `aliases` (bin "aliases") due to 2 previous errors
```

- `sed -n '8,17p'` shows the new lines: `impl Kilometers` with `to_miles`, and a `main` that calls it.
- E0390, "A method or constant was implemented on a primitive type." `cannot define inherent `impl` for primitive types`: `impl Kilometers` is `impl i32`, and inherent impls on a type are only allowed in the crate that defines it, here the standard library. The `help:` suggests an extension trait: a trait of the crate's own, with `to_miles` in it, implemented for `i32`.
- E0599, `no method named `to_miles` found for type `i32``: rustc reports the type as `i32`, since that's what `trip` is. The `help:` offers `to_le`, an `i32` method with a similar name, which converts to little-endian, and has nothing to do with miles.

A newtype, `struct Kilometers(i32)`, would be local, and could have any methods.

### Naming a long type

The Book: "The main use case for type synonyms is to reduce repetition." Its `Thunk`, a boxed closure, with the two functions given bodies:

```console runnable
$ cat src/main.rs
type Thunk = Box<dyn Fn() + Send + 'static>;

fn takes_long_type(f: Thunk) {
    f();
}

fn returns_long_type() -> Thunk {
    Box::new(|| println!("from returns_long_type"))
}

fn main() {
    let f: Thunk = Box::new(|| println!("hi"));
    takes_long_type(f);
    takes_long_type(returns_long_type());
}
$ cargo run -q
hi
from returns_long_type
```

- `type Thunk = Box<dyn Fn() + Send + 'static>;`: a box of any closure that can be called through `&self`, sent to another thread, and holds no borrows. [[closures-and-iterators]] made such boxes.
- `takes_long_type(f: Thunk)` calls the closure it's given, and `returns_long_type() -> Thunk` returns one. The type is written once, and the signatures say `Thunk`.
- `hi`, then `from returns_long_type`. The Book: "thunk is a word for code to be evaluated at a later time, so it’s an appropriate name for a closure that gets stored".

### A generic alias: `io::Result`

An alias can take type parameters. The Book: "Type aliases are also commonly used with the Result<T, E> type for reducing repetition." [[modules-and-crates]] declared a `Result<T>` of its own. The standard library's, and a function that uses it:

```console runnable
$ cd $(rustc --print sysroot)/lib/rustlib/src/rust/library && grep -rn "^pub type Result<T>" core/src/io/ && grep -n -B2 "Repeat, Result" std/src/io/mod.rs
core/src/io/error.rs:72:pub type Result<T> = result::Result<T, Error>;
312-pub use alloc_crate::io::{
313-    BufRead, BufReader, BufWriter, Bytes, Chain, Cursor, Empty, Error, ErrorKind, IntoInnerError,
314:    LineWriter, Lines, Read, Repeat, Result, Seek, SeekFrom, Sink, Split, Take, Write, copy, empty,
$ cat src/main.rs
use std::io::{self, Write};

fn report(out: &mut impl Write, total: u32) -> io::Result<()> {
    writeln!(out, "total: {total}")?;
    out.flush()
}

fn main() -> io::Result<()> {
    report(&mut io::stdout(), 42)?;
    let mut saved = Vec::new();
    report(&mut saved, 7)?;
    println!("{:?}", String::from_utf8(saved));
    Ok(())
}
$ cargo run -q
total: 42
Ok("total: 7\n")
```

- `cd $(rustc --print sysroot)/lib/rustlib/src/rust/library` moves to the standard library's source, the `rust-src` component [[modules-and-crates]] read the prelude in. `grep -rn` finds the alias on line 72 of `core/src/io/error.rs`: `pub type Result<T> = result::Result<T, Error>;`. `Result<T>` has one parameter, and the error type is filled in.
- In Rust 1.99, `io::Error` and this alias are defined in `core`, and `std::io` re-exports them. The second `grep` shows lines 312 to 314 of `std/src/io/mod.rs`: `pub use alloc_crate::io::{`, with `Result` among the names. `alloc` re-exports `core`'s in the same way. Whatever the path, `std::io::Result<T>` is `std::result::Result<T, std::io::Error>`.
- `report` returns an `io::Result<()>`. `writeln!` on an `impl Write` returns one too, and `?` passes its error on, as with any `Result`. The Book: "Because it’s an alias, it’s just another Result<T, E>, which means we can use any methods that work on Result<T, E> with it, as well as special syntax like the ? operator."
- `total: 42` is written to standard output. `report(&mut saved, 7)` writes into a `Vec<u8>`, which also implements `Write`, and `String::from_utf8` turns its bytes into a `String`, `Ok("total: 7\n")`. `main` returns `io::Result<()>` too.

### Bounds on an alias aren't checked

A generic alias with a bound on its parameter:

```console runnable
$ cat src/main.rs
use std::fmt::Display;

type Pair<T: Display> = (T, T);

fn main() {
    let words: Pair<&str> = ("left", "right");
    let lists: Pair<Vec<i32>> = (vec![1], vec![2, 3]);
    println!("{words:?} {lists:?}");
}
$ cargo run -q
warning: bounds on generic parameters in type aliases are not enforced
 --> src/main.rs:3:14
  |
3 | type Pair<T: Display> = (T, T);
  |              ^^^^^^^ will not be checked at usage sites of the type alias
  |
  = note: this is a known limitation of the type checker that may be lifted in a future edition.
          see issue #112792 <https://github.com/rust-lang/rust/issues/112792> for more information
  = note: `#[warn(type_alias_bounds)]` on by default
help: remove this bound
  |
3 - type Pair<T: Display> = (T, T);
3 + type Pair<T> = (T, T);
  |

("left", "right") ([1], [2, 3])
```

- `type Pair<T: Display> = (T, T);` says `T` must be `Display`. `Pair<Vec<i32>>` uses a `Vec<i32>`, which isn't.
- The warning: `bounds on generic parameters in type aliases are not enforced`, and the bound `will not be checked at usage sites of the type alias`. The `note:` calls it `a known limitation of the type checker`, and gives the issue that tracks it. The lint is `type_alias_bounds`.
- The program runs: `("left", "right") ([1], [2, 3])`. `Pair<Vec<i32>>` is `(Vec<i32>, Vec<i32>)`, and nothing checked the bound. The `help:` is to remove it, so the alias doesn't claim what it doesn't check.

## The never type

The Book: "Rust has a special type named ! that’s known in type theory lingo as the empty type because it has no values. We prefer to call it the never type because it stands in the place of the return type when a function will never return." [[enums-and-patterns]] met it as the type `let … else` requires of its `else` block. A new package:

```console runnable
$ cargo new never
    Creating binary (application) `never` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

First, why it's needed. The arms of a `match` must have one type, so this doesn't compile:

```console runnable
$ cat src/main.rs
fn main() {
    let guess = "3";
    let guess = match guess.trim().parse::<u32>() {
        Ok(_) => 5,
        Err(_) => "hello",
    };
    println!("{guess}");
}
$ cargo build -q
error[E0308]: `match` arms have incompatible types
 --> src/main.rs:5:19
  |
3 |       let guess = match guess.trim().parse::<u32>() {
  |  _________________-
4 | |         Ok(_) => 5,
  | |                  - this is found to be of type `{integer}`
5 | |         Err(_) => "hello",
  | |                   ^^^^^^^ expected integer, found `&str`
6 | |     };
  | |_____- `match` arms have incompatible types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `never` (bin "never") due to 1 previous error
```

- One arm is `5`, an integer, and the other `"hello"`, a `&str`. `guess` would need both types.
- E0308, `` `match` arms have incompatible types``. The first arm is `found to be of type `{integer}``, an integer whose exact type isn't decided yet, and the second is `expected integer, found `&str``.

### `continue` has the type `!`

The Book's guessing game skipped bad input with `continue` in an arm. The same, over a list:

```console runnable
$ cat src/main.rs
fn main() {
    let inputs = ["42", "seven", " 8 ", "-1"];
    let mut total = 0;
    for input in inputs {
        let n: u32 = match input.trim().parse() {
            Ok(n) => n,
            Err(_) => continue,
        };
        println!("{input:?} -> {n}");
        total += n;
    }
    println!("total {total}");
}
$ cargo run -q
"42" -> 42
" 8 " -> 8
total 50
```

- `let n: u32 = match …` has an arm that gives a `u32`, `Ok(n) => n`, and an arm that's `continue`. The Book: "continue has a ! value. That is, when Rust computes the type of guess, it looks at both match arms, the former with a value of u32 and the latter with a ! value. Because ! can never have a value, Rust decides that the type of guess is u32."
- The Reference: "Expressions of type ! can be coerced into any other type." An arm of type `!` fits any `match`, since it never produces the value.
- `"42" -> 42` and `" 8 " -> 8`: `trim` removes the spaces before parsing. `"seven"` and `"-1"` don't parse as `u32`, so their `continue`s skip the rest of the loop body, the `println!` included: `total 50`.

### Diverging functions

The Book: "Functions that return never are called diverging functions." `std::process::exit` is one, and a function of the program's own can be another:

```console runnable
$ cat src/main.rs
fn fail(message: &str) -> ! {
    eprintln!("error: {message}");
    std::process::exit(2)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let count: usize = match args.get(1) {
        Some(text) => text.parse().unwrap_or_else(|_| fail("not a number")),
        None => fail("missing count"),
    };
    println!("{}", "*".repeat(count));
}
$ cargo run -q -- 3
***
$ cargo run -q -- three; echo "exit $?"
error: not a number
exit 2
$ cargo run -q; echo "exit $?"
error: missing count
exit 2
```

- `fn fail(message: &str) -> !` prints to standard error and calls `std::process::exit(2)`, whose return type is `!`: it ends the process with status 2, and never returns.
- `None => fail("missing count")` is an arm of type `!` in a `match` whose type is `usize`.
- `unwrap_or_else(|_| fail("not a number"))`: the closure's body has type `!`, and it coerces to what `unwrap_or_else` needs the closure to return, the `usize`.
- `cargo run -q -- 3` passes `3` to the program, after the `--`: `***`.
- With `three`, `parse` fails: `error: not a number`, then `exit 2`, the status `echo "exit $?"` printed. With no argument, `args.get(1)` is `None`: `error: missing count`, and `exit 2`. `count` was never given a value, and didn't need one.

A function whose return type is `!` has to really not return:

```console runnable
$ sed -n '1,3p' src/main.rs
fn fail(message: &str) -> ! {
    eprintln!("error: {message}");
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:1:27
  |
1 | fn fail(message: &str) -> ! {
  |    ----                   ^ expected `!`, found `()`
  |    |
  |    implicitly returns `()` as its body has no tail or `return` expression
  |
  = note:   expected type `!`
          found unit type `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `never` (bin "never") due to 1 previous error
```

- `sed -n '1,3p'` shows `fail` without the `exit`. `main` is unchanged.
- E0308 at the return type: `expected `!`, found `()``. The function `implicitly returns `()` as its body has no tail or `return` expression`. Reaching the end of the body is returning.
- The `note:` gives the two types in full: `expected type `!``, and `found unit type `()``.

`loop` is the third kind of expression the Book gives. A loop that never ends has type `!`, and one with a `break` has a value:

```console runnable
$ cat src/main.rs
fn wait_for(ready: impl Fn(u32) -> bool) -> ! {
    let mut tries = 0;
    loop {
        tries += 1;
        if ready(tries) {
            break;
        }
    }
}

fn main() {
    wait_for(|tries| tries == 3);
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:6:13
  |
1 | fn wait_for(ready: impl Fn(u32) -> bool) -> ! {
  |                                             - expected `!` because of this return type
2 |     let mut tries = 0;
3 |     loop {
  |     ---- this loop is expected to be of type `!`
...
6 |             break;
  |             ^^^^^ expected `!`, found `()`
  |
  = note:   expected type `!`
          found unit type `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `never` (bin "never") due to 1 previous error
```

- `wait_for` is declared `-> !`, and its `loop` has a `break`.
- E0308, `expected `!`, found `()``, pointing at the `break`. The labels trace why: `expected `!` because of this return type`, and `this loop is expected to be of type `!`` because it's the function's last expression. A `break` with no value makes the loop's value `()`. The Book: "this wouldn’t be true if we included a break, because the loop would terminate when it got to the break."

### `!` as a type, elsewhere

The Reference: "The ! type can only appear in function return types presently, indicating it is a diverging function that never returns." A variable of type `!`:

```console runnable
$ cat src/main.rs
fn main() {
    let nothing: ! = panic!("no value");
}
$ cargo build -q
error[E0658]: the `!` type is experimental
 --> src/main.rs:2:18
  |
2 |     let nothing: ! = panic!("no value");
  |                  ^
  |
  = note: see issue #35121 <https://github.com/rust-lang/rust/issues/35121> for more information

warning: unused variable: `nothing`
 --> src/main.rs:2:9
  |
2 |     let nothing: ! = panic!("no value");
  |         ^^^^^^^ help: if this is intentional, prefix it with an underscore: `_nothing`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0658`.
error: could not compile `never` (bin "never") due to 1 previous error; 1 warning emitted
```

- `panic!` has type `!`, and the annotation names that type for the variable.
- E0658, "An unstable feature was used." `the `!` type is experimental`, and the `note:` gives issue #35121, which tracks the never type as a type of its own. On stable Rust 1.99, `!` is written only as a return type.
- The warning, `unused variable: `nothing``, is about the variable, which nothing reads. Its `help:` suggests `_nothing` if that's intended, and the `note:` names the lint, `unused_variables`, on by default.

### An empty enum: `Infallible`

A type with no values is called uninhabited. Stable Rust has another: an enum with no variants. The standard library's is `Infallible`, "The error type for errors that can never happen." Its documentation: "Since this enum has no variant, a value of this type can never actually exist. This can be useful for generic APIs that use Result and parameterize the error type, to indicate that the result is always Ok." Parsing a `String` from a `&str` can't fail, and its error type is `Infallible`:

```console runnable
$ cat src/main.rs
use std::convert::Infallible;
use std::mem::size_of;

fn main() {
    let parsed: Result<String, Infallible> = "café".parse();
    let Ok(text) = parsed;
    println!("{text}");
    println!(
        "{} {} {}",
        size_of::<Infallible>(),
        size_of::<String>(),
        size_of::<Result<String, Infallible>>()
    );
}
$ cargo run -q
café
0 24 24
```

- `let parsed: Result<String, Infallible> = "café".parse();` compiles, so that's the type `parse` returns for a `String`.
- `let Ok(text) = parsed;` has no `else`. A `let` pattern must match every possible value, and the only other value a `Result` could have is an `Err` holding an `Infallible`, which can't exist. So `Ok(text)` covers all the values, and `text` is `café`.
- `0 24 24`: `Infallible` takes no space, and `Result<String, Infallible>` takes the 24 bytes of a `String`, a pointer, a capacity and a length. With no `Err` values, the `Result` needs nothing to tell the two variants apart.

With an error type that has values, the same `let` is refused:

```console runnable
$ cat src/main.rs
fn main() {
    let parsed: Result<u32, _> = "12".parse();
    let Ok(n) = parsed;
    println!("{n}");
}
$ cargo build -q
error[E0005]: refutable pattern in local binding
 --> src/main.rs:3:9
  |
3 |     let Ok(n) = parsed;
  |         ^^^^^ pattern `Err(_)` not covered
  |
  = note: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant
  = note: for more information, visit https://doc.rust-lang.org/book/ch19-02-refutability.html
  = note: the matched value is of type `Result<u32, ParseIntError>`
help: you might want to use `let...else` to handle the variant that isn't matched
  |
3 |     let Ok(n) = parsed else { todo!() };
  |                        ++++++++++++++++

For more information about this error, try `rustc --explain E0005`.
error: could not compile `never` (bin "never") due to 1 previous error
```

- `"12".parse()` into a `Result<u32, _>`: a `u32` can fail to parse, and its error type is `ParseIntError`, as the `note:` says, `Result<u32, ParseIntError>`.
- E0005, "Patterns used to bind names must be irrefutable". `pattern `Err(_)` not covered`. The first `note:` says the same: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant. The second links the Book's chapter on refutability.
- The `help:` is `let...else`, `to handle the variant that isn't matched`, with `todo!()` for the `else` block, which must diverge.

## Dynamically sized types

The Reference: "A type with a size that is known only at run-time is called a dynamically sized type (DST) or, informally, an unsized type. Slices, trait objects, and str are examples of DSTs." [[smart-pointers]] measured pointers to them, and [[generics-and-traits]] relaxed a `Sized` bound with `?Sized`. This section goes further. A new package, and the Book's example:

```console runnable
$ cargo new sizes
    Creating binary (application) `sizes` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
fn main() {
    let s1: str = "Hello there!";
    let s2: str = "How's it going?";
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:2:19
  |
2 |     let s1: str = "Hello there!";
  |             ---   ^^^^^^^^^^^^^^ expected `str`, found `&str`
  |             |
  |             expected due to this

error[E0308]: mismatched types
 --> src/main.rs:3:19
  |
3 |     let s2: str = "How's it going?";
  |             ---   ^^^^^^^^^^^^^^^^^ expected `str`, found `&str`
  |             |
  |             expected due to this

error[E0277]: the size for values of type `str` cannot be known at compilation time
 --> src/main.rs:2:9
  |
2 |     let s1: str = "Hello there!";
  |         ^^ doesn't have a size known at compile-time
  |
  = help: the trait `Sized` is not implemented for `str`
  = note: all local variables must have a statically known size
help: consider borrowing here
  |
2 |     let s1: &str = "Hello there!";
  |             +

error[E0277]: the size for values of type `str` cannot be known at compilation time
 --> src/main.rs:3:9
  |
3 |     let s2: str = "How's it going?";
  |         ^^ doesn't have a size known at compile-time
  |
  = help: the trait `Sized` is not implemented for `str`
  = note: all local variables must have a statically known size
help: consider borrowing here
  |
3 |     let s2: &str = "How's it going?";
  |             +

Some errors have detailed explanations: E0277, E0308.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `sizes` (bin "sizes") due to 4 previous errors
```

- `let s1: str = "Hello there!";` asks for a variable of type `str`. Four errors, two for each line.
- The E0308s: `expected `str`, found `&str``. A string literal is a `&str`, a reference to text stored in the program.
- The E0277s: `the size for values of type `str` cannot be known at compilation time`. The `help:` says `the trait `Sized` is not implemented for `str``, and the `note:` gives the rule, `all local variables must have a statically known size`. The `help:` borrows: `let s1: &str`, the `+` marking the `&` to add.
- The Book: "Rust needs to know how much memory to allocate for any value of a particular type, and all values of a type must use the same amount of memory. If Rust allowed us to write this code, these two str values would need to take up the same amount of space. But they have different lengths: s1 needs 12 bytes of storage and s2 needs 15."

### Pointers to DSTs carry their metadata

The Reference: "Pointer types to DSTs are sized but have twice the size of pointers to sized types, since they also store metadata". Measured:

```console runnable
$ cat src/main.rs
use std::fmt::Display;
use std::mem::{size_of, size_of_val};

fn main() {
    println!(
        "&u8 {}, &str {}, &[u16] {}, &dyn Display {}",
        size_of::<&u8>(),
        size_of::<&str>(),
        size_of::<&[u16]>(),
        size_of::<&dyn Display>()
    );
    let text: &str = "café";
    let numbers: &[u16] = &[1, 2, 3];
    let shown: &dyn Display = &3.5_f64;
    println!(
        "{} {} {}",
        size_of_val(text),
        size_of_val(numbers),
        size_of_val(shown)
    );
    let boxed: Box<str> = Box::from("Hello there!");
    println!("{} {}", size_of_val(&boxed), size_of_val(&*boxed));
}
$ cargo run -q
&u8 8, &str 16, &[u16] 16, &dyn Display 16
5 6 8
16 12
```

- `size_of::<&u8>()` is 8: a reference to a sized type is an address. `&str`, `&[u16]` and `&dyn Display` are 16: an address and a second word, the metadata. The Reference: "Pointers to slices store the number of elements; pointers to str store the length in bytes." And "Pointers to trait objects store a pointer to a vtable."
- `size_of_val` takes a reference to a value, sized or not, and returns the size of the value itself: `5` for `"café"`, whose `é` is two bytes; `6` for three `u16`s; `8` for the `3.5_f64` behind the `&dyn Display`, a size it reads from the vtable.
- `Box::from("Hello there!")` copies the text to the heap, and `Box<str>` is another pointer to a DST: `size_of_val(&boxed)` is the box, `16`, and `size_of_val(&*boxed)` is the `str` it holds, the `12` bytes of `Hello there!`.

The Book: "The golden rule of dynamically sized types is that we must always put values of dynamically sized types behind a pointer of some kind."

### `?Sized` parameters go behind a pointer

The Book: "Rust implicitly adds a bound on Sized to every generic function", and "A trait bound on ?Sized means “T may or may not be Sized,” and this notation overrides the default that generic types must have a known size at compile time." Relaxing the bound on a parameter taken by value:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;
use std::mem::size_of_val;

fn describe<T: Debug + ?Sized>(value: T) -> String {
    format!("{value:?} in {} bytes", size_of_val(&value))
}

fn main() {
    println!("{}", describe(5_u8));
}
$ cargo build -q
error[E0277]: the size for values of type `T` cannot be known at compilation time
 --> src/main.rs:4:39
  |
4 | fn describe<T: Debug + ?Sized>(value: T) -> String {
  |             -                         ^ doesn't have a size known at compile-time
  |             |
  |             this type parameter needs to be `Sized`
  |
help: consider removing the `?Sized` bound to make the type parameter `Sized`
  |
4 - fn describe<T: Debug + ?Sized>(value: T) -> String {
4 + fn describe<T: Debug>(value: T) -> String {
  |
help: function arguments must have a statically known size, borrowed types always have a known size
  |
4 | fn describe<T: Debug + ?Sized>(value: &T) -> String {
  |                                       +

error[E0277]: the size for values of type `T` cannot be known at compilation time
 --> src/main.rs:5:14
  |
4 | fn describe<T: Debug + ?Sized>(value: T) -> String {
  |             - this type parameter needs to be `Sized`
5 |     format!("{value:?} in {} bytes", size_of_val(&value))
  |              ^^^^^^^^^ doesn't have a size known at compile-time
  |
help: consider removing the `?Sized` bound to make the type parameter `Sized`
  |
4 - fn describe<T: Debug + ?Sized>(value: T) -> String {
4 + fn describe<T: Debug>(value: T) -> String {
  |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `sizes` (bin "sizes") due to 2 previous errors
```

- `fn describe<T: Debug + ?Sized>(value: T)` takes a `T` by value. If `T` were `str`, `value` would be a `str` parameter, which can't exist.
- E0277 twice, `the size for values of type `T` cannot be known at compilation time`: at the parameter, and again where `{value:?}` uses it. Both point back at `T`: `this type parameter needs to be `Sized``. The call, `describe(5_u8)`, isn't what's refused: the function is, for every `T` it allows.
- Two `help:`s for the first: remove `?Sized`, or take a reference, `value: &T`: `function arguments must have a statically known size, borrowed types always have a known size`. The second error offers only the first. The Reference: "Variables, function parameters, const items, and static items must be Sized."

Taking `&T`, as the Book's `fn generic<T: ?Sized>(t: &T)` does:

```console runnable
$ sed -n '4,16p' src/main.rs
fn describe<T: Debug + ?Sized>(value: &T) -> String {
    format!("{value:?} in {} bytes", size_of_val(value))
}

fn main() {
    println!("{}", describe(&5_u8));
    println!("{}", describe("café"));
    println!("{}", describe(&[1_u16, 2, 3][..]));
    let shown: &dyn Debug = &(1, 'x');
    println!("{}", describe(shown));
}
$ cargo run -q
5 in 1 bytes
"café" in 5 bytes
[1, 2, 3] in 6 bytes
(1, 'x') in 8 bytes
```

- `sed -n '4,16p'` shows `describe` taking `value: &T` and passing `value` to `size_of_val`, and the new `main`.
- `describe(&5_u8)` makes `T` a `u8`: `5 in 1 bytes`. `describe("café")` makes it `str`: `"café" in 5 bytes`, quoted by `{:?}`.
- `&[1_u16, 2, 3][..]` is a slice of the array, `&[u16]`, so `T` is `[u16]`: `[1, 2, 3] in 6 bytes`.
- `shown` is a `&dyn Debug`, so `T` is `dyn Debug`: `(1, 'x') in 8 bytes`, a tuple of an `i32` and a `char`, 4 bytes each.

### A struct whose last field is unsized

The Reference: "Structs may contain a DST as the last field; this makes the struct itself a DST." A `Labeled<T>` with a `?Sized` parameter, used with a slice and with a trait object:

```console runnable
$ cat src/main.rs
use std::fmt::Display;
use std::mem::{size_of, size_of_val};

struct Labeled<T: ?Sized> {
    label: &'static str,
    value: T,
}

fn main() {
    let primes: &Labeled<[i32]> = &Labeled {
        label: "primes",
        value: [2, 3, 5, 7],
    };
    println!(
        "{}: {:?}, {} values",
        primes.label,
        &primes.value,
        primes.value.len()
    );
    println!("{} {}", size_of::<&Labeled<[i32]>>(), size_of_val(primes));
    let shown: Box<Labeled<dyn Display>> = Box::new(Labeled {
        label: "half",
        value: 0.5,
    });
    println!("{} = {}", shown.label, &shown.value);
}
$ cargo run -q
primes: [2, 3, 5, 7], 4 values
16 32
half = 0.5
```

- `struct Labeled<T: ?Sized>` has `value: T` as its last field, so `Labeled<[i32]>` and `Labeled<dyn Display>` are types, and DSTs.
- No value of type `Labeled<[i32]>` can be made directly. `&Labeled { label: "primes", value: [2, 3, 5, 7] }` is a `&Labeled<[i32; 4]>`, a sized type, and the `let`'s annotation coerces it to `&Labeled<[i32]>`. The Reference lists that among the unsized coercions: `Foo<..., T, ...>` to `Foo<..., U, ...>` when "The last field of Foo has a type involving T", and `[i32; 4]` unsizes to `[i32]`.
- `primes: [2, 3, 5, 7], 4 values`: through the pointer, `value` is a slice, with `len`.
- `16 32`: the pointer is 16 bytes, an address and the slice's length. The Reference: "Pointers to a struct or tuple with an unsized tail store the same metadata as a pointer to that tail." The value is 32: the label's 16, and four `i32`s.
- `Box<Labeled<dyn Display>>` holds a `Labeled<f64>`, coerced the same way: `half = 0.5`.

Moving the unsized field up:

```console runnable
$ sed -n '4,7p' src/main.rs
struct Labeled<T: ?Sized> {
    value: T,
    label: &'static str,
}
$ cargo build -q
error[E0277]: the size for values of type `T` cannot be known at compilation time
 --> src/main.rs:5:12
  |
4 | struct Labeled<T: ?Sized> {
  |                - this type parameter needs to be `Sized`
5 |     value: T,
  |            ^ doesn't have a size known at compile-time
  |
  = note: only the last field of a struct may have a dynamically sized type
  = help: change the field's type to have a statically known size
help: consider removing the `?Sized` bound to make the type parameter `Sized`
  |
4 - struct Labeled<T: ?Sized> {
4 + struct Labeled<T> {
  |
help: borrowed types always have a statically known size
  |
5 |     value: &T,
  |            +
help: the `Box` type always has a statically known size and allocates its contents in the heap
  |
5 |     value: Box<T>,
  |            ++++ +

error[E0308]: mismatched types
  --> src/main.rs:12:16
   |
12 |         value: [2, 3, 5, 7],
   |                ^^^^^^^^^^^^ expected `[i32]`, found `[i32; 4]`

error[E0308]: mismatched types
  --> src/main.rs:23:16
   |
23 |         value: 0.5,
   |                ^^^ expected `dyn Display`, found floating-point number
   |
   = note: expected trait object `dyn std::fmt::Display`
                      found type `{float}`
   = help: `{float}` implements `Display` so you could box the found value and coerce it to the trait object `Box<dyn Display>`, you will have to change the expected type as well

Some errors have detailed explanations: E0277, E0308.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `sizes` (bin "sizes") due to 3 previous errors
```

- `sed -n '4,7p'` shows `value: T` first, and `label` last.
- E0277 at the field, with the rule in its `note:`: `only the last field of a struct may have a dynamically sized type`. The `help:`s give three ways out: remove `?Sized`, or store `&T`, `borrowed types always have a statically known size`, or `Box<T>`, which `always has a statically known size and allocates its contents in the heap`.
- The two E0308s follow from it. With `value` not last, `Labeled<[i32; 4]>` can't be coerced to `Labeled<[i32]>`, so rustc checks each literal against the annotated type as it is: `expected `[i32]`, found `[i32; 4]``, and `expected `dyn Display`, found floating-point number`. The second's `help:` suggests boxing the `0.5`, which here means the third way out above, a `Box<T>` field.

### Traits for unsized types

Type parameters are `Sized` unless relaxed. The Reference: "Traits may be implemented for DSTs. Unlike with generic type parameters, Self: ?Sized is the default in trait definitions." So a trait can be implemented for `str` and slices with no extra syntax:

```console runnable
$ cat src/main.rs
trait Describe {
    fn describe(&self) -> String;
}

impl Describe for str {
    fn describe(&self) -> String {
        format!("{} chars", self.chars().count())
    }
}

impl Describe for [i32] {
    fn describe(&self) -> String {
        format!("{} numbers", self.len())
    }
}

fn main() {
    println!("{}", "café".describe());
    println!("{}", [1, 2, 3][..].describe());
}
$ cargo run -q
4 chars
3 numbers
```

- `impl Describe for str` and `impl Describe for [i32]` implement the trait for two DSTs. Each `describe` takes `&self`, a `&str` or a `&[i32]`.
- `"café".describe()`: `4 chars`. `[1, 2, 3][..].describe()`: `3 numbers`.

A default method that takes `self` by value doesn't fit that default:

```console runnable
$ sed -n '1,7p' src/main.rs
trait Describe {
    fn describe(&self) -> String;

    fn boxed(self) -> Box<Self> {
        Box::new(self)
    }
}
$ cargo build -q
error[E0277]: the size for values of type `Self` cannot be known at compilation time
 --> src/main.rs:4:14
  |
4 |     fn boxed(self) -> Box<Self> {
  |              ^^^^ doesn't have a size known at compile-time
  |
help: consider further restricting `Self`
  |
4 |     fn boxed(self) -> Box<Self> where Self: Sized {
  |                                 +++++++++++++++++
help: function arguments must have a statically known size, borrowed types always have a known size
  |
4 |     fn boxed(&self) -> Box<Self> {
  |              +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `sizes` (bin "sizes") due to 1 previous error
```

- `fn boxed(self) -> Box<Self>` moves `self` into a box. For `Self = str`, the parameter would be a `str`.
- E0277, `the size for values of type `Self` cannot be known at compilation time`.
- The first `help:`, `where Self: Sized`, restricts this one method to sized types, and keeps the trait implementable for `str`. That's the clause the dyn compatibility lesson put on methods to keep a trait usable as `dyn`. The second, `&self`, would change what the method does: a `Box<Self>` can't be made from a borrow.

## Check yourself

```quiz
id: newtype-or-alias
question: "`type Miles = i32;` and `type Kilometers = i32;`. What does `fn double(distance: Kilometers)` do with a `Miles` argument?"
options:
  - text: "Accepts it: both are `i32`"
    correct: true
  - text: "E0308: expected `Kilometers`, found `Miles`"
    why: "That's what newtypes give: `climb(wall, ladder)` was refused with `expected `Meters`, found `Feet``. An alias is a name, and `double(trip)` printed `60`."
  - text: "Converts it, if a `From<Miles>` exists"
    why: "There's no conversion between a type and itself. `Miles` and `Kilometers` are both `i32`, and nothing calls `from`."
explain: "\"Kilometers is not a separate, new type.\" To keep the two apart, wrap each in a struct of its own."
```

```quiz
id: alias-impl
question: "Why is `impl Kilometers { fn to_miles(self) -> f64 { … } }` an error, with `type Kilometers = i32;`?"
options:
  - text: "It's an inherent impl on `i32`, which only the standard library can write: E0390"
    correct: true
  - text: "Type aliases can't be used in `impl` headers"
    why: "They can: `impl SomeTrait for Kilometers` is an impl for `i32`, allowed if the trait is local. The problem is the inherent impl on a primitive type."
  - text: "`to_miles` already exists on `i32`"
    why: "It doesn't: the E0599 that followed said `no method named `to_miles` found for type `i32``."
explain: "E0390, \"A method or constant was implemented on a primitive type.\" The help suggested an extension trait. A newtype could have the method directly."
```

```quiz
id: alias-bounds
question: "`type Pair<T: Display> = (T, T);`. What does `let lists: Pair<Vec<i32>> = (vec![1], vec![2, 3]);` do?"
options:
  - text: "Compiles, with a warning that the bound isn't enforced"
    correct: true
  - text: "E0277: `Vec<i32>` doesn't implement `Display`"
    why: "That's what a bound on a function or struct would give. On an alias, the bound `will not be checked at usage sites of the type alias`."
  - text: "Nothing: the bound is checked when `lists` is printed"
    why: "It's never checked. `{lists:?}` used `Debug`, and printed `([1], [2, 3])`."
explain: "The lint is `type_alias_bounds`, and its help removes the bound."
```

```quiz
id: io-result
question: "What is `std::io::Result<usize>`?"
options:
  - text: "`std::result::Result<usize, std::io::Error>`, under a shorter name"
    correct: true
  - text: "A separate enum, with its own `Ok` and `Err`"
    why: "It's a type alias: `pub type Result<T> = result::Result<T, Error>;`. Every method of `Result` and the `?` operator work on it."
  - text: "A `Result` whose error type is chosen by the caller"
    why: "The alias takes one parameter, `T`, and fills in the error type, `io::Error`."
explain: "\"Because it’s an alias, it’s just another Result<T, E>\". In Rust 1.99 it's defined in `core` and re-exported by `std::io`."
```

```quiz
id: never-arm
question: "`let n: u32 = match s.parse() { Ok(n) => n, Err(_) => continue };`. Why do the arms' types agree?"
options:
  - text: "`continue` has type `!`, which coerces to `u32`"
    correct: true
  - text: "`continue` returns `0`"
    why: "It returns nothing: it jumps to the next iteration. `\"seven\"` was skipped, and printed nothing."
  - text: "The `Err` arm's type is ignored because it's an error"
    why: "Every arm is type-checked. `Err(_) => \"hello\"` was E0308, `match` arms have incompatible types."
explain: "\"Expressions of type ! can be coerced into any other type.\" `panic!`, `return` and calls to diverging functions fit the same way."
```

```quiz
id: diverging-fn
question: "`fn fail(message: &str) -> ! { eprintln!(\"error: {message}\"); }`. What does rustc say?"
options:
  - text: "E0308: expected `!`, found `()`"
    correct: true
  - text: "Nothing: `-> !` only documents that the function shouldn't return"
    why: "It's checked: the body `implicitly returns `()``, and `!` has no values, `()` included."
  - text: "A warning that `fail` never returns"
    why: "It does return, which is the problem. With `std::process::exit(2)` as its last expression, it compiled."
explain: "A diverging function's body must end in something of type `!`: `exit`, `panic!`, or a `loop` with no `break`."
```

```quiz
id: loop-type
question: "Which of these has type `!`?"
options:
  - text: "`loop { do_work(); }`, with no `break`"
    correct: true
  - text: "`loop { if done() { break; } }`"
    why: "A `break` with no value makes the loop's value `()`: `wait_for` failed with `expected `!`, found `()`` at the `break`."
  - text: "`while true { do_work(); }`"
    why: "A `while` loop's type is `()`, whatever its condition: rustc doesn't treat `while true` as a loop that never ends."
explain: "\"the loop never ends, so ! is the value of the expression. However, this wouldn’t be true if we included a break\"."
```

```quiz
id: infallible-let
question: "Why does `let Ok(text) = parsed;` compile for `parsed: Result<String, Infallible>`, but not for a `Result<u32, ParseIntError>`?"
options:
  - text: "`Infallible` has no values, so no `Err` can exist, and `Ok` covers every value"
    correct: true
  - text: "`String`'s `parse` never returns `Err`, and rustc knows it from the function's body"
    why: "rustc doesn't read bodies for this: the type says it. `Err` would need an `Infallible`, and there are none."
  - text: "`let` allows refutable patterns for `String`"
    why: "A `let` without `else` never allows refutable patterns: E0005, `pattern `Err(_)` not covered`, for the `u32`."
explain: "An enum with no variants is uninhabited, like `!`. `size_of::<Result<String, Infallible>>()` was 24, the size of the `String` alone."
```

```quiz
id: dst-pointer
question: "Why is `size_of::<&str>()` 16 on this machine, when `size_of::<&u8>()` is 8?"
options:
  - text: "A pointer to a DST also stores metadata: for `str`, the length"
    correct: true
  - text: "`&str` holds a copy of the text's first 8 bytes"
    why: "It holds no text. `size_of_val(\"café\")` measured the text separately: 5 bytes."
  - text: "`str` is UTF-8, which needs a wider pointer"
    why: "The address is the same size. The extra word is the length in bytes: `&[u16]` and `&dyn Display` are 16 too."
explain: "\"Pointers to slices store the number of elements; pointers to str store the length in bytes.\" A pointer to a trait object stores a pointer to its vtable."
```

```quiz
id: sized-param
question: "Why is `fn describe<T: Debug + ?Sized>(value: T)` an error?"
options:
  - text: "A function parameter must be `Sized`, and `T` might not be"
    correct: true
  - text: "`?Sized` can't be combined with another bound"
    why: "It can: `T: Debug + ?Sized` with `value: &T` compiled and printed four sizes."
  - text: "`Debug` requires `Sized`"
    why: "`str`, `[u16]` and `dyn Debug` all implement `Debug`, and `describe` printed each through `&T`."
explain: "\"Variables, function parameters, const items, and static items must be Sized.\" The help offered `value: &T`, or removing `?Sized`."
```

```quiz
id: unsized-field
question: "`struct Labeled<T: ?Sized> { value: T, label: &'static str }`. What does rustc say?"
options:
  - text: "E0277: only the last field of a struct may have a dynamically sized type"
    correct: true
  - text: "Nothing, as long as `T` is sized at each use"
    why: "The definition is checked once, for every allowed `T`, `?Sized` ones included. `value` would have no fixed offset before `label`."
  - text: "E0308 at the struct"
    why: "The E0308s were at the literals in `main`, which could no longer be coerced. The struct's own error was E0277."
explain: "With `value` last, `&Labeled<[i32; 4]>` coerced to `&Labeled<[i32]>`, and its pointer stored the slice's length."
```

```quiz
id: self-sized
question: "Why can `impl Describe for str` compile, while `impl<T> Describe for T` alone wouldn't cover `str`?"
options:
  - text: "`Self` in a trait is `?Sized` by default, and a type parameter is `Sized` by default"
    correct: true
  - text: "`str` is special-cased by the compiler"
    why: "Any DST works: `impl Describe for [i32]` compiled too. The default for `Self` allows them."
  - text: "`impl Describe for str` is really for `&str`"
    why: "It's for `str`: `describe(&self)` receives a `&str`, a reference to the `str`."
explain: "\"Unlike with generic type parameters, Self: ?Sized is the default in trait definitions.\" A method that takes `self` by value then needs `where Self: Sized`."
```

```command
id: explain-e0390
question: "Print rustc's long explanation of the error for an inherent `impl` block on a primitive type, such as one written through an alias of `i32`."
accept: [rustc --explain E0390]
pattern: '^rustc --explain E0390( \| (head|less).*)?$'
placeholder: rustc …
```

## Practice

```task
id: units-newtype
title: Lengths that can't be mixed up
goal: |
  `~/lab/crates/units` adds up lengths. `Meters` and `Feet` are both aliases of `f64`, so a length in feet can be added to lengths in meters, and nothing says so. Make them newtypes:

  - `Meters` and `Feet`, tuple structs with a public `f64` field, that can be printed with `{:?}`, copied, and compared with `==`
  - `From<Feet>` for `Meters`: a foot is 0.3048 meters
  - `total(lengths)`, which takes a slice of `Meters` and returns their sum, as `Meters`

  `units::total(&[units::Feet(3.0)])` must not compile: a length in feet has to be converted first.
hints:
  - "`#[derive(Debug, Clone, Copy, PartialEq)]` above `pub struct Meters(pub f64);` gives the four abilities. The `pub` inside the parentheses makes the field public, so `Meters(1.5)` can be written outside the crate."
  - "`impl From<Feet> for Meters` has one function, `fn from(feet: Feet) -> Meters`, and `feet.0` is the number inside. `Feet(1.0).into()` then works too."
  - "`lengths.iter().map(|length| length.0).sum()` adds the numbers inside, and `Meters(…)` wraps the result."
  - "Keep `total`'s parameter `&[Meters]`. A generic `total` that takes anything `Into<Meters>` would accept feet and convert them silently, which is the mix-up a newtype is there to stop."
folder: /home/learner/lab/crates/units
setup: |
  @include shared/advanced-types.sh
checks:
  - name: units passes the tests
    run: |
      sy-test /home/learner/lab/crates/units <<'RS'
      use units::{Feet, Meters, total};

      #[test]
      fn feet_convert_to_meters() {
          let ladder = Meters::from(Feet(10.0));
          assert!((ladder.0 - 3.048).abs() < 1e-9);
          let step: Meters = Feet(1.0).into();
          assert_eq!(step, Meters(0.3048));
      }

      #[test]
      fn total_of_meters() {
          let sum = total(&[Meters(1.5), Meters::from(Feet(10.0))]);
          assert!((sum.0 - 4.548).abs() < 1e-9);
          let none: [Meters; 0] = [];
          assert_eq!(total(&none), Meters(0.0));
      }

      #[test]
      fn copies_like_a_number() {
          let wall = Meters(3.0);
          let again = wall;
          assert_eq!(format!("{wall:?} {again:?}"), "Meters(3.0) Meters(3.0)");
          assert_eq!(format!("{:?}", Feet(2.5)), "Feet(2.5)");
      }
      RS
    expect: ok
  - name: a length in feet can't be totaled as meters
    run: |
      sy-test /home/learner/lab/crates/units <<'RS' | grep -q 'error\[E0308\]' && echo refused || echo "a length in feet still adds to lengths in meters"
      #[test]
      fn feet_into_total() {
          units::total(&[units::Feet(3.0)]);
      }
      RS
    expect: refused
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/units
    expect: ok
solution: |
  cd /home/learner/lab/crates/units
  cat > src/lib.rs <<'RS'
  //! Lengths in meters and in feet.

  /// A length in meters.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Meters(pub f64);

  /// A length in feet.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Feet(pub f64);

  impl From<Feet> for Meters {
      fn from(feet: Feet) -> Meters {
          Meters(feet.0 * 0.3048)
      }
  }

  /// The total of the lengths.
  pub fn total(lengths: &[Meters]) -> Meters {
      Meters(lengths.iter().map(|length| length.0).sum())
  }
  RS
  cargo build
```

```task
id: settings-never
title: A setting that must be there
goal: |
  `~/lab/crates/settings` reads settings written one per line as `key = value`, where the value is a whole number. Write its three functions, which are `todo!()`:

  - `parse(text)`, the settings as `(key, value)` pairs, in order, with spaces trimmed from keys and values. It skips blank lines, lines that start with `#` after any spaces, lines with no `=`, and lines whose value isn't a `u32`, and goes on to the next line after each
  - `missing(key)`, which never returns: it panics with `missing setting: ` and the key
  - `require(settings, key)`, the value of the first setting named `key`, calling `missing` if there's none

  `missing` keeps its return type, `!`.
hints:
  - "Trim each line first, then `continue` past the ones to skip. `line.split_once('=')` is `Some((key, value))` for a line with an `=`: `let Some((key, value)) = line.split_once('=') else { continue; };`."
  - "`let value: u32 = match value.trim().parse() { Ok(value) => value, Err(_) => continue };` gives the arms one type, since `continue` has the type `!`. A `break` there would stop at the first bad line, and lose the lines after it."
  - "`missing`'s body can be the `panic!`, with `{key}` in its message: `panic!` has the type `!`, so the function never returns."
  - "In `require`, `settings.iter().find(|(name, _)| name == key)` finds the first. Its `None` arm can be `missing(key)`, whose `!` fits a `match` that gives a `u32`."
folder: /home/learner/lab/crates/settings
setup: |
  @include shared/advanced-types.sh
checks:
  - name: settings passes the tests
    run: |
      sy-test /home/learner/lab/crates/settings <<'RS'
      use settings::{missing, parse, require};

      const SAMPLE: &str = "# port = 80\nport = 8080\n\n  # workers = 2\nworkers=4\nname = web\nretries = -1\nport = 9090\nno equals sign\ntimeout = 30 \n";

      fn pair(key: &str, value: u32) -> (String, u32) {
          (key.to_string(), value)
      }

      #[test]
      fn parse_keeps_the_good_lines_in_order() {
          let expected = [pair("port", 8080), pair("workers", 4), pair("port", 9090), pair("timeout", 30)];
          assert_eq!(parse(SAMPLE), expected);
      }

      #[test]
      fn nothing_to_parse() {
          assert!(parse("").is_empty());
          assert!(parse("# a comment\n\n   \n").is_empty());
      }

      #[test]
      fn require_finds_the_first() {
          let settings = parse(SAMPLE);
          assert_eq!(require(&settings, "port"), 8080);
          assert_eq!(require(&settings, "timeout"), 30);
      }

      #[test]
      #[should_panic(expected = "missing setting: retries")]
      fn require_stops_for_a_missing_key() {
          require(&parse(SAMPLE), "retries");
      }

      #[test]
      #[should_panic(expected = "missing setting: host")]
      fn missing_never_returns() {
          let stop: fn(&str) -> ! = missing;
          stop("host");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/settings
    expect: ok
solution: |
  cd /home/learner/lab/crates/settings
  cat > src/lib.rs <<'RS'
  //! Settings read from `key = value` lines.

  /// The settings in `text`, in order: one per line, written `key = value`, with a whole number
  /// for the value. Blank lines, lines that start with `#`, and lines that aren't a key, `=` and
  /// a number are skipped.
  pub fn parse(text: &str) -> Vec<(String, u32)> {
      let mut settings = Vec::new();
      for line in text.lines() {
          let line = line.trim();
          if line.is_empty() || line.starts_with('#') {
              continue;
          }
          let Some((key, value)) = line.split_once('=') else {
              continue;
          };
          let value: u32 = match value.trim().parse() {
              Ok(value) => value,
              Err(_) => continue,
          };
          settings.push((key.trim().to_string(), value));
      }
      settings
  }

  /// Stops the program with a panic whose message is `missing setting: ` and the key.
  pub fn missing(key: &str) -> ! {
      panic!("missing setting: {key}")
  }

  /// The value of the first setting named `key`. If there's none, calls `missing`.
  pub fn require(settings: &[(String, u32)], key: &str) -> u32 {
      match settings.iter().find(|(name, _)| name == key) {
          Some((_, value)) => *value,
          None => missing(key),
      }
  }
  RS
  cargo build
```

```task
id: labeled-dst
title: Labels on values of any size
goal: |
  `~/lab/crates/labeled` has `Labeled<T>`, a value with a label, which is `Display` as `label: value`, and `describe`, a value's text with its size in bytes. Both work only for sized types. Make them work for unsized ones too:

  - `Labeled<dyn Display>` and `Labeled<[u32]>` must be types, used behind a reference or a `Box`
  - a `Labeled` is `Display` whenever its value is, unsized or not
  - `describe("café")` is `café (5 bytes)`, and `describe` takes a `&dyn Display` too
  - add `show_all(items)`, which takes a slice of `&Labeled<dyn Display>` and returns each item's `label: value` on a line of its own, each line ending in a newline
hints:
  - "`pub struct Labeled<T: ?Sized>` lets `T` be unsized. The unsized field has to be the last one, and `value` already is."
  - "The `Display` impl and `describe` each have a `T` of their own, and each needs `?Sized` too: `impl<T: fmt::Display + ?Sized>`, and `describe<T: fmt::Display + ?Sized>(value: &T)`. `describe` already takes a reference, and `size_of_val` takes one."
  - "In `show_all`, `item.to_string()` works on a `&Labeled<dyn Display>` once the impl allows unsized values. Push each one, then `'\\n'`, onto a `String`."
folder: /home/learner/lab/crates/labeled
setup: |
  @include shared/advanced-types.sh
checks:
  - name: labeled passes the tests
    run: |
      sy-test /home/learner/lab/crates/labeled <<'RS'
      use labeled::{Labeled, describe, show_all};
      use std::fmt::Display;

      fn label(text: &str) -> String {
          text.to_string()
      }

      #[test]
      fn show_values_of_different_types() {
          let port = Labeled { label: label("port"), value: 8080 };
          let host = Labeled { label: label("host"), value: "localhost" };
          let ratio = Labeled { label: label("ratio"), value: 0.5 };
          assert_eq!(show_all(&[&port, &host, &ratio]), "port: 8080\nhost: localhost\nratio: 0.5\n");
          assert_eq!(show_all(&[]), "");
      }

      #[test]
      fn boxed_values() {
          let items: Vec<Box<Labeled<dyn Display>>> = vec![
              Box::new(Labeled { label: label("count"), value: 3 }),
              Box::new(Labeled { label: label("name"), value: String::from("café") }),
          ];
          let lines: Vec<String> = items.iter().map(|item| item.to_string()).collect();
          assert_eq!(lines, ["count: 3", "name: café"]);
      }

      #[test]
      fn a_labeled_slice() {
          let primes: &Labeled<[u32]> = &Labeled { label: label("primes"), value: [2, 3, 5, 7] };
          assert_eq!(primes.value.len(), 4);
          assert_eq!(primes.value.iter().sum::<u32>(), 17);
      }

      #[test]
      fn describe_values_of_any_size() {
          assert_eq!(describe("café"), "café (5 bytes)");
          assert_eq!(describe(&42_u16), "42 (2 bytes)");
          let shown: &dyn Display = &1.5_f32;
          assert_eq!(describe(shown), "1.5 (4 bytes)");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/labeled
    expect: ok
solution: |
  cd /home/learner/lab/crates/labeled
  cat > src/lib.rs <<'RS'
  //! Values with labels, for values of any size.

  use std::fmt;
  use std::mem::size_of_val;

  /// A value with a label. `T` may be unsized, as `dyn Display` is, so the value is the last
  /// field: only the last field of a struct may have a dynamically sized type.
  pub struct Labeled<T: ?Sized> {
      pub label: String,
      pub value: T,
  }

  impl<T: fmt::Display + ?Sized> fmt::Display for Labeled<T> {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{}: {}", self.label, &self.value)
      }
  }

  /// The value's text, then its size in bytes, as `café (5 bytes)`.
  pub fn describe<T: fmt::Display + ?Sized>(value: &T) -> String {
      format!("{value} ({} bytes)", size_of_val(value))
  }

  /// Each item's text, `label: value`, on a line of its own.
  pub fn show_all(items: &[&Labeled<dyn fmt::Display>]) -> String {
      let mut all = String::new();
      for item in items {
          all.push_str(&item.to_string());
          all.push('\n');
      }
      all
  }
  RS
  cargo build
```
