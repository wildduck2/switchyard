---
id: editions-2015-to-2021
title: "Editions 2015 to 2021"
summary: "Rust 2018 and Rust 2021 each changed a handful of rules, and kept the old ones for crates that didn't move. This lesson compiles small programs with rustc in two editions each, and watches what changes: `use` paths and `extern crate`, anonymous parameters and bare trait objects in 2018; then 2021's prelude, arrays by value, closures that capture fields, a stricter `panic!`, reserved prefixes and `:pat` in macros, C-string literals, and the feature resolver Cargo uses."
minutes: 60
objectives:
  - "Write `use` paths and external crates the 2018 way, and say what 2015 needed instead"
  - "Fix the 2015 code that 2018 rejects, and the 2018 warnings that 2021 makes errors"
  - "Say what `TryFrom`, `TryInto` and `FromIterator` in the prelude change, and fix a call they make ambiguous"
  - "Predict what `array.into_iter()` yields, and what a closure captures, in each edition"
  - "Fix `panic!` calls, macro input and `:pat` fragments that 2021 reads differently"
  - "Explain the resolver 2021 brings, and set it in a virtual workspace"
sources:
  - title: "The Rust Edition Guide: Rust 2018"
    url: https://doc.rust-lang.org/edition-guide/rust-2018/index.html
  - title: "The Rust Edition Guide: Path and module system changes"
    url: https://doc.rust-lang.org/edition-guide/rust-2018/path-changes.html
  - title: "The Rust Edition Guide: Anonymous trait function parameters deprecated"
    url: https://doc.rust-lang.org/edition-guide/rust-2018/trait-fn-parameters.html
  - title: "The Rust Edition Guide: Rust 2021"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/index.html
  - title: "The Rust Edition Guide: Additions to the prelude"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/prelude.html
  - title: "The Rust Edition Guide: IntoIterator for arrays"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/IntoIterator-for-arrays.html
  - title: "The Rust Edition Guide: Disjoint capture in closures"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/disjoint-capture-in-closures.html
  - title: "The Rust Edition Guide: Panic macro consistency"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/panic-macro-consistency.html
  - title: "The Rust Edition Guide: Reserved syntax"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/reserved-syntax.html
  - title: "The Rust Edition Guide: Or patterns in macro-rules"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/or-patterns-macro-rules.html
  - title: "The Rust Edition Guide: Default Cargo feature resolver"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/default-cargo-resolver.html
resources:
  - title: "The Rust Edition Guide: Warnings promoted to errors"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html
    kind: guide
    note: "`bare_trait_objects` and `ellipsis_inclusive_range_patterns`, the two lints 2021 made errors."
  - title: "The Rust Edition Guide: C-string literals"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/c-string-literals.html
    kind: guide
    note: "`c\"…\"` and `cr\"…\"`, with every escape they take."
  - title: "The Rust Edition Guide: Raw lifetimes"
    url: https://doc.rust-lang.org/edition-guide/rust-2021/raw-lifetimes.html
    kind: guide
    note: "`'r#gen` and the like: raw identifiers, for lifetimes."
---
## Two editions of changes

Rust 2018 came with Rust 1.31.0, and Rust 2021 with 1.56.0. Most of what came out with them didn't need an edition at all. The guide, on 2018: "The majority of those features were backwards compatible and are now available on all editions; however, some of those changes required the edition mechanism (most notably the module system changes)."

This lesson is about the ones that did. `~/lab/tour` holds small programs, and each one is compiled with rustc twice, once in the edition before a change and once in the edition that made it, with `--edition` on each command. In a Cargo package it would be the `edition` key, and the same rules.

## Rust 2018: `use` paths

A program with two modules, where `report` uses a function from `units`:

```console runnable
$ cat paths.rs
mod units {
    pub fn km(m: f64) -> f64 {
        m / 1000.0
    }
}

mod report {
    use units::km;

    pub fn line(m: f64) -> String {
        format!("{} km", km(m))
    }
}

fn main() {
    println!("{}", report::line(4200.0));
}
$ rustc --edition 2015 paths.rs && ./paths
4.2 km
$ rustc --edition 2018 paths.rs
error[E0432]: unresolved import `units`
 --> paths.rs:8:9
  |
8 |     use units::km;
  |         ^^^^^
  |
  = note: `use` statements changed in Rust 2018; read more at <https://doc.rust-lang.org/edition-guide/rust-2018/module-system/path-clarity.html>
help: a similar path exists
  |
8 |     use crate::units::km;
  |         +++++++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0432`.
$ grep -n 'use crate' paths.rs && rustc --edition 2018 paths.rs && ./paths
8:    use crate::units::km;
4.2 km
$ rustc --edition 2015 paths.rs && ./paths
4.2 km
```

- In 2015 it works: `4.2 km`. The guide on 2015: "paths in use declarations would always start from the crate root, while paths in other code implicitly started from the current scope." So `use units::km;` inside `report` meant the `units` at the crate root.
- In 2018, `E0432`, `unresolved import units`. 2018 made the two kinds of path the same: "In Rust 2018, paths in use declarations and in other code work the same way, both in the top-level module and in any submodule. You can use a relative path from the current scope, a path starting from an external crate name, or a path starting with ::, crate, super, or self." Inside `report` there's nothing named `units`, so the import fails. The `note` links the guide, and the `help` has the fix.
- `crate::units::km` starts from the crate root, by name: "crate::foo::bar will always refer to the name bar inside the module foo, from anywhere else in the same crate." It builds in 2018, and in 2015 too, which got the `crate::` prefix as well. Written that way, a path means the same in every edition.

## Rust 2018: `extern crate`

The same program, with `units` as a crate of its own:

```console runnable
$ cat units.rs
pub fn km(m: f64) -> f64 {
    m / 1000.0
}
$ rustc --crate-type lib units.rs && ls libunits.rlib
libunits.rlib
$ cat trip.rs
mod report {
    use units::km;

    pub fn line(m: f64) -> String {
        format!("{} km", km(m))
    }
}

fn main() {
    println!("{}", report::line(4200.0));
}
$ rustc --edition 2015 --extern units=libunits.rlib trip.rs
error[E0432]: unresolved import `units`
 --> trip.rs:2:9
  |
2 |     use units::km;
  |         ^^^^^ use of unresolved module or unlinked crate `units`
  |
help: you might be missing a crate named `units`, add it to your project and import it in your code
  |
1 + extern crate units;
  |

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0432`.
$ rustc --edition 2018 --extern units=libunits.rlib trip.rs && ./trip
4.2 km
$ head -n 3 trip.rs && rustc --edition 2015 --extern units=libunits.rlib trip.rs && ./trip
extern crate units;

mod report {
4.2 km
```

- `rustc --crate-type lib units.rs` compiles `units.rs` as a library, `libunits.rlib`, the file Cargo makes for a library dependency.
- `--extern units=libunits.rlib` tells rustc that a crate named `units` is in that file. Cargo passes one `--extern` for each dependency.
- In 2015 that's not enough: `use of unresolved module or unlinked crate units`, and the `help` adds `extern crate units;` at line 1. A 2015 crate declared each crate it used with `extern crate`, at the root, which put the crate's name in the root module, where `use` paths started.
- In 2018 the same file builds with no `extern crate`: "you no longer need to write extern crate to import a crate into your project." And: "Now, extern crate names are in scope in the entire crate, including submodules." So `units` is a crate name in `report`, and `use units::km;` finds it.
- `sed` adds the `extern crate units;` line, and the 2015 build works: `4.2 km`.
- The guide's summary says `extern crate` "is no longer needed in 99% of circumstances". The other 1%: "There's one exception to this rule, and that's the “sysroot” crates. These are the crates distributed with Rust itself." `alloc`, in a `#![no_std]` crate, is one: Cargo doesn't pass `--extern` for it.

## Rust 2018: no `mod.rs`

2018's list has one more module change: "A foo.rs and foo/ subdirectory may coexist; mod.rs is no longer needed when placing submodules in a subdirectory." A module `geometry` with a submodule `circle`, in files, built as 2015:

```console runnable
$ cat shapes/main.rs
mod geometry;

fn main() {
    println!("{}", geometry::circle::area(1.0));
}
$ cat shapes/geometry.rs
pub mod circle;
$ cat shapes/geometry/circle.rs
pub fn area(r: f64) -> f64 {
    std::f64::consts::PI * r * r
}
$ rustc --edition 2015 shapes/main.rs -o shapes/shapes && shapes/shapes
3.141592653589793
```

- `mod geometry;` in `main.rs` loads `geometry.rs`, and `pub mod circle;` there loads `geometry/circle.rs`. rustc finds the files from the `mod` lines, so the command names only `main.rs`, and `-o` names the program.
- It builds in 2015, and prints π, the area of a circle of radius 1. Before this change, `geometry` would have had to be `geometry/mod.rs`, to have a submodule.
- So it's in the 2018 chapter, but it isn't an edition change. It broke no code, since nothing used `geometry.rs` and `geometry/` together before, so every edition got it, like most of 2018.

## Rust 2018: anonymous parameters

A trait whose method gives a parameter's type, but no name:

```console runnable
$ cat anon.rs
trait Scale {
    fn scale(&self, f64) -> f64;
}

impl Scale for f64 {
    fn scale(&self, by: f64) -> f64 {
        self * by
    }
}

fn main() {
    println!("{}", 2.5.scale(4.0));
}
$ rustc --edition 2015 anon.rs && ./anon
warning: anonymous parameters are deprecated and will be removed in the next edition
 --> anon.rs:2:21
  |
2 |     fn scale(&self, f64) -> f64;
  |                     ^^^ help: try naming the parameter or explicitly ignoring it: `_: f64`
  |
  = warning: this is accepted in the current edition (Rust 2015) but is a hard error in Rust 2018!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2018/trait-fn-parameters.html>
  = note: `#[warn(anonymous_parameters)]` (part of `#[warn(rust_2018_compatibility)]`) on by default

warning: 1 warning emitted

10
$ rustc --edition 2018 anon.rs
error: expected one of `:`, `@`, or `|`, found `)`
 --> anon.rs:2:24
  |
2 |     fn scale(&self, f64) -> f64;
  |                        ^ expected one of `:`, `@`, or `|`
  |
  = note: anonymous parameters are removed in the 2018 edition (see RFC 1685)
help: if this is a parameter name, give it a type
  |
2 |     fn scale(&self, f64: TypeName) -> f64;
  |                        ++++++++++
help: if this is a type, explicitly ignore the parameter name
  |
2 |     fn scale(&self, _: f64) -> f64;
  |                     ++

error: aborting due to 1 previous error
```

- `fn scale(&self, f64) -> f64;` declares a parameter of type `f64` with no name, which 2015 allowed in a trait method without a body.
- In 2015 it builds, with a warning: `anonymous parameters are deprecated and will be removed in the next edition`, `accepted in the current edition (Rust 2015) but is a hard error in Rust 2018!` The lint is `anonymous_parameters`, in the group `rust_2018_compatibility`, and the help offers `_: f64`. `10` is 2.5 scaled by 4.
- In 2018 it doesn't parse: `expected one of :, @, or |, found )`. 2018 reads `f64` as a parameter's name, and wants a `:` and a type after it. The note gives the reason, and there are two helps: if `f64` is a name, give it a type; if it's a type, name the parameter `_`. The guide: "In the 2018 edition, all parameters must be given an argument name (even if it's just _)".

## Rust 2018: `dyn`, and new keywords

A trait object written as the trait's name alone, in 2018 and 2021:

```console runnable
$ cat bare.rs
use std::fmt::Display;

fn show(items: &[Box<Display>]) {
    for item in items {
        println!("{}", item);
    }
}

fn main() {
    show(&[Box::new(1), Box::new("two")]);
}
$ rustc --edition 2018 bare.rs && ./bare
warning: trait objects without an explicit `dyn` are deprecated
 --> bare.rs:3:22
  |
3 | fn show(items: &[Box<Display>]) {
  |                      ^^^^^^^
  |
  = warning: this is accepted in the current edition (Rust 2018) but is a hard error in Rust 2021!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html>
  = note: `#[warn(bare_trait_objects)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: if this is a dyn-compatible trait, use `dyn`
  |
3 | fn show(items: &[Box<dyn Display>]) {
  |                      +++

warning: 1 warning emitted

1
two
$ rustc --edition 2021 bare.rs
error[E0782]: expected a type, found a trait
 --> bare.rs:3:22
  |
3 | fn show(items: &[Box<Display>]) {
  |                      ^^^^^^^
  |
help: you can add the `dyn` keyword if you want a trait object
  |
3 | fn show(items: &[Box<dyn Display>]) {
  |                      +++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0782`.
```

- In 2018, `Box<Display>` is a trait object, with the warning from the last lesson, and `1` and `two`: two boxes of different types, both shown with `Display`.
- In 2021 it's an error, `E0782`, `expected a type, found a trait`. Without `dyn`, a trait's name is no type at all.
- 2018 brought `dyn Trait` as the way to write a trait object, and made the plain name a warning. The guide: "Using just the trait name for trait objects turned out to be a bad decision. The current syntax is often ambiguous and confusing, even to veterans". The warning became an error in 2021, one of two that did: "Code that triggered the bare_trait_objects and ellipsis_inclusive_range_patterns lints will error in Rust 2021." The second comes up with the macros below.
- 2018's keywords, from the guide: "dyn is a strict keyword, in 2015 it is a weak keyword.", "async and await are strict keywords." and "try is a reserved keyword." A reserved keyword means nothing yet, but can't be a name, so a later release can use it with no edition: `try` is kept for `try` blocks.

## Rust 2021: the prelude

The prelude is "the module containing everything that is automatically imported in every module". 2021 added three traits to it:

```console runnable
$ cat prelude.rs
fn main() {
    let small = u8::try_from(300_i32);
    let fits: Result<u8, _> = 200_i32.try_into();
    println!("{:?} {:?}", small, fits);
}
$ rustc --edition 2018 prelude.rs
error[E0599]: no associated function or constant named `try_from` found for type `u8` in the current scope
 --> prelude.rs:2:21
  |
2 |     let small = u8::try_from(300_i32);
  |                     ^^^^^^^^ associated function or constant not found in `u8`
  |
  = help: items from traits can only be used if the trait is in scope
help: trait `TryFrom` which provides `try_from` is implemented but not in scope; perhaps you want to import it
  |
1 + use std::convert::TryFrom;
  |
help: there is an associated function `from` with a similar name
  |
2 -     let small = u8::try_from(300_i32);
2 +     let small = u8::from(300_i32);
  |

error[E0599]: no method named `try_into` found for type `i32` in the current scope
   --> prelude.rs:3:39
    |
  3 |     let fits: Result<u8, _> = 200_i32.try_into();
    |                                       ^^^^^^^^
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/convert/mod.rs:625:8
    |
625 |     fn try_into(self) -> Result<T, Self::Error>;
    |        -------- the method is available for `i32` here
    |
    = help: items from traits can only be used if the trait is in scope
    = note: 'std::convert::TryInto' is included in the prelude starting in Edition 2021
help: trait `TryInto` which provides `try_into` is implemented but not in scope; perhaps you want to import it
    |
  1 + use std::convert::TryInto;
    |
help: there is a method `into` with a similar name
    |
  3 -     let fits: Result<u8, _> = 200_i32.try_into();
  3 +     let fits: Result<u8, _> = 200_i32.into();
    |

error: aborting due to 2 previous errors

For more information about this error, try `rustc --explain E0599`.
$ rustc --edition 2021 prelude.rs && ./prelude
Err(TryFromIntError(PosOverflow)) Ok(200)
```

- `u8::try_from(300_i32)` and `200_i32.try_into()` convert between integer types, and fail when the number doesn't fit. Neither file has a `use`.
- In 2018, two `E0599` errors: `no associated function or constant named try_from found for type u8`, and `no method named try_into found for type i32`. Both say `items from traits can only be used if the trait is in scope`, and the `help` offers a `use` for each trait. The second has the reason in a note: `'std::convert::TryInto' is included in the prelude starting in Edition 2021`. The `:::` part shows where `try_into` is declared, in `core`'s source, inside the toolchain.
- In 2021 it runs: `Err(TryFromIntError(PosOverflow))`, since 300 is more than a `u8` holds, and `Ok(200)`. The guide lists the new names: `std::convert::TryInto`, `std::convert::TryFrom` and `std::iter::FromIterator`.

A name in the prelude can make a call that used to work ambiguous. `collide.rs` has a trait of its own with a `from_iter`, the name of `FromIterator`'s method, the guide's example:

```console runnable
$ cat collide.rs
trait Assemble<A> {
    fn from_iter(x: Option<A>) -> Self;
}

impl<T> Assemble<()> for Vec<T> {
    fn from_iter(_: Option<()>) -> Self {
        Vec::new()
    }
}

fn main() {
    let v = <Vec<i32>>::from_iter(None);
    println!("{}", v.len());
}
$ rustc --edition 2018 collide.rs && ./collide
0
$ rustc --edition 2021 collide.rs
error[E0034]: multiple applicable items in scope
  --> collide.rs:12:25
   |
12 |     let v = <Vec<i32>>::from_iter(None);
   |                         ^^^^^^^^^ multiple `from_iter` found
   |
note: candidate #1 is defined in an impl of the trait `Assemble` for the type `Vec<T>`
  --> collide.rs:6:5
   |
 6 |     fn from_iter(_: Option<()>) -> Self {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = note: candidate #2 is defined in an impl of the trait `FromIterator` for the type `Vec<T>`
help: use fully-qualified syntax to disambiguate
   |
12 |     let v = <Vec<i32> as Assemble>::from_iter(None);
   |                       +++++++++++
12 |     let v = <Vec<i32> as FromIterator>::from_iter(None);
   |                       +++++++++++++++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0034`.
```

- In 2018, `<Vec<i32>>::from_iter(None)` can only be `Assemble`'s, the one trait in scope with that method, and it prints `0`.
- In 2021, `FromIterator` is in scope too, from the prelude, and `Vec` implements both: `E0034`, `multiple applicable items in scope`, with both candidates. The `help` gives the fix, fully qualified syntax: `<Vec<i32> as Assemble>::from_iter(None)` names the trait.
- That's why this needed an edition. The guide: "adding a trait to the prelude can break existing code in a subtle way." `cargo fix --edition` has a lint for it, `rust_2021_prelude_collisions`, which rewrites such calls in the qualified form.

## Rust 2021: arrays by value

`into_iter()` on an array, and a `for` loop over one:

```console runnable
$ cat arrays.rs
fn type_of<T>(_: &T) -> &'static str {
    std::any::type_name::<T>()
}

fn main() {
    let array = [1, 2, 3];
    for x in array.into_iter() {
        println!("{} is {}", x, type_of(&x));
    }
    for x in [4, 5] {
        println!("{} is {}", x, type_of(&x));
    }
}
$ rustc --edition 2018 arrays.rs && ./arrays
warning: this method call resolves to `<&[T; N] as IntoIterator>::into_iter` (due to backwards compatibility), but will resolve to `<[T; N] as IntoIterator>::into_iter` in Rust 2021
 --> arrays.rs:7:20
  |
7 |     for x in array.into_iter() {
  |                    ^^^^^^^^^
  |
  = warning: this changes meaning in Rust 2021
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/IntoIterator-for-arrays.html>
  = note: `#[warn(array_into_iter)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: use `.iter()` instead of `.into_iter()` to avoid ambiguity
  |
7 -     for x in array.into_iter() {
7 +     for x in array.iter() {
  |
help: or remove `.into_iter()` to iterate by value
  |
7 -     for x in array.into_iter() {
7 +     for x in array {
  |

warning: 1 warning emitted

1 is &i32
2 is &i32
3 is &i32
4 is i32
5 is i32
$ rustc --edition 2021 arrays.rs && ./arrays
1 is i32
2 is i32
3 is i32
4 is i32
5 is i32
```

- `type_of` gives the name of a value's type, with `std::any::type_name`, so the program says what each `x` is.
- In 2018, `array.into_iter()` gives `&i32`s, references into the array, with a warning: `this method call resolves to <&[T; N] as IntoIterator>::into_iter (due to backwards compatibility), but will resolve to <[T; N] as IntoIterator>::into_iter in Rust 2021`. The lint is `array_into_iter`. The `help` has two fixes: `.iter()`, to keep the references, or no method at all, to go by value.
- `for x in [4, 5]` gives `i32`s, by value, in 2018 too. Arrays have implemented `IntoIterator` since Rust 1.53, in every edition: "You can't have a trait implementation exist in one edition and not in another, since editions can be mixed." What 2015 and 2018 keep is one old meaning: "the compiler will still resolve array.into_iter() to (&array).into_iter() like before, as if the trait implementation does not exist. This only applies to the .into_iter() method call syntax."
- In 2021, `array.into_iter()` means the array's own `into_iter`, and all five are `i32`.

## Rust 2021: closures capture fields

A closure that uses one field of a struct whose other field was moved out:

```console runnable
$ cat captures.rs
struct Point {
    x: String,
    y: String,
}

fn main() {
    let p = Point {
        x: String::from("x"),
        y: String::from("y"),
    };
    let x = p.x;
    let show_y = || println!("y is {}", p.y);
    show_y();
    println!("x was {}", x);
}
$ rustc --edition 2018 captures.rs
error[E0382]: borrow of partially moved value: `p`
  --> captures.rs:12:18
   |
11 |     let x = p.x;
   |             --- value partially moved here
12 |     let show_y = || println!("y is {}", p.y);
   |                  ^^                     --- borrow occurs due to use in closure
   |                  |
   |                  value borrowed here after partial move
   |
   = note: partial move occurs because `p.x` has type `String`, which does not implement the `Copy` trait

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0382`.
$ rustc --edition 2021 captures.rs && ./captures
y is y
x was x
```

- `let x = p.x;` moves the `x` field out of `p`, and the closure only prints `p.y`.
- In 2018, `E0382`, `borrow of partially moved value: p`. A 2018 closure captures whole variables, here all of `p`, and part of it is gone.
- In 2021 it builds: `y is y`, then `x was x`. The guide: "|| a.x + 1 now captures only a.x instead of a."

What a closure captures also decides when values are dropped. `drops.rs` has a type that prints when it's dropped, a pair of them, and a `move` closure that uses `pair.0.0`, the `&'static str` inside the first one:

```console runnable
$ cat drops.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let pair = (Noisy("first"), Noisy("second"));
    {
        let c = move || println!("closure has {}", pair.0.0);
        c();
        println!("closure done");
    }
    println!("end of main");
}
$ rustc --edition 2018 drops.rs && ./drops
closure has first
closure done
drop first
drop second
end of main
$ rustc --edition 2021 drops.rs && ./drops
closure has first
closure done
end of main
drop first
drop second
```

- In 2018, the `move` closure captures all of `pair`, and owns it. The closure is dropped at the end of its block, and `pair` with it: `drop first` and `drop second` come before `end of main`.
- In 2021, it captures only `pair.0.0`. That's a `&str`, which is `Copy`, so the move copies it, and `pair` is left alone in `main`, to be dropped at its end, after `end of main`.
- The output changed with no error and no warning in either edition. The guide: "This can cause things to be dropped at different times or affect whether closures implement traits like Send or Clone." `cargo fix --edition`'s lint, `rust_2021_incompatible_closure_captures`, finds such closures, and keeps the old behavior by adding `let _ = &pair;` to the closure, which captures the whole variable.

## Rust 2021: `panic!` formats

Two `panic!` calls, with a single argument each:

```console runnable
$ cat panics.rs
fn main() {
    let a = "{";
    if std::env::args().count() > 5 {
        panic!(a);
    }
    panic!("missing {}");
}
$ rustc --edition 2018 panics.rs && ./panics
warning: panic message is not a string literal
 --> panics.rs:4:16
  |
4 |         panic!(a);
  |                ^
  |
  = note: this usage of `panic!()` is deprecated; it will be a hard error in Rust 2021
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/panic-macro-consistency.html>
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/panic-macro-consistency.html>
  = note: `#[warn(non_fmt_panics)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: add a "{}" format string to `Display` the message
  |
4 |         panic!("{}", a);
  |                +++++

warning: panic message contains an unused formatting placeholder
 --> panics.rs:6:21
  |
6 |     panic!("missing {}");
  |                     ^^
  |
  = note: this message is not used as a format string when given without arguments, but will be in Rust 2021
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/panic-macro-consistency.html>
help: add the missing argument
  |
6 |     panic!("missing {}", ...);
  |                        +++++
help: or add a "{}" format string to use the message literally
  |
6 |     panic!("{}", "missing {}");
  |            +++++

warning: 2 warnings emitted


thread 'main' (14493) panicked at panics.rs:6:5:
missing {}
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ rustc --edition 2021 panics.rs
error: format argument must be a string literal
 --> panics.rs:4:16
  |
4 |         panic!(a);
  |                ^
  |
help: you might be missing a string literal to format with
  |
4 |         panic!("{}", a);
  |                +++++

error: 1 positional argument in format string, but no arguments were given
 --> panics.rs:6:21
  |
6 |     panic!("missing {}");
  |                     ^^

error: aborting due to 2 previous errors
```

- `panic!(a)` panics with a variable as its message, and `panic!("missing {}")` with a string that has a `{}` in it. The first only runs with more than five arguments, so the second is the one that happens.
- In 2018, two warnings from `non_fmt_panics`: `panic message is not a string literal`, and `panic message contains an unused formatting placeholder`, with `this message is not used as a format string when given without arguments, but will be in Rust 2021`.
- The program panics with `missing {}`, braces and all. The guide: "The panic!() macro only uses string formatting when it's invoked with more than one argument. When invoked with a single argument, it doesn't even look at that argument." `(12688)` is a number for the thread, which changes from run to run.
- In 2021, both are errors, the ones `println!` would give: `format argument must be a string literal`, and `1 positional argument in format string, but no arguments were given`. "Rust 2021 features a more consistent panic!() macro." `panic!("{}", a)` shows a value, and `std::panic::panic_any` is for panicking with something other than a message.

## Rust 2021: tokens and patterns in macros

Two macros and a match:

```console runnable
$ cat macros.rs
macro_rules! pair {
    ($a:tt $b:tt) => {
        println!("{} then {}", stringify!($a), stringify!($b))
    };
}

macro_rules! either {
    ($x:pat | $y:pat) => {
        println!("{} or {}", stringify!($x), stringify!($y))
    };
}

fn main() {
    pair!(z"hey");
    either!(1 | 2);
    let digit = match 7 {
        0...9 => true,
        _ => false,
    };
    println!("{}", digit);
}
$ rustc --edition 2018 macros.rs && ./macros
warning: `...` range patterns are deprecated
  --> macros.rs:17:10
   |
17 |         0...9 => true,
   |          ^^^ help: use `..=` for an inclusive range
   |
   = warning: this is accepted in the current edition (Rust 2018) but is a hard error in Rust 2021!
   = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html>
   = note: `#[warn(ellipsis_inclusive_range_patterns)]` (part of `#[warn(rust_2021_compatibility)]`) on by default

warning: 1 warning emitted

z then "hey"
1 or 2
true
$ rustc --edition 2021 macros.rs
error: prefix `z` is unknown
  --> macros.rs:14:11
   |
14 |     pair!(z"hey");
   |           ^ unknown prefix
   |
   = note: prefixed identifiers and literals are reserved since Rust 2021
help: consider inserting whitespace here
   |
14 |     pair!(z "hey");
   |            +

error: `$x:pat` is followed by `|`, which is not allowed for `pat` fragments
 --> macros.rs:8:13
  |
8 |     ($x:pat | $y:pat) => {
  |      ------ ^ not allowed after `pat` fragments
  |      |
  |      help: try a `pat_param` fragment specifier instead: `$x:pat_param`
  |
  = note: allowed there are: `=>`, `,`, `=`, `if`, `if let` or `in`

error[E0783]: `...` range patterns are deprecated
  --> macros.rs:17:9
   |
17 |         0...9 => true,
   |         ^---^
   |          |
   |          help: use `..=` for an inclusive range

error: aborting due to 3 previous errors

For more information about this error, try `rustc --explain E0783`.
$ grep -n -E 'z "|pat_param|0\.\.=' macros.rs
8:    ($x:pat_param | $y:pat) => {
14:    pair!(z "hey");
17:        0..=9 => true,
$ rustc --edition 2021 macros.rs && ./macros
z then "hey"
1 or 2
true
```

- `pair!` takes any two token trees, `$a:tt $b:tt`, and prints them, with `stringify!`. `either!` takes a pattern, a `|`, and another pattern. The `match` uses `0...9`, an old way to write the range 0 to 9.
- In 2018, it runs: `z then "hey"`, so `z"hey"` was two tokens, an identifier and a string. `1 or 2`, the two patterns either side of the `|`. And one warning, `ellipsis_inclusive_range_patterns`, for `...`: `accepted in the current edition (Rust 2018) but is a hard error in Rust 2021!`
- In 2021, three errors. `prefix z is unknown`, `prefixed identifiers and literals are reserved since Rust 2021`: `z"hey"` is one token now, a literal with a prefix, and `z` isn't one Rust knows. The guide: "any_identifier#, any_identifier"...", any_identifier'...', and 'any_identifier# are now reserved syntax, and no longer tokenize." It keeps room for new syntax: "f"" as a short-hand for a format string" is one of the guide's ideas. The fix is a space, `z "hey"`, two tokens again.
- The second error is about `$x:pat`: it "is followed by `|`, which is not allowed for `pat` fragments". In 2021, `:pat` matches a whole `A | B`, so a `|` after it would be ambiguous. "The new $_:pat_param behaves like $_:pat did before; it does not match (top level) |." The edition that counts is the macro's: "the only relevant edition is the edition of the crate where the macro is defined."
- `E0783`, the `...` warning, now an error: `use ..= for an inclusive range`.
- `sed` makes the three fixes, and 2021 prints the same three lines 2018 did. 2018 warned about one of the three. The other two have migration lints, `rust_2021_prefixes_incompatible_syntax` and `rust_2021_incompatible_or_patterns`, which aren't on by default, and which `cargo fix --edition` turns on.

## Rust 2021: C-string literals

The prefixes 2021 reserved left room for one 2021 has used:

```console runnable
$ cat cstr.rs
fn main() {
    let name = c"lab";
    println!("{:?}, {} bytes with the NUL", name, name.to_bytes_with_nul().len());
}
$ rustc --edition 2018 cstr.rs
error: expected one of `!`, `.`, `::`, `;`, `?`, `else`, `{`, or an operator, found `"lab"`
 --> cstr.rs:2:17
  |
2 |     let name = c"lab";
  |                 ^^^^^ expected one of 8 possible tokens
  |
  = note: you may be trying to write a c-string literal
  = note: c-string literals require Rust 2021 or later
  = help: pass `--edition 2024` to `rustc`
  = note: for more on editions, read https://doc.rust-lang.org/edition-guide

error: aborting due to 1 previous error

$ rustc --edition 2021 cstr.rs && ./cstr
"lab", 4 bytes with the NUL
```

- `c"lab"` is a C-string literal: a `&CStr`, with the NUL that C wants at the end. "Starting with Rust 1.77, C-strings can be written using C-string literal syntax with the c or cr prefix."
- In 2018 it's `c`, then a string: `expected one of ... found "lab"`. The notes know what was meant: `c-string literals require Rust 2021 or later`.
- In 2021: `"lab", 4 bytes with the NUL`, three letters and the NUL. A 2018 crate can't write one, since `c"lab"` might mean two tokens to a 2018 macro.

## Rust 2021: the feature resolver

The last 2021 change is in Cargo. A library with a feature, and a program that uses it twice, once without the feature and once with it, as a build dependency:

```console runnable
$ cargo new -q --lib --edition 2021 flags && cargo new -q --edition 2018 app
$ cat flags/src/lib.rs
/// Whether this build of flags has the extra feature.
pub fn extra() -> bool {
    cfg!(feature = "extra")
}
$ sed -n '/^\[dependencies/,$p' Cargo.toml
[dependencies]
flags = { path = "../flags" }

[build-dependencies]
flags = { path = "../flags", features = ["extra"] }
$ cat build.rs
fn main() {
    println!("cargo::warning=the build script sees extra = {}", flags::extra());
}
$ cat src/main.rs
fn main() {
    println!("the program sees extra = {}", flags::extra());
}
$ cargo run
     Locking 1 package to highest compatible version
   Compiling flags v0.1.0 (/home/learner/lab/tour/ws/flags)
   Compiling app v0.1.0 (/home/learner/lab/tour/ws/app)
warning: app@0.1.0: the build script sees extra = true
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/app`
the program sees extra = true
$ cargo clean -q && cargo build -v 2>&1 | grep -c 'Running .*rustc --crate-name flags'
1
$ grep edition Cargo.toml && cargo run
edition = "2021"
   Compiling flags v0.1.0 (/home/learner/lab/tour/ws/flags)
   Compiling app v0.1.0 (/home/learner/lab/tour/ws/app)
warning: app@0.1.0: the build script sees extra = true
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/app`
the program sees extra = false
$ cargo clean -q && cargo build -v 2>&1 | grep -c 'Running .*rustc --crate-name flags'
2
$ cat Cargo.toml && cargo run -p app
[workspace]
members = ["app", "flags"]
warning: virtual workspace defaulting to `resolver = "1"` despite one or more workspace members being on edition 2021 which implies `resolver = "2"`
  |
  = note: to keep the current resolver, specify `workspace.resolver = "1"` in the workspace root's manifest
  = note: to use the edition 2021 resolver, specify `workspace.resolver = "2"` in the workspace root's manifest
  = note: for more details see https://doc.rust-lang.org/cargo/reference/resolver.html#resolver-versions
   Compiling flags v0.1.0 (/home/learner/lab/tour/ws/flags)
   Compiling app v0.1.0 (/home/learner/lab/tour/ws/app)
warning: app@0.1.0: the build script sees extra = true
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.20s
     Running `target/debug/app`
the program sees extra = true
$ cat Cargo.toml && cargo run -q -p app 2>&1 | grep sees
[workspace]
members = ["app", "flags"]
resolver = "2"
the program sees extra = false
```

- `flags` is a 2021 library, with a feature `extra`, and `extra()` says whether the build of `flags` that's calling it has it, with `cfg!`. `app` is a 2018 program.
- `app` depends on `flags` without features, and its build script, as a build dependency, with `extra`.
- `build.rs` prints a `cargo::warning=` line, which Cargo shows as a warning: `warning: app@0.1.0: the build script sees extra = true`. That's how the build script's view gets on screen.
- As 2018, the program sees `extra = true` too, though it never asked for the feature. Cargo's first resolver merges every feature asked for a package into one build of it, for normal and build dependencies alike. `cargo build -v` shows each `rustc` that Cargo runs, and there's one for `flags`.
- As 2021, `the program sees extra = false`. The guide: "edition = "2021" implies resolver = "2" in Cargo.toml." and "The new feature resolver no longer merges all requested features for crates that are depended on in multiple ways." `flags` was built twice, once with `extra` for the build script and once without it for the program: two `rustc` runs for `flags`, though Cargo's `Compiling flags` line only shows once.
- A virtual workspace has no `[package]`, so no edition to imply a resolver: `virtual workspace defaulting to resolver = "1" despite one or more workspace members being on edition 2021 which implies resolver = "2"`, and the program sees `true` again. "The resolver is a global setting for a workspace, and the setting is ignored in dependencies. The setting is only honored for the top-level package of the workspace."
- `resolver = "2"` under `[workspace]` sets it, as the note says, and the program sees `false` again.
- A build that compiled because some other package turned a feature on can fail with resolver 2. The guide's fix is to "ensure that the dependency is declared with the features you are actually using."

## Check yourself

```quiz
id: use-paths
question: "A crate has modules `units` and `report` at its root. Inside `report`, `use units::km;` builds in 2015 and fails in 2018. Which `use` builds in both?"
options:
  - text: "`use crate::units::km;`"
    correct: true
  - text: "`use ::units::km;`"
    why: "In 2018, a path starting with `::` names an external crate, and `units` is a module of this one."
  - text: "`use self::units::km;`"
    why: "`self` is `report`, which has no `units` in it. `crate` is the root, where `units` is."
explain: "In 2015, `use` paths started at the crate root. In 2018 they start where the `use` is, like other paths, and `crate::` names the root in both."
```

```quiz
id: extern-crate
question: "rustc gets `--extern units=libunits.rlib`, and a submodule has `use units::km;`. What else does the crate need, in 2015 and in 2018?"
options:
  - text: "`extern crate units;` at the root in 2015, and nothing in 2018"
    correct: true
  - text: "`extern crate units;` in both editions"
    why: "2018 put the `--extern` crates in scope everywhere: \"extern crate names are in scope in the entire crate, including submodules.\""
  - text: "Nothing in either: `--extern` is enough"
    why: "Not in 2015: `use of unresolved module or unlinked crate units`, with a `help` to add `extern crate units;`."
explain: "Cargo passes an `--extern` for every dependency, which is why a 2018 crate never needs `extern crate` for them."
```

```quiz
id: prelude-collision
question: "Why did adding `TryInto` to the prelude have to wait for an edition?"
options:
  - text: "A crate with its own trait method named `try_into` would have two candidates for the same call, and stop compiling"
    correct: true
  - text: "`TryInto` didn't exist until Rust 2021"
    why: "It's older. A 2018 crate could always `use std::convert::TryInto;`. Only its place in the prelude is new."
  - text: "Prelude items are compiled into each crate, and 2018 crates can't hold more"
    why: "The prelude is a list of names, imported into every module. Adding a name is what can break a call."
explain: "`collide.rs` showed it with `FromIterator`: `E0034`, `multiple applicable items in scope`. A fully qualified call, `<Vec<i32> as Assemble>::from_iter`, names the trait."
```

```quiz
id: array-into-iter
question: "`let array = [1, 2, 3];` In a Rust 2018 crate, what are the items of `array.into_iter()`, and of `for x in array`?"
options:
  - text: "`&i32` for `array.into_iter()`, and `i32` for the `for` loop"
    correct: true
  - text: "`i32` for both: arrays implement `IntoIterator`"
    why: "They do, in every edition, but 2015 and 2018 still read the method call `array.into_iter()` as `(&array).into_iter()`, with a warning."
  - text: "`&i32` for both"
    why: "The old meaning only applies to the method call syntax. The `for` loop uses the array's own `IntoIterator`."
explain: "\"This only applies to the .into_iter() method call syntax. It does not affect any other syntax such as for e in [1, 2, 3]\"."
```

```quiz
id: capture-drop
question: "`let pair = (Noisy(\"first\"), Noisy(\"second\"));` and, in an inner block, `let c = move || println!(\"{}\", pair.0.0);`. When is `pair` dropped in 2018, and in 2021?"
options:
  - text: "In 2018 with `c`, at the end of the inner block. In 2021 at the end of `main`: `c` only copied the `&str` it uses"
    correct: true
  - text: "With `c` in both editions: a `move` closure takes what it uses"
    why: "In 2021 it takes only what it uses, `pair.0.0`, a `&'static str`, which is `Copy`. `pair` stays in `main`."
  - text: "At the end of `main` in both"
    why: "A 2018 closure captures whole variables, so the `move` closure owned all of `pair`, and dropped it with itself."
explain: "No error and no warning in either edition, just a different order. `cargo fix --edition` adds `let _ = &pair;` to keep the 2018 order."
```

```quiz
id: panic-format
question: "`panic!(\"missing {}\");` What does it do in 2018, and in 2021?"
options:
  - text: "2018 panics with the message `missing {}`, and warns. 2021 refuses to compile it: one placeholder, no argument"
    correct: true
  - text: "Both refuse to compile it, like `println!(\"missing {}\")`"
    why: "In 2018, `panic!` with one argument doesn't look at it: \"The panic!() macro only uses string formatting when it's invoked with more than one argument.\""
  - text: "Both panic with `missing {}`"
    why: "2021's `panic!` always formats, like `println!`, so a `{}` needs an argument."
explain: "To keep the braces in a 2021 message, write `{{}}`, or `panic!(\"{}\", \"missing {}\")`."
```

```quiz
id: macro-pat
question: "A Rust 2021 crate defines `macro_rules! either { ($x:pat | $y:pat) => {…} }`, and gets \"`$x:pat` is followed by `|`\". What fixes it?"
options:
  - text: "`$x:pat_param`: in 2021, `:pat` can take a `|` itself, and `:pat_param` is the old meaning"
    correct: true
  - text: "Calling the macro from a 2018 crate"
    why: "The macro's own crate decides: \"the only relevant edition is the edition of the crate where the macro is defined.\""
  - text: "`$x:tt | $y:tt`"
    why: "That would match only single-token patterns. `:pat_param` matches any pattern without a top-level `|`, which is what `:pat` did before 2021."
explain: "\"The new $_:pat_param behaves like $_:pat did before; it does not match (top level) |.\" It's available in every edition."
```

```quiz
id: virtual-resolver
question: "A virtual workspace, with no `[package]` in its root `Cargo.toml`, has members in Rust 2021. Which feature resolver does it use?"
options:
  - text: "Resolver 1, with a warning, until the root sets `resolver = \"2\"` under `[workspace]`"
    correct: true
  - text: "Resolver 2: the members are 2021"
    why: "A member's edition doesn't pick the workspace's resolver. \"The setting is only honored for the top-level package of the workspace\", and a virtual root has none."
  - text: "Each member's own: resolver 2 for 2021 members, 1 for older ones"
    why: "There's one resolver per workspace: \"The resolver is a global setting for a workspace\"."
explain: "Cargo warned: `virtual workspace defaulting to resolver = \"1\" despite one or more workspace members being on edition 2021`."
```

```command
id: extern-2018
question: "In `~/lab/tour`, compile `trip.rs` as Rust 2018 with rustc, with the crate `units` from `libunits.rlib`."
accept: [rustc --edition 2018 --extern units=libunits.rlib trip.rs]
pattern: '^rustc(?=.* --edition(=| )2018( |$))(?=.* --extern(=| )units=(\./)?libunits\.rlib( |$))(?=.* trip\.rs( |$))( (--edition(=| )2018|--extern(=| )units=(\./)?libunits\.rlib|trip\.rs)){3}$'
placeholder: rustc …
```

## Practice

```task
id: fleet
title: A 2018 library in Rust 2021
goal: |
  `~/lab/fleet` is a Rust 2018 library about the vans and trucks of a fleet, and what they carry:

      pub trait Vehicle { fn name(&self) -> String; fn limit(&self) -> u32; }

      pub fn roster(fleet: &[Box<dyn Vehicle>]) -> String
      pub fn class(kg: u32) -> &'static str
      pub fn total(loads: [u32; 3]) -> u32
      pub fn fits(kg: u32, vehicle: &dyn Vehicle) -> bool
      pub fn smallest(fleet: &[Box<dyn Vehicle>], kg: u32) -> u32

  Each function's documentation says what it does, and it does it, in 2018. Move the library to Rust 2021, in `Cargo.toml`, and change the code so that it builds, and does just what it did in 2018. `smallest` panics with the message `no vehicle carries 5000 kg` when none of the fleet carries a load of 5000 kg, and must keep doing so.
hints:
  - "Change the edition first, and `cargo build`: each error is one of the 2021 changes in the lesson."
  - "`total` calls `loads.into_iter()`: in 2018 the items were `&u32`, and in 2021 they're `u32`."
  - "`Fit` has a method named `try_into`, and 2021's prelude has a trait with one too. `Fit::try_into(kg, limit)` names the trait."
  - "In 2021 a `panic!` with one argument formats it, like `println!`: `panic!(\"{}\", message)`, or the format string itself."
folder: /home/learner/lab/fleet
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/fleet/Cargo.toml ]; then
    pkg /home/learner/lab/fleet 2018
    cat > /home/learner/lab/fleet/src/lib.rs <<'RS'
  //! A fleet of vehicles, and the loads they carry.

  /// Something that carries loads.
  pub trait Vehicle {
      /// What the vehicle is.
      fn name(&self) -> String;
      /// The most it carries, in kilograms.
      fn limit(&self) -> u32;
  }

  /// A van, for up to 800 kg.
  pub struct Van;

  impl Vehicle for Van {
      fn name(&self) -> String {
          String::from("van")
      }

      fn limit(&self) -> u32 {
          800
      }
  }

  /// A truck, for up to 3000 kg.
  pub struct Truck;

  impl Vehicle for Truck {
      fn name(&self) -> String {
          String::from("truck")
      }

      fn limit(&self) -> u32 {
          3000
      }
  }

  /// A load that may fit in a vehicle.
  pub trait Fit: Sized {
      /// The load, if it's at most `limit`.
      fn try_into(self, limit: u32) -> Option<Self>;
  }

  impl Fit for u32 {
      fn try_into(self, limit: u32) -> Option<u32> {
          if self <= limit {
              Some(self)
          } else {
              None
          }
      }
  }

  /// Each vehicle's name and limit, one per line: "van 800".
  pub fn roster(fleet: &[Box<Vehicle>]) -> String {
      let mut lines = String::new();
      for vehicle in fleet {
          lines.push_str(&format!("{} {}\n", vehicle.name(), vehicle.limit()));
      }
      lines
  }

  /// "small" for a load of up to 99 kg, "medium" for 100 to 999 kg, and "large" for more.
  pub fn class(kg: u32) -> &'static str {
      match kg {
          0...99 => "small",
          100...999 => "medium",
          _ => "large",
      }
  }

  /// The total of three loads.
  pub fn total(loads: [u32; 3]) -> u32 {
      let mut sum = 0;
      for kg in loads.into_iter() {
          sum += *kg;
      }
      sum
  }

  /// Whether `vehicle` carries a load of `kg`.
  pub fn fits(kg: u32, vehicle: &Vehicle) -> bool {
      kg.try_into(vehicle.limit()).is_some()
  }

  /// The smallest limit in `fleet` that carries `kg`. Panics with "no vehicle carries <kg> kg"
  /// if none does.
  pub fn smallest(fleet: &[Box<Vehicle>], kg: u32) -> u32 {
      let mut limits: Vec<u32> = fleet
          .iter()
          .map(|vehicle| vehicle.limit())
          .filter(|&limit| limit >= kg)
          .collect();
      if limits.is_empty() {
          let message = format!("no vehicle carries {} kg", kg);
          panic!(message);
      }
      limits.sort();
      limits[0]
  }
  RS
  fi
checks:
  - name: The library does what it did in 2018
    run: |
      sy-test /home/learner/lab/fleet <<'RS'
      use fleet::{Truck, Van, Vehicle, class, fits, roster, smallest, total};

      fn fleet() -> Vec<Box<dyn Vehicle>> {
          vec![Box::new(Truck), Box::new(Van), Box::new(Van)]
      }

      #[test]
      fn roster_lines() {
          assert_eq!(roster(&fleet()), "truck 3000\nvan 800\nvan 800\n");
          assert_eq!(roster(&[]), "");
      }

      #[test]
      fn classes() {
          let got: Vec<&str> = [0, 99, 100, 999, 1000].iter().map(|&kg| class(kg)).collect();
          assert_eq!(got, ["small", "small", "medium", "medium", "large"]);
      }

      #[test]
      fn totals() {
          assert_eq!(total([120, 0, 35]), 155);
          assert_eq!(total([0, 0, 0]), 0);
      }

      #[test]
      fn fitting() {
          assert!(fits(800, &Van));
          assert!(!fits(801, &Van));
          assert!(fits(3000, &Truck));
      }

      #[test]
      fn smallest_limit() {
          assert_eq!(smallest(&fleet(), 500), 800);
          assert_eq!(smallest(&fleet(), 801), 3000);
      }

      #[test]
      #[should_panic(expected = "no vehicle carries 5000 kg")]
      fn nothing_carries_it() {
          smallest(&fleet(), 5000);
      }
      RS
    expect: ok
    timeout: 180
  - name: fleet is in Rust 2021
    run: |
      cd /home/learner/lab/fleet
      cargo metadata -q --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"' | sort -u | tr -d '"'
    expect: "edition:2021"
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/fleet
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/fleet
  sed -i 's/^edition = "2018"$/edition = "2021"/' Cargo.toml
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  for old, new in [
      ("&[Box<Vehicle>]", "&[Box<dyn Vehicle>]"),
      ("vehicle: &Vehicle", "vehicle: &dyn Vehicle"),
      ("100...999", "100..=999"),
      ("0...99", "0..=99"),
      ("for kg in loads.into_iter() {\n        sum += *kg;", "for kg in loads {\n        sum += kg;"),
      ("kg.try_into(vehicle.limit())", "Fit::try_into(kg, vehicle.limit())"),
      ("panic!(message);", "panic!(\"{}\", message);"),
  ]:
      assert old in t, old
      t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: depot
title: The 2021 resolver in a virtual workspace
goal: |
  `~/lab/depot` is a virtual workspace with two members, both in Rust 2021: `codec`, a library that writes settings as `name=value` lines, and as JSON with its `json` feature; and `app`, a library whose build script writes its default settings as JSON, with `codec`.

  The root `Cargo.toml` doesn't set a resolver, so Cargo warns, and uses resolver 1. Make the workspace use the resolver that Rust 2021 implies, and keep `app` working: `app::settings`, `app::lines` and `app::DEFAULTS` should do what they do now. Change only `Cargo.toml` files: `codec`'s JSON should stay behind its `json` feature.
hints:
  - "With `resolver = \"2\"` under `[workspace]`, `cargo build` says what `app` is missing, and why."
  - "The build script's `codec` has `json`, from `[build-dependencies]`. Resolver 1 gave it to `app`'s own `codec` as well. Resolver 2 builds two `codec`s, and only gives each what was asked for it."
folder: /home/learner/lab/depot
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/depot/Cargo.toml ]; then
    mkdir -p /home/learner/lab/depot
    printf '[workspace]\nmembers = ["app", "codec"]\n' > /home/learner/lab/depot/Cargo.toml
    pkg /home/learner/lab/depot/codec 2021
    printf '\n[features]\njson = []\n' >> /home/learner/lab/depot/codec/Cargo.toml
    cat > /home/learner/lab/depot/codec/src/lib.rs <<'RS'
  //! Settings, a list of names and numbers, written out.

  /// The settings as `name=value` lines.
  pub fn to_lines(settings: &[(&str, u32)]) -> String {
      settings
          .iter()
          .map(|(name, value)| format!("{name}={value}\n"))
          .collect()
  }

  /// The settings as a JSON object.
  #[cfg(feature = "json")]
  pub fn to_json(settings: &[(&str, u32)]) -> String {
      let fields: Vec<String> = settings
          .iter()
          .map(|(name, value)| format!("\"{name}\":{value}"))
          .collect();
      format!("{{{}}}", fields.join(","))
  }
  RS
    pkg /home/learner/lab/depot/app 2021
    cat >> /home/learner/lab/depot/app/Cargo.toml <<'T'
  codec = { path = "../codec" }

  [build-dependencies]
  codec = { path = "../codec", features = ["json"] }
  T
    cat > /home/learner/lab/depot/app/build.rs <<'RS'
  use std::env;
  use std::fs;
  use std::path::PathBuf;

  fn main() {
      let defaults = codec::to_json(&[("port", 8080), ("workers", 4)]);
      let out = PathBuf::from(env::var("OUT_DIR").unwrap());
      fs::write(out.join("defaults.json"), defaults).unwrap();
  }
  RS
    cat > /home/learner/lab/depot/app/src/lib.rs <<'RS'
  //! The app's settings.

  /// The default settings, as JSON, from the build script.
  pub const DEFAULTS: &str = include_str!(concat!(env!("OUT_DIR"), "/defaults.json"));

  /// The settings for `port` and `workers`, as JSON.
  pub fn settings(port: u32, workers: u32) -> String {
      codec::to_json(&[("port", port), ("workers", workers)])
  }

  /// The settings for `port` and `workers`, as lines.
  pub fn lines(port: u32, workers: u32) -> String {
      codec::to_lines(&[("port", port), ("workers", workers)])
  }
  RS
  fi
checks:
  - name: app's settings, lines and defaults
    run: |
      sy-test /home/learner/lab/depot/app <<'RS'
      #[test]
      fn json_and_lines() {
          assert_eq!(app::settings(80, 2), r#"{"port":80,"workers":2}"#);
          assert_eq!(app::lines(80, 2), "port=80\nworkers=2\n");
          assert_eq!(app::DEFAULTS, r#"{"port":8080,"workers":4}"#);
      }
      RS
    expect: ok
    timeout: 180
  - name: The workspace sets resolver 2, and builds with no warnings
    run: |
      cd /home/learner/lab/depot
      r=$(grep -c -E "^[[:space:]]*resolver[[:space:]]*=[[:space:]]*[\"']2[\"']" Cargo.toml)
      w=$(cargo build 2>&1 | grep -c '^warning')
      echo "resolver=$r warnings=$w"
    expect: "resolver=1 warnings=0"
    timeout: 180
  - name: codec's JSON is behind its json feature, and app uses it
    run: |
      cd /home/learner/lab/depot
      echo "gate=$(grep -c -F '#[cfg(feature = "json")]' codec/src/lib.rs) default=$(grep -c -E '^default' codec/Cargo.toml) uses=$(grep -c 'codec::to_json' app/src/lib.rs)"
    expect: "gate=1 default=0 uses=1"
solution: |
  cd /home/learner/lab/depot
  printf '[workspace]\nmembers = ["app", "codec"]\nresolver = "2"\n' > Cargo.toml
  sed -i 's|^codec = { path = "../codec" }$|codec = { path = "../codec", features = ["json"] }|' app/Cargo.toml
  cargo build
```
