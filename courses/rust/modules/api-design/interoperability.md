---
id: interoperability
title: "Interoperability"
summary: "A type is useful to the extent it works with everything else: with `HashSet` and `sort`, with `{}` and `parse`, with `?` and `Box<dyn Error>`, with threads, and with serde. Rust's orphan rule means only the crate that defines a type can give it those traits, so this lesson gives them to `tint`: the common derives, `Display` and `FromStr`, `From` conversions, an error type that implements `Error`, a test that keeps the types `Send` and `Sync`, serde support behind a `serde` feature, and a writer taken by value."
minutes: 40
objectives:
  - "Explain the orphan rule, and why it makes a library responsible for implementing the common traits on its own types"
  - "Derive or implement `Clone`, `Copy`, `Debug`, `Default`, `PartialEq`, `Eq`, `Hash`, `PartialOrd`, `Ord` and `Display` where they make sense, and `FromStr` for a type that has a text form"
  - "Convert with `From`, `TryFrom`, `AsRef` and `AsMut`, and never implement `Into` or `TryInto` directly"
  - "Give an error type `Display` and `std::error::Error`, with a lowercase message and no trailing punctuation, so `?` can turn it into a `Box<dyn Error>` or an `io::Error`"
  - "Keep public types `Send` and `Sync`, and pin that down with a test that fails to compile when a field breaks it"
  - "Offer serde's `Serialize` and `Deserialize` behind an optional feature named `serde`, and take readers and writers by value"
sources:
  - title: "Rust API Guidelines: Interoperability"
    url: https://rust-lang.github.io/api-guidelines/interoperability.html
  - title: "The Rust Reference: Orphan rules"
    url: https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules
  - title: "std::convert"
    url: https://doc.rust-lang.org/std/convert/index.html
  - title: "std::error::Error"
    url: https://doc.rust-lang.org/std/error/trait.Error.html
  - title: "Serde: Using derive"
    url: https://serde.rs/derive.html
  - title: "The Cargo Book: Features"
    url: https://doc.rust-lang.org/cargo/reference/features.html
resources:
  - title: "Serde: Feature flags"
    url: https://serde.rs/feature-flags.html
    kind: docs
    note: "Serde's own features, `derive`, `std`, `alloc` and `rc`, and what each one turns on."
  - title: "The Rust Reference: Coherence and the orphan rule"
    url: https://doc.rust-lang.org/reference/items/implementations.html#trait-implementation-coherence
    kind: docs
    note: "The exact rules for which crate may implement which trait for which type, with the fundamental types that bend them."
---
## What interoperability asks for

Lesson 1 left `~/lab/tint` with names a Rust programmer can guess. This lesson is about what its types can do with the rest of Rust: go in a `HashSet`, print with `{}`, come out of `parse`, pass through `?`, cross threads, and be saved as JSON. The guidelines' Interoperability chapter has eight items:

| Code | Guideline | In this lesson |
|---|---|---|
| C-COMMON-TRAITS | Types eagerly implement common traits | `Rgb`'s derives and `Display` |
| C-CONV-TRAITS | Conversions use the standard traits `From`, `AsRef`, `AsMut` | `From` for `Rgb`; `AsRef` is in the next lesson |
| C-COLLECT | Collections implement `FromIterator` and `Extend` | the practice, for `Palette` |
| C-SERDE | Data structures implement Serde's `Serialize`, `Deserialize` | `Rgb` behind a feature, and `Palette` in the practice |
| C-SEND-SYNC | Types are `Send` and `Sync` where possible | a test that keeps them so |
| C-GOOD-ERR | Error types are meaningful and well-behaved | `ParseColorError` |
| C-NUM-FMT | Binary number types provide `Hex`, `Octal`, `Binary` formatting | not for `tint`, and why |
| C-RW-VALUE | Generic reader/writer functions take `R: Read` and `W: Write` by value | `Palette::write_to` |

Each one is something a caller can't add for themselves. That's the first thing to see.

## A set of colors

A caller wants to count the different colors in a list of pixels. A `HashSet` does that: collect the colors into one, and each is kept once. `examples/count.rs` tries it:

```console runnable
$ cat examples/count.rs
use std::collections::HashSet;

use tint::Rgb;

fn main() {
    let pixels = ["#ff8800", "#000000", "#ff8800", "#ffffff", "#000000"];
    let colors: Vec<Rgb> = pixels
        .iter()
        .map(|hex| Rgb::from_hex(hex).unwrap())
        .collect();
    let distinct: HashSet<Rgb> = colors.iter().copied().collect();
    println!("{} pixels, {} colors", colors.len(), distinct.len());
}
$ cargo run -q --example count
error[E0277]: the trait bound `Rgb: Eq` is not satisfied
    --> examples/count.rs:11:57
     |
  11 |     let distinct: HashSet<Rgb> = colors.iter().copied().collect();
     |                                                         ^^^^^^^ the trait `Eq` is not implemented for `Rgb`
     |
help: the trait `FromIterator<T>` is conditionally implemented for `HashSet<T, S>`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/collections/hash/set.rs:1182:1
     |
1182 | / impl<T, S> FromIterator<T> for HashSet<T, S>
1183 | | where
1184 | |     T: Eq + Hash,
     | |        --   ---- unsatisfied requirement introduced here: `Rgb: Hash`
     | |        |
     | |        unsatisfied requirement introduced here: `Rgb: Eq`
1185 | |     S: BuildHasher + Default,
     | |_____________________________^
     = note: required for `HashSet<Rgb>` to implement `FromIterator<Rgb>`
note: required by a bound in `collect`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:2073:19
     |
2073 |     fn collect<B: FromIterator<Self::Item>>(self) -> B
     |                   ^^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::collect`

error[E0277]: the trait bound `Rgb: Hash` is not satisfied
    --> examples/count.rs:11:57
     |
  11 |     let distinct: HashSet<Rgb> = colors.iter().copied().collect();
     |                                                         ^^^^^^^ the trait `Hash` is not implemented for `Rgb`
…

For more information about this error, try `rustc --explain E0277`.
error: could not compile `tint` (example "count") due to 2 previous errors
```

`HashSet<T>` stores only types that are `Eq` and `Hash`: it hashes a value to find its slot, then compares it with what's already there. The `help:` shows where that comes from, the `where T: Eq + Hash` on the standard library's `FromIterator` impl for `HashSet`. `Rgb` derives `Clone`, `Copy`, `Debug` and `PartialEq`, and nothing else. The second error is the same as the first with `Hash` for `Eq`: the `…` stands for the notes it repeats.

The caller knows what's missing, and how to write it. But an example is a separate crate that uses `tint` like any other caller, and when it adds the impls itself, at the end of `examples/count.rs`, rustc refuses:

```console runnable
$ tail -n 9 examples/count.rs
}

impl std::hash::Hash for Rgb {
    fn hash<H: std::hash::Hasher>(&self, state: &mut H) {
        (self.r, self.g, self.b).hash(state);
    }
}

impl Eq for Rgb {}
$ cargo run -q --example count
error[E0117]: only traits defined in the current crate can be implemented for types defined outside of the crate
  --> examples/count.rs:15:1
   |
15 | impl std::hash::Hash for Rgb {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^---
   |                          |
   |                          `Rgb` is not defined in the current crate
   |
   = note: impl doesn't have any local type before any uncovered type parameters
   = note: for more information see https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules
   = note: define and implement a trait or new type instead

error[E0117]: only traits defined in the current crate can be implemented for types defined outside of the crate
  --> examples/count.rs:21:1
   |
21 | impl Eq for Rgb {}
   | ^^^^^^^^^^^^---
   |             |
   |             `Rgb` is not defined in the current crate
   |
   = note: impl doesn't have any local type before any uncovered type parameters
   = note: for more information see https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules
   = note: define and implement a trait or new type instead

For more information about this error, try `rustc --explain E0117`.
error: could not compile `tint` (example "count") due to 2 previous errors
```

E0117 is the orphan rule from [[generics-and-traits]]: an impl is allowed only in the crate that defines the trait or the crate that defines the type. `Hash` and `Eq` belong to the standard library and `Rgb` to `tint`, so the example owns neither. The last note's way out, a new type, means a wrapper struct of the caller's own around every `Rgb`, which the guidelines call "an efficient, but inconvenient workaround."

So the guidelines draw the conclusion for the crate that owns the type: "crates that define new types should eagerly implement all applicable, common traits." Only `tint` can. Take the two impls back out of `examples/count.rs` before going on.

## The common traits

The guidelines list the traits that matter most: `Copy`, `Clone`, `Eq`, `PartialEq`, `Ord`, `PartialOrd`, `Hash`, `Debug`, `Display` and `Default`. All but `Display` can be derived, and `Rgb` is three `u8`s, which have every one of them, so a longer `derive` gives `Rgb` the rest:

```console runnable
$ sed -i 's/derive(Clone, Copy, Debug, PartialEq)/derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)/' src/lib.rs
$ grep -n -A1 'derive' src/lib.rs
8:#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
9-pub struct Rgb {
--
25:#[derive(Debug, PartialEq)]
26-pub enum ParseColorError {
$ cat examples/count.rs
use std::collections::HashSet;

use tint::Rgb;

fn main() {
    let pixels = ["#ff8800", "#000000", "#ff8800", "#ffffff", "#000000"];
    let mut colors: Vec<Rgb> = pixels
        .iter()
        .map(|hex| Rgb::from_hex(hex).unwrap())
        .collect();
    let distinct: HashSet<Rgb> = colors.iter().copied().collect();
    println!("{} pixels, {} colors", colors.len(), distinct.len());
    colors.sort();
    colors.dedup();
    println!("sorted: {colors:?}");
    println!("default: {:?}", Rgb::default());
}
$ cargo run -q --example count
5 pixels, 3 colors
sorted: [Rgb { r: 0, g: 0, b: 0 }, Rgb { r: 255, g: 136, b: 0 }, Rgb { r: 255, g: 255, b: 255 }]
default: Rgb { r: 0, g: 0, b: 0 }
```

The example now sorts the colors and removes repeats too, and prints `Rgb::default()`. What each new trait means for a color:

- `Eq` is `PartialEq` plus a promise that every value equals itself. `f64` can't make it, because `NaN != NaN`; three `u8`s can.
- `Hash` must agree with `Eq`: two equal values must hash the same. Deriving both makes sure of it, because both use all three fields.
- `PartialOrd` and `Ord` give colors an order. The derived order compares the fields in the order they're declared, `r`, then `g`, then `b`, so `#000000` comes before `#ff8800`, which comes before `#ffffff`. It isn't an order a painter would choose, but it's consistent, and that's what `sort`, `dedup` after a sort, `BTreeSet<Rgb>` and `BTreeMap<Rgb, _>` keys need.
- `Default` gives each field its default, `0`, so the default color is black, `Rgb { r: 0, g: 0, b: 0 }`, the same as `tint::BLACK`.

`ParseColorError`, the second derive the `grep` found, keeps `Debug` and `PartialEq`; it gets `Display` and `Error` further down.

The guidelines add that types usually have both `Default` and a `new` with no arguments. `Rgb` has public fields, so `Rgb { r, g, b }` is its constructor, and there's no empty `new` to write.

Deriving a trait is also a promise. Once `Rgb` is `Copy`, callers write code that copies it, and a later field that isn't `Copy`, like a `String`, would break them all. For three `u8`s that will always be three `u8`s, the promise is safe. The last lesson of this module comes back to what a change like that does to callers.

## Display and FromStr

`Display` is how a type is printed with `{}`, for people to read, where `Debug` is for programmers. It can't be derived, because only the type's author knows what the text should be. A color's natural text is `#rrggbb`, which is what `to_hex` already makes, so `Display` writes it, and `to_hex` becomes a call to `to_string`. `FromStr` is the other direction, what `str::parse` calls. With them come `From` conversions to and from arrays and a packed `u32`:

```console runnable
$ grep -n -E '^(pub )?use ' src/lib.rs
5:pub use palette::Palette;
7:use std::fmt;
8:use std::str::FromStr;
$ sed -n '/fn to_hex/,/^    }/p' src/lib.rs
    pub fn to_hex(self) -> String {
        self.to_string()
    }
$ sed -n '/^impl fmt::Display/,$p' src/lib.rs
impl fmt::Display for Rgb {
    /// Writes the color as `#rrggbb`.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }
}

impl FromStr for Rgb {
    type Err = ParseColorError;

    /// Parses `#rrggbb`, as [`Rgb::from_hex`] does.
    fn from_str(s: &str) -> Result<Rgb, ParseColorError> {
        Rgb::from_hex(s)
    }
}

impl From<[u8; 3]> for Rgb {
    /// The color with these red, green and blue levels.
    fn from([r, g, b]: [u8; 3]) -> Rgb {
        Rgb { r, g, b }
    }
}

impl From<Rgb> for [u8; 3] {
    /// The color's red, green and blue levels.
    fn from(c: Rgb) -> [u8; 3] {
        [c.r, c.g, c.b]
    }
}

impl From<Rgb> for u32 {
    /// The color's levels packed into one number, `0xRRGGBB`.
    fn from(c: Rgb) -> u32 {
        (u32::from(c.r) << 16) | (u32::from(c.g) << 8) | u32::from(c.b)
    }
}
```

`use std::fmt;` lets the impls say `fmt::Display` and `fmt::Formatter`, the usual style, and `use std::str::FromStr;` brings in the trait. Every type that implements `Display` gets `to_string` for free, through the standard library's `impl<T: Display + ?Sized> ToString for T`, so `to_hex` returns `self.to_string()`. Its doc comment still says what the caller gets, and the `#rrggbb` format lives in one place.

`FromStr` has an associated type, `Err`, for what a failed parse returns. `tint` already has the parser, so `from_str` calls `from_hex`, and the doc comment links to it: rustdoc turns ``[`Rgb::from_hex`]`` into a link.

The three `From` impls are conversions that can't fail: any three levels are a color, and every color has three levels and fits in 24 bits of a `u32`. The guideline says which conversion traits to implement: `From`, `TryFrom`, `AsRef` and `AsMut` "where it makes sense", but `Into` and `TryInto` never: "These traits have a blanket impl based on From and TryFrom. Implement those instead." The standard library's `impl<T, U> Into<U> for T where U: From<T>` turns each `From` into an `Into` going the other way, so callers can use either:

```console runnable
$ cat examples/convert.rs
use tint::Rgb;

fn main() {
    let orange: Rgb = "#ff8800".parse().unwrap();
    println!("{orange} {}", orange.to_hex());
    let purple = Rgb::from([102, 51, 153]);
    let levels: [u8; 3] = purple.into();
    let packed = u32::from(purple);
    println!("{purple} {levels:?} {packed:#08x}");
    let teal: Rgb = [0, 128, 128].into();
    println!("{teal}");
}
$ cargo run -q --example convert
#ff8800 #ff8800
#663399 [102, 51, 153] 0x663399
#008080
```

`"#ff8800".parse()` works because the `let` says `Rgb`, and `{orange}` uses the new `Display`. `Rgb::from([102, 51, 153])` and `purple.into()` are the same conversion written from each end, and `[0, 128, 128].into()` makes a color from an array literal. `{packed:#08x}` prints the `u32` in hex with a `0x` in front, padded to 8 characters: `0x663399`.

There's no `From<u32> for Rgb`. Not every `u32` is a color: `0x1000000` and above have bits in the top byte that `Rgb` has nowhere to put. A conversion that can fail is `TryFrom`, like the standard library's `TryFrom<u32> for u16`. `tint` leaves it out until someone needs it; the guidelines ask for the conversions "where it makes sense", not every conversion that compiles.

## An error type that's an Error

Callers handle errors in a few common ways. `examples/errors.rs` tries two of them: a function that returns `Box<dyn Error>` and uses `?`, the usual style in programs, and `io::Error::new`, which wraps any error as an I/O error:

```console runnable
$ cat examples/errors.rs
use std::error::Error;
use std::io;

use tint::Rgb;

/// The colors in `text`, one `#rrggbb` per line.
fn colors(text: &str) -> Result<Vec<Rgb>, Box<dyn Error>> {
    let mut colors = Vec::new();
    for line in text.lines() {
        colors.push(line.parse()?);
    }
    Ok(colors)
}

fn main() {
    for text in ["#663399\n#008080", "#663399\n#6633", "#66339g"] {
        match colors(text) {
            Ok(colors) => println!("{} colors", colors.len()),
            Err(e) => println!("error: {e}"),
        }
    }
    let e = io::Error::new(
        io::ErrorKind::InvalidData,
        "#6633".parse::<Rgb>().unwrap_err(),
    );
    println!("as an io::Error: {e}");
}
$ cargo run -q --example errors
error[E0277]: `?` couldn't convert the error: `ParseColorError: std::error::Error` is not satisfied
  --> examples/errors.rs:10:33
   |
 7 | fn colors(text: &str) -> Result<Vec<Rgb>, Box<dyn Error>> {
   |                          -------------------------------- required `ParseColorError: std::error::Error` because of this
...
10 |         colors.push(line.parse()?);
   |                          -------^ the trait `std::error::Error` is not implemented for `ParseColorError`
   |                          |
   |                          this has type `Result<_, ParseColorError>`
   |
   = note: the question mark operation (`?`) implicitly performs a conversion on the error value using the `From` trait
   = note: required for `Box<dyn std::error::Error>` to implement `From<ParseColorError>`

error[E0277]: the trait bound `ParseColorError: Into<Box<(dyn std::error::Error + Send + Sync + 'static)>>` is not satisfied
  --> examples/errors.rs:24:9
   |
22 |     let e = io::Error::new(
   |             -------------- required by a bound introduced by this call
23 |         io::ErrorKind::InvalidData,
24 |         "#6633".parse::<Rgb>().unwrap_err(),
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ the trait `std::error::Error` is not implemented for `ParseColorError`
   |
   = note: required for `Box<(dyn std::error::Error + Send + Sync + 'static)>` to implement `From<ParseColorError>`
   = note: required for `ParseColorError` to implement `Into<Box<(dyn std::error::Error + Send + Sync + 'static)>>`
note: required by a bound in `alloc::io::error::<impl std::io::Error>::new`
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/io/error.rs:44:12
   |
42 |     pub fn new<E>(kind: ErrorKind, error: E) -> Error
   |            --- required by a bound in this associated function
43 |     where
44 |         E: Into<Box<dyn error::Error + Send + Sync>>,
   |            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `alloc::io::error::<impl Error>::new`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `tint` (example "errors") due to 2 previous errors
```

Both fail the same way: `ParseColorError` doesn't implement `std::error::Error`. The first error's notes say how `?` works. It converts the error with `From`, and the standard library's `From<E> for Box<dyn Error>` exists only for types that implement `Error`. The second shows the bound on `io::Error::new`: its error must convert into `Box<dyn Error + Send + Sync + 'static>`.

The guideline is short: "Error types should always implement the std::error::Error trait". `Error` needs `Debug`, which `ParseColorError` derives, and `Display`, which is the message, so `tint` writes both:

```console runnable
$ sed -n '/^impl fmt::Display for ParseColorError/,$p' src/lib.rs
impl fmt::Display for ParseColorError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ParseColorError::BadLength(n) => {
                write!(f, "expected 7 characters like #ff8800, found {n}")
            }
            ParseColorError::BadDigit(c) => write!(f, "{c:?} is not a hex digit"),
        }
    }
}

impl std::error::Error for ParseColorError {}
```

"The error message given by the Display representation of an error type should be lowercase without trailing punctuation, and typically concise." The guidelines' examples are the standard library's own, like "invalid IP address syntax". A message is often printed inside another, after `error: ` or after a caller's own words, where a capital letter or a full stop would be out of place. `{c:?}` prints the character with `Debug`, in quotes, so `'g'` is clearly the character that was wrong.

`impl std::error::Error for ParseColorError {}` is empty: every method of `Error` has a default. The one that matters, `source`, returns `None` by default, which is right for an error that isn't caused by another one. Now both calls work:

```console runnable
$ cargo run -q --example errors
2 colors
error: expected 7 characters like #ff8800, found 5
error: 'g' is not a hex digit
as an io::Error: expected 7 characters like #ff8800, found 5
```

The first text has two good colors. The second fails on its second line, `#6633`, five characters long, and `?` returns that error from `colors`. The third has a `g`. The `io::Error` prints the message of the error inside it.

The same guideline rules out `()` as an error type: "Never use () as an error type, even where there is no useful additional information for the error to carry." It has no `Display`, no `Error`, and an unhelpful `Debug`, `()`. A failure with nothing to report gets a unit struct, `struct NoColor;`, with `Display` and `Error`. Writing those impls by hand for a large error type is what `thiserror` saves you from, as in [[error-handling]].

## Send and Sync

`io::Error::new` needed `Send + Sync` as well as `Error`, and it got them without asking. "Send and Sync are automatically implemented when the compiler determines it is appropriate": a struct is `Send` if all its fields are, and `Sync` if all its fields are, as [[concurrency]] showed. That makes them part of `tint`'s public API that nothing in the source mentions. A change to a private field can take them away, and every caller that sends a `Palette` to a thread stops compiling.

The guideline's answer is a test that fails to compile when that happens. A generic function with the bounds and an empty body is enough: calling it with a type makes rustc check the bounds, and running it does nothing. `src/lib.rs` gets a test module at the end:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;

    fn assert_send_sync<T: Send + Sync>() {}

    #[test]
    fn types_are_send_and_sync() {
        assert_send_sync::<Rgb>();
        assert_send_sync::<Palette>();
        assert_send_sync::<ParseColorError>();
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

To see it work, change the palette's name from a `String` to an `Rc<str>`, a reference-counted string, which is cheaper to clone but is neither `Send` nor `Sync`:

```console runnable
$ sed -i 's/    name: String,/    name: std::rc::Rc<str>,/; s/name: name.to_string(),/name: name.into(),/' src/palette.rs
$ cargo test -q --lib
error[E0277]: `Rc<str>` cannot be sent between threads safely
   --> src/lib.rs:143:28
    |
143 |         assert_send_sync::<Palette>();
    |                            ^^^^^^^ `Rc<str>` cannot be sent between threads safely
    |
    = help: within `palette::Palette`, the trait `Send` is not implemented for `Rc<str>`
note: required because it appears within the type `palette::Palette`
   --> src/palette.rs:7:12
    |
  7 | pub struct Palette {
    |            ^^^^^^^
note: required by a bound in `assert_send_sync`
   --> src/lib.rs:138:28
    |
138 |     fn assert_send_sync<T: Send + Sync>() {}
    |                            ^^^^ required by this bound in `assert_send_sync`

error[E0277]: `Rc<str>` cannot be shared between threads safely
   --> src/lib.rs:143:28
    |
143 |         assert_send_sync::<Palette>();
    |                            ^^^^^^^ `Rc<str>` cannot be shared between threads safely
    |
    = help: within `palette::Palette`, the trait `Sync` is not implemented for `Rc<str>`
note: required because it appears within the type `palette::Palette`
   --> src/palette.rs:7:12
    |
  7 | pub struct Palette {
    |            ^^^^^^^
note: required by a bound in `assert_send_sync`
   --> src/lib.rs:138:35
    |
138 |     fn assert_send_sync<T: Send + Sync>() {}
    |                                   ^^^^ required by this bound in `assert_send_sync`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `tint` (lib test) due to 2 previous errors
```

`cargo test` doesn't get as far as running anything: the test binary doesn't build, and the note ``required because it appears within the type `palette::Palette` `` points at the field type that took the traits away. Without the test, `tint` itself would still build, and the first to find out would be a caller. Put the `String` back:

```console runnable
$ sed -i 's/    name: std::rc::Rc<str>,/    name: String,/; s/name: name.into(),/name: name.to_string(),/' src/palette.rs
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The test checks `ParseColorError` too, for C-GOOD-ERR's second rule: error types "should implement the Send and Sync traits", so that `io::Error::new` takes them, a thread can return them, and an `Arc` can share them.

## serde behind a feature

"Types that play the role of a data structure should implement Serialize and Deserialize." A color is data: someone will want to read colors from a JSON or TOML file, or send them to another process. But serde isn't free. Its derive macros are a procedural macro crate that pulls in `syn`, `quote` and `proc-macro2` ([[procedural-macros]]), and every program that uses `tint` would compile them, whether or not it ever serializes a color.

So the guideline continues: "If a crate does not already depend on Serde for other reasons, it may wish to gate Serde impls behind a Cargo cfg. This way downstream libraries only need to pay the cost of compiling Serde if they need those impls to exist." `cargo add --optional` adds a dependency that's off unless a feature turns it on:

```console runnable
$ cargo add serde --optional --features derive
    Updating crates.io index
      Adding serde v1.0.229 to optional dependencies
             Features:
             + derive
             + serde_derive
             + std
             - alloc
             - rc
             - unstable
      Adding feature `serde`
    Updating crates.io index
     Locking 7 packages to highest Rust 1.99.0 compatible versions
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding serde v1.0.229
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
      Adding syn v3.0.9
      Adding unicode-ident v1.0.27
$ sed -n '/^\[features\]/,/^\[\[example/p' Cargo.toml
[features]
names = []
serde = ["dep:serde"]

[dependencies]
serde = { version = "1.0.229", features = ["derive"], optional = true }

[[example]]
```

`Adding serde v1.0.229 to optional dependencies` is the newest serde when this was captured; yours may be newer. `+ derive` is the feature asked for with `--features derive`, and the `+` features below it are the ones it, and serde's defaults, turn on. The line that matters is ``Adding feature `serde` ``: Cargo wrote a feature called `serde`, `serde = ["dep:serde"]`, whose only job is to turn on the optional dependency. `dep:serde` means the dependency, as opposed to a feature of the same name. The 7 packages locked are serde's own three, `serde`, `serde_core` and `serde_derive`, and the four its derive macros are built with. [[cargo-in-depth]] covered features in general.

The name matters. The guidelines: "For consistency with other Serde-based libraries, the name of the Cargo cfg should be simply" `serde`, and "Do not use a different name for the cfg like" `serde_impls`. A caller who wants serde writes `features = ["serde"]` for every library that has it.

The derive goes behind the same feature, with `cfg_attr`:

```console runnable
$ grep -n -B2 '^pub struct Rgb' src/lib.rs
11-#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
12-#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
13:pub struct Rgb {
```

`#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]` means: when the `serde` feature is on, act as if `#[derive(serde::Serialize, serde::Deserialize)]` were written here; when it's off, there's no attribute at all. The derives use full paths, `serde::Serialize`, so there's no `use serde::...` line to put behind a `#[cfg]` of its own.

To try it, `examples/json.rs` uses `serde_json`, added with `--dev`:

```console runnable
$ cargo add --dev serde_json
    Updating crates.io index
      Adding serde_json v1.0.154 to dev-dependencies
             Features:
             + std
             - alloc
             - arbitrary_precision
             - float_roundtrip
             - indexmap
             - preserve_order
             - raw_value
             - unbounded_depth
    Updating crates.io index
     Locking 4 packages to highest Rust 1.99.0 compatible versions
      Adding itoa v1.0.18
      Adding memchr v2.8.3
      Adding serde_json v1.0.154
      Adding zmij v1.0.23
$ printf '\n[[example]]\nname = "json"\nrequired-features = ["serde"]\n' >> Cargo.toml
$ cat examples/json.rs
use tint::Rgb;

fn main() {
    let orange: Rgb = "#ff8800".parse().unwrap();
    let json = serde_json::to_string(&orange).unwrap();
    println!("{json}");
    let back: Rgb = serde_json::from_str(&json).unwrap();
    println!("{back}");
}
$ cargo run -q --example json --features serde
{"r":255,"g":136,"b":0}
#ff8800
```

A dev-dependency is built for the package's examples, tests and benchmarks, but never for its callers. This one locked `serde_json` and three small crates it uses to format and search. The `printf` adds an `[[example]]` table that names `serde` in `required-features`, as lesson 1 did for `names`, so `cargo run --example json` without the feature says which one it needs instead of failing to compile. A color goes to JSON and comes back: serde's derive writes a struct as a map from its field names to their values.

Field names are now part of a format: a JSON file with `"r"` in it can only be read back by an `Rgb` with a field called `r`. That's one more reason renames break callers, which the last lesson takes up.

`cargo tree -e normal` shows what a caller compiles, the normal dependencies, without the dev-dependencies:

```console runnable
$ cargo tree -e normal
tint v0.1.0 (/home/learner/lab/tint)
$ cargo tree -e normal --features serde
tint v0.1.0 (/home/learner/lab/tint)
└── serde v1.0.229
    ├── serde_core v1.0.229
    └── serde_derive v1.0.229 (proc-macro)
        ├── proc-macro2 v1.0.107
        │   └── unicode-ident v1.0.27
        ├── quote v1.0.47
        │   └── proc-macro2 v1.0.107 (*)
        └── syn v3.0.9
            ├── proc-macro2 v1.0.107 (*)
            ├── quote v1.0.47 (*)
            └── unicode-ident v1.0.27
```

Without the feature, `tint` depends on nothing. With it, serde and its macro crates come in, and `(*)` marks a crate already shown above. A caller who never asks for `serde` never builds any of it.

## Readers and writers by value

The palette needs a way out: writing its name and colors as text, to a file, to standard output, or to memory. In Rust, a parameter that accepts anything bytes can be written to is a type parameter `W: Write`. The guideline is about how to take it: "Generic reader/writer functions take R: Read and W: Write by value". `src/palette.rs` gets `use std::io::{self, Write};` at the top and the method:

```console runnable
$ sed -n '/Writes the palette/,/^    }/p' src/palette.rs
    /// Writes the palette as text: its name, then each color as `#rrggbb`, one per line.
    ///
    /// `writer` is taken by value. To use a writer again afterwards, pass `&mut writer`: a
    /// mutable reference to a writer is a writer too.
    pub fn write_to<W: Write>(&self, mut writer: W) -> io::Result<()> {
        writeln!(writer, "{}", self.name)?;
        for c in &self.colors {
            writeln!(writer, "{c}")?;
        }
        Ok(())
    }
$ cat examples/write.rs
use std::io::{self, Write};

use tint::{Palette, Rgb};

fn main() -> io::Result<()> {
    let mut warm = Palette::new("warm");
    warm.push(Rgb::from([255, 136, 0]));
    warm.push(Rgb::from([204, 51, 0]));
    let out = io::stdout().lock();
    warm.write_to(out)?;
    writeln!(out, "--")
}
$ cargo run -q --example write
error[E0382]: borrow of moved value: `out`
  --> examples/write.rs:11:14
   |
 9 |     let out = io::stdout().lock();
   |         --- move occurs because `out` has type `StdoutLock<'_>`, which does not implement the `Copy` trait
10 |     warm.write_to(out)?;
   |                   --- value moved here
11 |     writeln!(out, "--")
   |              ^^^ value borrowed here after move
   |
help: consider mutably borrowing `out`
   |
10 |     warm.write_to(&mut out)?;
   |                   ++++

error[E0596]: cannot borrow `out` as mutable, as it is not declared as mutable
  --> examples/write.rs:11:14
   |
11 |     writeln!(out, "--")
   |              ^^^ cannot borrow as mutable
   |
help: consider changing this to be mutable
   |
 9 |     let mut out = io::stdout().lock();
   |         +++

Some errors have detailed explanations: E0382, E0596.
For more information about an error, try `rustc --explain E0382`.
error: could not compile `tint` (example "write") due to 2 previous errors
```

The example passes `out`, the locked standard output, then writes to it again. Taking it by value moved it into `write_to`, and rustc says so with E0382, "borrow of moved value". The second error, E0596, is because `writeln!` needs `out` mutable. Both `help:` lines say what to do. The standard library has `impl<W: Write + ?Sized> Write for &mut W`: a mutable reference to a writer is a writer. So a function that takes `W` by value can be given `&mut out`, and `out` is still there afterwards:

```console runnable
$ cat examples/write.rs
use std::io::{self, Write};

use tint::{Palette, Rgb};

fn main() -> io::Result<()> {
    let mut warm = Palette::new("warm");
    warm.push(Rgb::from([255, 136, 0]));
    warm.push(Rgb::from([204, 51, 0]));
    let mut out = io::stdout().lock();
    warm.write_to(&mut out)?;
    writeln!(out, "--")?;
    let mut bytes = Vec::new();
    warm.write_to(&mut bytes)?;
    writeln!(out, "{} bytes", bytes.len())
}
$ cargo run -q --example write
warm
#ff8800
#cc3300
--
21 bytes
```

The same call writes into a `Vec<u8>`, which implements `Write` too: 21 bytes, `warm`, `#ff8800` and `#cc3300` with a newline each. Taking `W` by value is the more flexible signature. It accepts a writer the caller is done with, like `File::create(path)?` written right in the call, and through `&mut`, a writer the caller is keeping. A `&mut W` parameter would accept only the second.

The doc comment says so, because the guideline asks: "In the documentation of such functions, briefly remind users that a mut reference can be passed." New Rust users who meet a function that takes their reader by value often think it has to be the last one to use it.

## Hex, octal and binary

C-NUM-FMT asks number types to implement `UpperHex`, `LowerHex`, `Octal` and `Binary`, so `{:X}`, `{:x}`, `{:o}` and `{:b}` work on them. It's for "any number type on which you would consider doing bitwise manipulations like | or &", like a set of bit flags. `Rgb` isn't a number, and nobody ORs two colors. Its `Display` is already hex, and `u32::from(color)` gives the packed number to anyone who wants `{:b}`. `tint` leaves the four traits out, as the guideline does for numeric quantities like `struct Nanoseconds(u64)`.

## Checking again

Clippy, with the feature on so it sees the serde derives too, and the tests:

```console runnable
$ cargo clippy --all-targets --features serde
    Checking serde_core v1.0.229
    Checking zmij v1.0.23
    Checking memchr v2.8.3
    Checking itoa v1.0.18
    Checking serde v1.0.229
    Checking serde_json v1.0.154
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.70s
$ cargo test -q --features serde

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The `Checking` lines are serde's crates and `serde_json`, which `--all-targets` needs for the example; Clippy has nothing to say. `cargo test` builds the examples as well as the tests, so every example whose features are on still compiles: six of the seven, all but `names`. Its first `running 1 test` is the `Send` and `Sync` test. The second, `running 0 tests`, is for the doc tests, and `tint` has none yet.

## Summary

- The orphan rule means only `tint` can implement `std`'s traits on `tint`'s types, so a library implements every common trait that fits, eagerly, before a caller needs it.
- Derive `Clone`, `Copy`, `Debug`, `Default`, `PartialEq`, `Eq`, `Hash`, `PartialOrd` and `Ord` where they're true of the type; write `Display` for the text people read and `FromStr` for parsing it back.
- Implement `From` and `TryFrom`, and `AsRef` and `AsMut` where they fit; never implement `Into` or `TryInto`, which come with `From` and `TryFrom`.
- Error types implement `Display`, with a lowercase message and no trailing punctuation, and `std::error::Error`, so they work with `?`, `Box<dyn Error>` and `io::Error::new`. They're `Send` and `Sync`, and never `()`.
- `Send` and `Sync` follow the fields. A test that calls `fn assert_send_sync<T: Send + Sync>() {}` makes losing them a build failure in the library instead of in its callers.
- serde support goes behind an optional dependency and a feature named `serde`, with `#[cfg_attr(feature = "serde", derive(...))]`, so only callers who want it compile it.
- Functions take `R: Read` and `W: Write` by value, and their docs remind callers that `&mut` works.
## Check yourself

```quiz
id: orphan
question: "A program uses `tint` and wants `HashSet<Rgb>`, but `Rgb` doesn't implement `Hash`. Why can't the program add `impl Hash for Rgb` itself?"
options:
  - text: "The orphan rule: an impl must be in the crate that defines the trait or the crate that defines the type, and the program defines neither `Hash` nor `Rgb`"
    correct: true
  - text: "`Hash` can only be derived, never written by hand"
    why: "`Hash` can be written by hand, and often is, to hash only some fields. `tint` could write one. The program can't, because of where it is, not how it's written."
  - text: "Only the standard library may implement standard traits"
    why: "Any crate may implement a standard trait for its own types, which is exactly what `tint` does in this lesson. The rule is about owning the trait or the type."
explain: "rustc rejects it with E0117. A wrapper type, a newtype, works around it, but every caller would have to write one. That's why the guidelines ask the crate that defines a type to \"eagerly implement all applicable, common traits\"."
```

```quiz
id: never-into
question: "`tint` wants `let levels: [u8; 3] = color.into();` to work. Which impl does it write?"
options:
  - text: "`impl From<Rgb> for [u8; 3]`"
    correct: true
  - text: "`impl Into<[u8; 3]> for Rgb`"
    why: "It compiles, but the guidelines say `Into` \"should never be implemented\": an `Into` impl gives no `From`, so `<[u8; 3]>::from(color)` wouldn't work. `From` gives both, through the standard library's blanket impl of `Into`."
  - text: "`impl AsRef<[u8; 3]> for Rgb`"
    why: "`AsRef` is a cheap borrow of something the value already holds: `as_ref` returns `&[u8; 3]`. `Rgb` holds three fields, not an array, and `.into()` comes from `Into`, not `AsRef`."
explain: "Implement `From` and `TryFrom`; `Into` and `TryInto` come with them for free. The standard library has `impl<T, U> Into<U> for T where U: From<T>`."
```

```quiz
id: err-message
question: "Which `Display` message follows the guidelines for an error type?"
options:
  - text: "`expected 7 characters like #ff8800, found 5`"
    correct: true
  - text: "`Expected 7 characters like #ff8800, found 5.`"
    why: "The guidelines ask for \"lowercase without trailing punctuation\". The message is often printed inside a longer one, after `error: ` or a caller's own context."
  - text: "`BadLength(5)`"
    why: "That's what `Debug` prints. `Display` is for a person: it should say what went wrong in words."
explain: "Look at the standard library's own: \"invalid IP address syntax\", \"provided string was not `true` or `false`\". They're lowercase, short, and end without a full stop."
```

```quiz
id: dyn-error
question: "`fn colors(text: &str) -> Result<Vec<Rgb>, Box<dyn Error>>` uses `line.parse()?`, and `Rgb`'s `FromStr` fails with `ParseColorError`. What does `ParseColorError` need for `?` to compile?"
options:
  - text: "`std::error::Error`, which needs `Debug` and `Display`"
    correct: true
  - text: "Nothing: `?` converts any type into `Box<dyn Error>`"
    why: "`?` calls `From::from`, and the standard library's `From<E> for Box<dyn Error>` is only for `E: Error`. Without it, rustc says the trait `std::error::Error` is not implemented."
  - text: "`Clone`, so `?` can keep a copy"
    why: "`?` moves the error into the box. Nothing is copied."
explain: "This is why the guidelines say error types \"should always implement the std::error::Error trait\". With it, the error works with `?` into `Box<dyn Error>`, with `io::Error::new`, and as the `source()` of another error."
```

```quiz
id: io-error
question: "`io::Error::new(kind, err)` accepts `ParseColorError`. What would make it stop accepting it?"
options:
  - text: "A field that isn't `Send` or `Sync`, like an `Rc<str>`, in `ParseColorError`"
    correct: true
  - text: "A field that isn't `Copy`"
    why: "`ParseColorError` doesn't need to be `Copy`. `io::Error::new` takes `Into<Box<dyn Error + Send + Sync>>`: it needs `Error`, `Send`, `Sync` and `'static`."
  - text: "Removing its `#[derive(Debug)]`, and nothing else"
    why: "It would stop it, but because `Error` needs `Debug`, so the `impl Error` itself would fail to compile first. The question is about what the `Error` impl doesn't check: `Send` and `Sync`."
explain: "The guidelines: \"Send and Sync are also important for being able to package a custom error into an IO error using std::io::Error::new\". The same bounds let an error leave a thread through `JoinHandle::join` or travel in an `Arc`."
```

```quiz
id: send-test
question: "`tint` has `fn assert_send_sync<T: Send + Sync>() {}` and a test calling `assert_send_sync::<Palette>()`. Someone changes `Palette`'s name to `Rc<str>`. When do they find out?"
options:
  - text: "When the tests are built: the call doesn't compile, with `Rc<str>` cannot be sent between threads safely"
    correct: true
  - text: "When the test runs: it panics"
    why: "The function body is empty, and it's never reached anyway: the bound is checked at compile time, so `cargo test` fails to build the test binary."
  - text: "Never: rustc warns, and the test passes"
    why: "A missing `Send` is an error, E0277, not a warning."
explain: "`Send` and `Sync` are auto traits: a type gets them only if all its fields have them. Nothing in `Palette`'s source says so, which is why a change to one field can quietly remove them from the public API. The test makes that loud."
```

```quiz
id: serde-feature
question: "`tint` makes serde optional. What should the feature that turns the derives on be called?"
options:
  - text: "`serde`, the name Cargo gives an optional dependency's implicit feature"
    correct: true
  - text: "`serde_impls`"
    why: "The guidelines name this one as wrong: \"Do not use a different name for the cfg like \"serde_impls\" or \"serde_serialization\"\"."
  - text: "`with-serde`"
    why: "Lesson 1's rule: no placeholder words like `with-` or `use-` in a feature's name."
explain: "\"For consistency with other Serde-based libraries, the name of the Cargo cfg should be simply \"serde\".\" A caller who wants serde writes `features = [\"serde\"]` for every library that offers it."
```

```quiz
id: write-by-value
question: "`Palette::write_to<W: Write>(&self, writer: W)` takes the writer by value. A caller writes the palette to a `Vec<u8>` and then wants to read the bytes. What do they pass?"
options:
  - text: "`&mut bytes`: `&mut W` is a writer whenever `W` is, so the function borrows the vector instead of taking it"
    correct: true
  - text: "`bytes.clone()`"
    why: "It compiles, but the palette would be written into the clone, which the function then drops. `bytes` stays empty."
  - text: "Nothing works: `write_to` should take `&mut W`"
    why: "Taking `W` by value accepts strictly more: both `bytes` and `&mut bytes`. Taking `&mut W` would refuse a writer passed by value, like `io::stdout().lock()` written inline."
explain: "The standard library has `impl<W: Write + ?Sized> Write for &mut W`, and the same for `Read`. The guidelines add: \"In the documentation of such functions, briefly remind users that a mut reference can be passed.\""
```

```quiz
id: unit-error
question: "A function in `tint` can fail in only one way, with nothing to report. Why shouldn't it return `Result<Rgb, ()>`?"
options:
  - text: "`()` doesn't implement `Error` or `Display`, so `?` can't turn it into a caller's error and there's no message to print; a unit struct with `Error` and `Display` costs nothing extra"
    correct: true
  - text: "`Result<T, ()>` doesn't compile"
    why: "It compiles. The guidelines' objection is what the caller can do with it."
  - text: "`Option<Rgb>` must always be used instead"
    why: "`Option` is fine when absence isn't an error, like `HashMap::get`. For a failure, the guidelines ask for a meaningful error type, even if it's \"a unit struct\"."
explain: "\"Never use () as an error type, even where there is no useful additional information for the error to carry.\" A `struct NoColor;` with `Display` and `Error` reads well in logs and works with `?`."
```
## Practice

```task
id: palette-collect
title: Make the palette a collection
goal: |
  `~/lab/tint`'s `Rgb` now works with the rest of Rust, but `Palette` is still a list you can only `push` to and call `iter` on. The guidelines ask collections to implement `FromIterator` and `Extend` (C-COLLECT), and Rust's `for` loops need `IntoIterator`. Give `Palette`, in `src/palette.rs`:

  - `FromIterator<Rgb>`, so `.collect()` makes a palette. A collected palette has an empty name, `""`: document that on the impl.
  - `Extend<Rgb>`, so `palette.extend(colors)` adds colors at the end.
  - `IntoIterator` for `Palette`, which moves the colors out, through an iterator type named `tint::palette::IntoIter`, the third of lesson 1's `Iter`, `IterMut` and `IntoIter`.
  - `IntoIterator` for `&Palette` and `&mut Palette`, so `for c in &palette` and `for c in &mut palette` work, through the `Iter` and `IterMut` the palette already has.

  Keep `cargo clippy --all-targets` silent.
hints:
  - "`FromIterator::from_iter` takes `I: IntoIterator<Item = Rgb>`, and so does `Extend::extend`. Both can hand the colors to `Vec`, which implements the same traits: `iter.into_iter().collect()` and `self.colors.extend(iter)`."
  - "`impl IntoIterator for Palette` names two types, `type Item = Rgb;` and `type IntoIter = IntoIter;`. Make `pub struct IntoIter(std::vec::IntoIter<Rgb>);` and implement `Iterator` for it the way `Iter` is."
  - "For the borrowed forms, the impl needs a lifetime: `impl<'a> IntoIterator for &'a Palette`, with `type Item = &'a Rgb;`, `type IntoIter = Iter<'a>;`, and `fn into_iter(self) -> Iter<'a> { self.iter() }`."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 3
checks:
  - name: "`collect` makes a palette with an empty name"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn main() {
          let p: Palette = ["#ff8800", "#cc3300"].iter().map(|h| Rgb::from_hex(h).unwrap()).collect();
          println!("{:?} {}", p.name(), p.iter().count());
      }
      RS
    expect: '"" 2'
    timeout: 120
  - name: "`extend` adds colors at the end"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.extend([Rgb::from([255, 136, 0]), Rgb::from([204, 51, 0])]);
          p.extend(vec![Rgb::from([255, 215, 0])]);
          let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
          println!("{} {}", p.name(), hex.join(" "));
      }
      RS
    expect: "warm #ff8800 #cc3300 #ffd700"
    timeout: 120
  - name: "`for` loops over `&Palette` and `&mut Palette`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from([255, 136, 0]));
          for c in &mut p {
              *c = c.to_grey();
          }
          for c in &p {
              println!("{c}");
          }
      }
      RS
    expect: "#9c9c9c"
    timeout: 120
  - name: "`into_iter` moves the colors out through a `tint::palette::IntoIter`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::palette::IntoIter;
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from([255, 136, 0]));
          p.push(Rgb::from([204, 51, 0]));
          let colors: IntoIter = p.into_iter();
          let levels: Vec<[u8; 3]> = colors.map(<[u8; 3]>::from).collect();
          println!("{levels:?}");
      }
      RS
    expect: "[[255, 136, 0], [204, 51, 0]]"
    timeout: 120
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  cat >> src/palette.rs <<'RS'

  impl FromIterator<Rgb> for Palette {
      /// A palette of the colors, in order, with an empty name.
      fn from_iter<I: IntoIterator<Item = Rgb>>(iter: I) -> Palette {
          Palette {
              name: String::new(),
              colors: iter.into_iter().collect(),
          }
      }
  }

  impl Extend<Rgb> for Palette {
      /// Adds the colors at the end, in order.
      fn extend<I: IntoIterator<Item = Rgb>>(&mut self, iter: I) {
          self.colors.extend(iter);
      }
  }

  /// An iterator that moves the colors out of a palette.
  pub struct IntoIter(std::vec::IntoIter<Rgb>);

  impl Iterator for IntoIter {
      type Item = Rgb;
      fn next(&mut self) -> Option<Rgb> {
          self.0.next()
      }
  }

  impl IntoIterator for Palette {
      type Item = Rgb;
      type IntoIter = IntoIter;
      fn into_iter(self) -> IntoIter {
          IntoIter(self.colors.into_iter())
      }
  }

  impl<'a> IntoIterator for &'a Palette {
      type Item = &'a Rgb;
      type IntoIter = Iter<'a>;
      fn into_iter(self) -> Iter<'a> {
          self.iter()
      }
  }

  impl<'a> IntoIterator for &'a mut Palette {
      type Item = &'a mut Rgb;
      type IntoIter = IterMut<'a>;
      fn into_iter(self) -> IterMut<'a> {
          self.iter_mut()
      }
  }
  RS
  cargo clippy --all-targets
  cargo test -q
```

```task
id: palette-serde
title: Give the palette the common traits and serde
goal: |
  `Rgb` has every common trait that fits it, and serde behind the `serde` feature. `Palette` has only `Clone`, `Debug` and `PartialEq`. In `~/lab/tint`'s `src/palette.rs`, give it:

  - `Default`, an empty palette with an empty name, and `Eq` and `Hash`, so a `HashSet<Palette>` works.
  - `Serialize` and `Deserialize`, only when `tint`'s `serde` feature is on, the way the lesson did it for `Rgb`. A palette is written as its name and its colors: `{"name":"warm","colors":[{"r":255,"g":136,"b":0}]}`.

  Without the feature, `tint` must still build without serde, and depend on nothing.
hints:
  - "Which traits fit? `PartialOrd` and `Ord` don't: there's no natural order of palettes. `Copy` can't: a `String` and a `Vec` aren't `Copy`. The rest derive, because `String`, `Vec` and `Rgb` have them all."
  - "The line that put serde on `Rgb` is `#[cfg_attr(feature = \"serde\", derive(serde::Serialize, serde::Deserialize))]`. It goes between `#[derive(...)]` and `pub struct Palette`."
  - "Try both: `cargo test --features serde` and plain `cargo build`. A derive that isn't inside `cfg_attr` fails the second, because serde is only a dependency when the feature is on."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 3
checks:
  - name: "A palette goes to JSON and back with the `serde` feature"
    run: |
      @include shared/tint-check.sh
      tint_client serde 'serde_json = "1"' <<'RS'
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from([255, 136, 0]));
          let json = serde_json::to_string(&p).unwrap();
          let back: Palette = serde_json::from_str(&json).unwrap();
          println!("{json} {}", back == p);
      }
      RS
    expect: '{"name":"warm","colors":[{"r":255,"g":136,"b":0}]} true'
    timeout: 180
  - name: "`Default`, `Eq` and `Hash`, without the feature"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use std::collections::HashSet;

      use tint::Palette;

      fn main() {
          let palettes = [Palette::new("warm"), Palette::new("warm"), Palette::default()];
          let distinct: HashSet<Palette> = palettes.into_iter().collect();
          println!("{} palettes, default {:?}", distinct.len(), Palette::default().name());
      }
      RS
    expect: '2 palettes, default ""'
    timeout: 120
  - name: Without the feature, `tint` depends on nothing
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      deps=$(cargo tree --offline -e normal --prefix none 2>&1 | sed 1d | cut -d' ' -f1 | sort -u | tr '\n' ' ')
      echo "dependencies: ${deps:-none}"
    expect: "dependencies: none"
    timeout: 120
  - name: "`cargo clippy --all-targets --features serde` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --features serde --target-dir $T -- -D warnings 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  sed -i 's/^#\[derive(Clone, Debug, PartialEq)\]$/#[derive(Clone, Debug, Default, PartialEq, Eq, Hash)]/' src/palette.rs
  sed -i '/^pub struct Palette/i #[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]' src/palette.rs
  grep -n -B2 '^pub struct Palette' src/palette.rs
  cargo build
  cargo test -q --features serde
```
