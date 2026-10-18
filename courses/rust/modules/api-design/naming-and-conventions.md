---
id: naming-and-conventions
title: "Naming and conventions"
summary: "A name is the first part of an API a caller meets, and Rust's conventions let a caller guess most of them right. This lesson starts `tint`, a small color library that this module reworks lesson by lesson, with names that break the Rust API Guidelines, and fixes them one guideline at a time: casing, the crate's name, the `as_`, `to_` and `into_` prefixes of conversions, getters without `get_`, the `iter`, `iter_mut` and `into_iter` methods and their iterator types, a feature's name, and an error type's word order."
minutes: 35
objectives:
  - "Find the Rust API Guidelines' checklist, and explain what the guidelines are for and how firm they are"
  - "Case names as RFC 430 says: `UpperCamelCase` types with acronyms as one word, `snake_case` values, `SCREAMING_SNAKE_CASE` constants, and no `-rs` in a crate's name"
  - "Choose `as_`, `to_` or `into_` for a conversion from its cost and what it does with ownership, and put `mut` where it is in the returned type"
  - "Name getters without `get_`, and name the iterator methods `iter`, `iter_mut` and `into_iter` and their types `Iter`, `IterMut` and `IntoIter`"
  - "Name a Cargo feature without placeholder words like `with-` or `use-`, and give error types the standard library's verb-object-error word order"
  - "Let rustc's casing lints and Clippy's `upper_case_acronyms` and `wrong_self_convention` find the names that break the conventions"
sources:
  - title: "Rust API Guidelines"
    url: https://rust-lang.github.io/api-guidelines/about.html
  - title: "Rust API Guidelines: Checklist"
    url: https://rust-lang.github.io/api-guidelines/checklist.html
  - title: "Rust API Guidelines: Naming"
    url: https://rust-lang.github.io/api-guidelines/naming.html
  - title: "RFC 430: Finalizing naming conventions"
    url: https://github.com/rust-lang/rfcs/blob/master/text/0430-finalizing-naming-conventions.md
  - title: "RFC 199: Ownership variants"
    url: https://github.com/rust-lang/rfcs/blob/master/text/0199-ownership-variants.md
  - title: "Clippy lints: wrong_self_convention"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#wrong_self_convention
  - title: "Clippy lints: upper_case_acronyms"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#upper_case_acronyms
resources:
  - title: "The Rust Style Guide"
    url: https://doc.rust-lang.org/style-guide/index.html
    kind: docs
    note: "How Rust code is formatted, the rules `rustfmt` applies, with a short section on names that agrees with RFC 430."
  - title: "Elegant Library APIs in Rust"
    url: https://deterministic.space/elegant-apis-in-rust.html
    kind: article
    note: "A tour of what makes a Rust library pleasant to use, from names and conversions to builders and types that carry meaning, linked from the guidelines' own external links."
---
## The Rust API Guidelines

A library's API is the part its users write code against: its types, functions, methods, traits, features and errors. Once people depend on it, changing it breaks their code. The Rust API Guidelines are "a set of recommendations on how to design and present APIs for the Rust programming language", "authored largely by the Rust library team, based on experiences building the Rust standard library and other crates in the Rust ecosystem."

They're advice, not law: "These are only guidelines, some more firm than others. In some cases they are vague and still in development." The guidelines "should not in any way be considered a mandate that crate authors must follow, though they may find that crates that conform well to these guidelines integrate better with the existing crate ecosystem than those that do not."

The book has two parts: "the concise checklist of all individual guidelines, suitable for quick scanning during crate reviews; and topical chapters containing explanations of the guidelines in detail." Each guideline has a code, like C-CASE for casing, that reviewers use to point at it. The checklist groups them under eleven headings, and this module goes through them all, one lesson at a time:

| Lesson | Guidelines |
|---|---|
| This one | Naming |
| Interoperability | Interoperability |
| Flexibility and predictability | Predictability, Flexibility, and builders from Type safety |
| Type safety | Type safety and Macros |
| Dependability and debuggability | Dependability, Debuggability, and the Documentation chapter's Errors, Panics and Safety sections |
| Future-proofing and SemVer | Future proofing and Necessities, with Cargo's SemVer rules |

The rest of the Documentation chapter was in [[tooling]].

The lessons rework one library, `tint`, a small crate of colors and palettes. It starts here with names that break nearly every naming guideline.

## tint, named wrong

`tint` is a library crate, made with `cargo new --lib`. Its package is called `tint-rs`, and it has one feature, `with-names`:

```console runnable
$ cargo new -q --lib --name tint-rs tint
$ cd tint
$ mkdir examples
$ cat Cargo.toml
[package]
name = "tint-rs"
version = "0.1.0"
edition = "2024"

[features]
with-names = []

[dependencies]
```

`src/lib.rs` has the color type, two constants, and the error for a string that isn't a color. `pub mod palette;` makes `src/palette.rs` a public module, and `pub use palette::Palette;` lets callers write `tint_rs::Palette` as well as `tint_rs::palette::Palette`:

```console runnable
$ cat src/lib.rs
//! Tint: colors as red, green and blue levels, and named palettes of them.

pub mod palette;

pub use palette::Palette;

/// A color, as red, green and blue levels from 0 to 255.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RGB {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

/// Black: every level 0.
pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
/// White: every level 255.
pub const white: RGB = RGB {
    r: 255,
    g: 255,
    b: 255,
};

/// Why a string isn't a color.
#[derive(Debug, PartialEq)]
pub enum ColorParseError {
    /// It isn't 7 characters long, `#` and six hex digits; holds its length.
    BadLength(usize),
    /// It has a character that isn't a hex digit.
    BadDigit(char),
}

impl RGB {
    /// Parses a color written as `#rrggbb`, like `#ff8800`.
    pub fn from_hex(s: &str) -> Result<RGB, ColorParseError> {
        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);
        let digits = digits.ok_or(ColorParseError::BadLength(s.len()))?;
        if let Some(c) = digits.chars().find(|c| !c.is_ascii_hexdigit()) {
            return Err(ColorParseError::BadDigit(c));
        }
        let level = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).unwrap();
        Ok(RGB {
            r: level(0),
            g: level(2),
            b: level(4),
        })
    }

    /// The color written as `#rrggbb`.
    pub fn as_hex(&self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }

    /// How bright the color looks, from 0 to 255: its luma, from ITU-R BT.601's weights.
    pub fn get_luma(&self) -> u8 {
        let luma = 299 * u32::from(self.r) + 587 * u32::from(self.g) + 114 * u32::from(self.b);
        (luma / 1000) as u8
    }

    /// The grey that looks as bright as the color.
    pub fn into_grey(&self) -> RGB {
        let l = self.get_luma();
        RGB { r: l, g: l, b: l }
    }

    /// The color with this CSS name, like `rebeccapurple`.
    #[cfg(feature = "with-names")]
    pub fn from_name(name: &str) -> Option<RGB> {
        let hex = match name {
            "black" => "#000000",
            "orange" => "#ffa500",
            "rebeccapurple" => "#663399",
            "teal" => "#008080",
            "white" => "#ffffff",
            _ => return None,
        };
        RGB::from_hex(hex).ok()
    }
}
```

`luma` weighs green most and blue least, because that's how bright each looks to the eye: the weights 0.299, 0.587 and 0.114 are ITU-R BT.601's, here in thousandths to stay in integers. `from_name` exists only when the crate is built with the `with-names` feature: `#[cfg(feature = "with-names")]` leaves it out otherwise.

`src/palette.rs` has the palette and two iterators over its colors. They wrap the slice iterators of the `Vec` inside, so that the palette's type, not `std::slice::Iter`, is what callers see:

```console runnable
$ cat src/palette.rs
//! Palettes: named lists of colors.

use crate::RGB;

/// A named list of colors.
#[derive(Clone, Debug, PartialEq)]
pub struct Palette {
    name: String,
    colors: Vec<RGB>,
}

impl Palette {
    /// An empty palette called `name`.
    pub fn new(name: &str) -> Palette {
        Palette {
            name: name.to_string(),
            colors: Vec::new(),
        }
    }

    /// The palette's name.
    pub fn get_name(&self) -> &str {
        &self.name
    }

    /// Adds a color at the end.
    pub fn push(&mut self, color: RGB) {
        self.colors.push(color);
    }

    /// The color at `index`, if there is one.
    pub fn get(&self, index: usize) -> Option<RGB> {
        self.colors.get(index).copied()
    }

    /// The colors, in order.
    pub fn colors(&self) -> PaletteIter<'_> {
        PaletteIter(self.colors.iter())
    }

    /// The colors, in order, to change in place.
    pub fn colors_mut(&mut self) -> PaletteIterMut<'_> {
        PaletteIterMut(self.colors.iter_mut())
    }

    /// The colors as a slice, to change in place.
    pub fn slice_mut(&mut self) -> &mut [RGB] {
        &mut self.colors
    }

    /// The palette's colors, without its name.
    pub fn as_vec(self) -> Vec<RGB> {
        self.colors
    }
}

/// An iterator over a palette's colors.
pub struct PaletteIter<'a>(std::slice::Iter<'a, RGB>);

impl<'a> Iterator for PaletteIter<'a> {
    type Item = &'a RGB;
    fn next(&mut self) -> Option<&'a RGB> {
        self.0.next()
    }
}

/// An iterator over a palette's colors, to change them in place.
pub struct PaletteIterMut<'a>(std::slice::IterMut<'a, RGB>);

impl<'a> Iterator for PaletteIterMut<'a> {
    type Item = &'a mut RGB;
    fn next(&mut self) -> Option<&'a mut RGB> {
        self.0.next()
    }
}
```

A crate's `examples/` directory holds programs that use the library as a caller would. `cargo run --example show` builds the library, then `examples/show.rs` against it:

```console runnable
$ cat examples/show.rs
use tint_rs::{Palette, RGB};

fn main() {
    let mut warm = Palette::new("warm");
    for hex in ["#ff8800", "#cc3300", "#ffd700"] {
        warm.push(RGB::from_hex(hex).unwrap());
    }
    for c in warm.colors() {
        println!(
            "{} luma {:3} grey {}",
            c.as_hex(),
            c.get_luma(),
            c.into_grey().as_hex()
        );
    }
    println!("{:?}", RGB::from_hex("#ff88"));
    println!("{:?}", RGB::from_hex("#ff88zz"));
    println!("{} has {} colors", warm.get_name(), warm.colors().count());
    let colors = warm.as_vec();
    println!("the first is {:?}", colors[0]);
}
$ cargo run -q --example show
warning: constant `black` should have an upper case name
  --> src/lib.rs:16:11
   |
16 | pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
   |           ^^^^^ help: convert the identifier to upper case: `BLACK`
   |
   = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: constant `white` should have an upper case name
  --> src/lib.rs:18:11
   |
18 | pub const white: RGB = RGB {
   |           ^^^^^ help: convert the identifier to upper case: `WHITE`

#ff8800 luma 156 grey #9c9c9c
#cc3300 luma  90 grey #5a5a5a
#ffd700 luma 202 grey #cacaca
Err(BadLength(5))
Err(BadDigit('z'))
warm has 3 colors
the first is RGB { r: 255, g: 136, b: 0 }
```

The warnings come first, from the library. Then the example's output: each color with its luma and its grey, then the two errors, `#ff88` too short and `#ff88zz` with a `z`, then the palette. The example uses the library as `tint_rs`: Cargo turns the `-` of a package's name into `_` for the name used in code.

## What the tools notice

Some of the conventions are checked by the compiler. `cargo build` warns about the constants:

```console runnable
$ cargo build
warning: constant `black` should have an upper case name
  --> src/lib.rs:16:11
   |
16 | pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
   |           ^^^^^ help: convert the identifier to upper case: `BLACK`
   |
   = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: constant `white` should have an upper case name
  --> src/lib.rs:18:11
   |
18 | pub const white: RGB = RGB {
   |           ^^^^^ help: convert the identifier to upper case: `WHITE`

warning: `tint-rs` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
```

`non_upper_case_globals` is one of rustc's `nonstandard_style` lints, with `non_camel_case_types` and `non_snake_case`. They found `black` and `white`, but not `RGB`: to rustc, a name in capitals is camel case. Clippy has more lints, but `cargo clippy` adds nothing:

```console runnable
$ cargo clippy
    Checking tint-rs v0.1.0 (/home/learner/lab/tint)
warning: constant `black` should have an upper case name
  --> src/lib.rs:16:11
   |
16 | pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
   |           ^^^^^ help: convert the identifier to upper case: `BLACK`
   |
   = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: constant `white` should have an upper case name
  --> src/lib.rs:18:11
   |
18 | pub const white: RGB = RGB {
   |           ^^^^^ help: convert the identifier to upper case: `WHITE`

warning: `tint-rs` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
```

Its lint for the `as_`, `to_` and `into_` prefixes, `wrong_self_convention`, says why. `cargo clippy --explain LINT` prints a lint's documentation:

````console runnable
$ cargo clippy --explain wrong_self_convention
### What it does
Checks for methods with certain name prefixes or suffixes, and which
do not adhere to standard conventions regarding how `self` is taken.
The actual rules are:

|Prefix |Postfix     |`self` taken                   | `self` type  |
|-------|------------|-------------------------------|--------------|
|`as_`  | none       |`&self` or `&mut self`         | any          |
|`from_`| none       | none                          | any          |
|`into_`| none       |`self`                         | any          |
|`is_`  | none       |`&mut self` or `&self` or none | any          |
|`to_`  | `_mut`     |`&mut self`                    | any          |
|`to_`  | not `_mut` |`self`                         | `Copy`       |
|`to_`  | not `_mut` |`&self`                        | not `Copy`   |

Note: Clippy doesn't trigger methods with `to_` prefix in:
- Traits definition.
Clippy can not tell if a type that implements a trait is `Copy` or not.
- Traits implementation, when `&self` is taken.
The method signature is controlled by the trait and often `&self` is required for all types that implement the trait
(see e.g. the `std::string::ToString` trait).

Clippy allows `Pin<&Self>` and `Pin<&mut Self>` if `&self` and `&mut self` is required.

Please find more info here:
https://rust-lang.github.io/api-guidelines/naming.html#ad-hoc-conversions-follow-as_-to_-into_-conventions-c-conv

### Why is this bad?
Consistency breeds readability. If you follow the
conventions, your users won't be surprised that they, e.g., need to supply a
mutable reference to a `as_..` function.

### Example
```rust
impl X {
    fn as_str(self) -> &'static str {
        // ..
    }
}
```

Use instead:
```rust
impl X {
    fn as_str(&self) -> &'static str {
        // ..
    }
}
```

### Configuration for clippy::wrong_self_convention:

- `avoid-breaking-exported-api`:  Suppress lints whenever the suggested change would cause breakage for other crates.


   (default: `true`)
````

The table is the guideline's rules for `self`, which Clippy can check from a signature. At the bottom is the reason it was silent: `avoid-breaking-exported-api`, "Suppress lints whenever the suggested change would cause breakage for other crates", is `true` by default. Fixing a public method's name breaks every caller of the old name, so Clippy doesn't suggest it unless asked. `upper_case_acronyms`, the lint for `RGB`, has the same setting.

`tint` hasn't been released, so breaking callers costs nothing yet. Clippy reads its settings from a `clippy.toml` file in the project:

```console runnable
$ printf 'avoid-breaking-exported-api = false\n' > clippy.toml
$ cargo clippy
warning: constant `black` should have an upper case name
  --> src/lib.rs:16:11
   |
16 | pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
   |           ^^^^^ help: convert the identifier to upper case: `BLACK`
   |
   = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: constant `white` should have an upper case name
  --> src/lib.rs:18:11
   |
18 | pub const white: RGB = RGB {
   |           ^^^^^ help: convert the identifier to upper case: `WHITE`

warning: `tint-rs` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
$ touch src/lib.rs && cargo clippy
    Checking tint-rs v0.1.0 (/home/learner/lab/tint)
warning: methods called `as_*` usually take `self` by reference or `self` by mutable reference
  --> src/palette.rs:52:19
   |
52 |     pub fn as_vec(self) -> Vec<RGB> {
   |                   ^^^^
   |
   = help: consider choosing a less ambiguous name
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#wrong_self_convention
   = note: `#[warn(clippy::wrong_self_convention)]` on by default

warning: name `RGB` contains a capitalized acronym
 --> src/lib.rs:9:12
  |
9 | pub struct RGB {
  |            ^^^ help: consider making the acronym lowercase, except the initial letter: `Rgb`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#upper_case_acronyms
  = note: `#[warn(clippy::upper_case_acronyms)]` on by default

warning: methods called `into_*` usually take `self` by value
  --> src/lib.rs:61:22
   |
61 |     pub fn into_grey(&self) -> RGB {
   |                      ^^^^^
   |
   = help: consider choosing a less ambiguous name
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#wrong_self_convention

warning: constant `black` should have an upper case name
  --> src/lib.rs:16:11
   |
16 | pub const black: RGB = RGB { r: 0, g: 0, b: 0 };
   |           ^^^^^ help: convert the identifier to upper case: `BLACK`
   |
   = note: `#[warn(non_upper_case_globals)]` (part of `#[warn(nonstandard_style)]`) on by default

warning: constant `white` should have an upper case name
  --> src/lib.rs:18:11
   |
18 | pub const white: RGB = RGB {
   |           ^^^^^ help: convert the identifier to upper case: `WHITE`

warning: `tint-rs` (lib) generated 5 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

The first run printed nothing new, and `Finished` in 0.00s: Cargo didn't know the configuration had changed, and kept its results from the last run. Touching a source file makes Clippy check the crate again, and now it finds three names: `as_vec` takes `self` but is called `as_`, `into_grey` is called `into_` but borrows, and `RGB` is an acronym in capitals. `clippy.toml` stays in the project, so later runs keep checking.

The rest of the conventions are about meaning, not spelling, and no lint can check them. The guidelines' Naming chapter has seven, and the rest of the lesson applies them to `tint`.

## Casing

C-CASE: "Basic Rust naming conventions are described in RFC 430." "In general, Rust tends to use UpperCamelCase for \"type-level\" constructs (types and traits) and snake_case for \"value-level\" constructs." In full:

| Item | Convention |
|---|---|
| Crates | unclear |
| Modules | `snake_case` |
| Types, traits, enum variants | `UpperCamelCase` |
| Functions, methods, macros, local variables | `snake_case` |
| General constructors | `new` or `with_more_details` |
| Conversion constructors | `from_some_other_type` |
| Statics and constants | `SCREAMING_SNAKE_CASE` |
| Type parameters | concise `UpperCamelCase`, usually single uppercase letter: `T` |
| Lifetimes | short lowercase, usually a single letter: `'a`, `'de`, `'src` |
| Features | unclear but see C-FEATURE |

Two finer points. "In UpperCamelCase, acronyms and contractions of compound words count as one word: use Uuid rather than UUID, Usize rather than USize or Stdin rather than StdIn. In snake_case, acronyms and contractions are lower-cased: is_xid_start." And "In snake_case or SCREAMING_SNAKE_CASE, a \"word\" should never consist of a single letter unless it is the last \"word\". So, we have btree_map rather than b_tree_map, but PI_2 rather than PI2."

Crate names are "unclear", except for one rule: "Crate names should not use -rs or -rust as a suffix or prefix. Every crate is Rust! It serves no purpose to remind users of this constantly."

So `tint-rs` becomes `tint`, `RGB` becomes `Rgb`, and the constants are capitalized. `\bRGB\b` matches `RGB` as a whole word only, so `sed` doesn't touch a longer name that contains it:

```console runnable
$ sed -i 's/^name = "tint-rs"/name = "tint"/' Cargo.toml
$ sed -i 's/tint_rs::/tint::/' examples/show.rs
$ sed -i 's/\bRGB\b/Rgb/g' src/*.rs examples/*.rs
$ sed -i 's/pub const black/pub const BLACK/; s/pub const white/pub const WHITE/' src/lib.rs
$ grep -n -E 'name =|^pub (struct|const)' Cargo.toml src/lib.rs
Cargo.toml:2:name = "tint"
src/lib.rs:9:pub struct Rgb {
src/lib.rs:16:pub const BLACK: Rgb = Rgb { r: 0, g: 0, b: 0 };
src/lib.rs:18:pub const WHITE: Rgb = Rgb {
```

## Conversions: as_, to_ and into_

C-CONV: "Conversions should be provided as methods, with names prefixed as follows":

| Prefix | Cost | Ownership |
|---|---|---|
| `as_` | Free | borrowed -> borrowed |
| `to_` | Expensive | borrowed -> borrowed, borrowed -> owned (non-Copy types), owned -> owned (Copy types) |
| `into_` | Variable | owned -> owned (non-Copy types) |

The guidelines give examples from the standard library:

- "`str::as_bytes()` gives a view of a str as a slice of UTF-8 bytes, which is free."
- "`Path::to_str` performs an expensive UTF-8 check on the bytes of an operating system path. The input and output are both borrowed. It would not be correct to call this `as_str` because this method has nontrivial cost at runtime."
- "`str::to_lowercase()` produces the Unicode-correct lowercase equivalent of a str, which involves iterating through characters of the string and may require memory allocation."
- "`f64::to_radians()` converts a floating point quantity from degrees to radians. The input is f64. Passing a reference &f64 is not warranted because f64 is cheap to copy. Calling the function into_radians would be misleading because the input is not consumed."
- "`String::into_bytes()` extracts the underlying Vec<u8> of a String, which is free."
- "`BufWriter::into_inner()` takes ownership of a buffered writer and extracts out the underlying writer, which requires a potentially expensive flush of any buffered data."

The prefix tells a caller what a call costs and what happens to the value. `as_` is a free view, `to_` does work, and `into_` uses the value up, whatever it costs. "Conversions prefixed as_ and into_ typically decrease abstraction, either exposing a view into the underlying representation (as) or deconstructing data into its underlying representation (into). Conversions prefixed to_, on the other hand, typically stay at the same level of abstraction but do some work to change from one representation to another."

Two more rules. A type that wraps one value gives it back with `into_inner()`, like `BufReader` and `AtomicBool`. And `mut` goes where it is in the returned type: `Vec::as_mut_slice` "returns a mut slice; it does what it says. This name is preferred over as_slice_mut."

`tint`'s color has three conversions to fix:

- `as_hex(&self) -> String` allocates and formats a new string: `to_hex`. `Rgb` is `Copy`, three bytes, so it takes `self`, like `f64::to_radians`. That's Clippy's rule for `to_` on a `Copy` type.
- `into_grey(&self)` doesn't consume the color, and `Rgb` is `Copy` anyway: `to_grey(self)`.
- `get_luma` isn't a conversion but a getter, and getters don't start with `get_`: `luma`.

```console runnable
$ sed -i 's/fn as_hex(&self)/fn to_hex(self)/; s/fn into_grey(&self)/fn to_grey(self)/' src/lib.rs
$ sed -i 's/get_luma/luma/g' src/lib.rs
$ sed -i 's/as_hex()/to_hex()/g; s/into_grey()/to_grey()/; s/get_luma()/luma()/' examples/show.rs
$ grep -n 'pub fn' src/lib.rs
35:    pub fn from_hex(s: &str) -> Result<Rgb, ColorParseError> {
50:    pub fn to_hex(self) -> String {
55:    pub fn luma(&self) -> u8 {
61:    pub fn to_grey(self) -> Rgb {
68:    pub fn from_name(name: &str) -> Option<Rgb> {
```

## Getters

C-GETTER: "With a few exceptions, the get_ prefix is not used for getters in Rust code." The getter for a field `first` is `first(&self) -> &First`, and the mutable one `first_mut`, "Not get_first_mut, get_mut_first, or mut_first."

The exception: "The get naming is used only when there is a single and obvious thing that could reasonably be gotten by a getter. For example Cell::get accesses the content of a Cell." Lookups that check a key or an index use `get` too, with `unsafe` `_unchecked` variants that skip the check:

```rust
fn get(&self, index: K) -> Option<&V>;
fn get_mut(&mut self, index: K) -> Option<&mut V>;
unsafe fn get_unchecked(&self, index: K) -> &V;
unsafe fn get_unchecked_mut(&mut self, index: K) -> &mut V;
```

So `Palette::get(index)` keeps its name, and `get_name` should be `name`. A getter and a conversion can look alike: "TempDir::path can be understood as a getter for the filesystem path of the temporary directory, while TempDir::into_path is a conversion that transfers responsibility for deleting the temporary directory to the caller."

## Iterators

C-ITER, from RFC 199: for a collection of `U`,

```rust
fn iter(&self) -> Iter             // Iter implements Iterator<Item = &U>
fn iter_mut(&mut self) -> IterMut  // IterMut implements Iterator<Item = &mut U>
fn into_iter(self) -> IntoIter     // IntoIter implements Iterator<Item = U>
```

It applies to "data structures that are conceptually homogeneous collections". A `str` isn't one: it gives `bytes` and `chars` instead of an `iter`. C-ITER-TY names the types after the methods: "A method called into_iter() should return a type called IntoIter and similarly for all other methods that return iterators." The names are short because a module goes in front: `std::vec::IntoIter`, `std::slice::Iter`, and in `tint`, `tint::palette::Iter`.

`Palette`'s `colors` and `colors_mut`, and their types `PaletteIter` and `PaletteIterMut`, are the practice task at the end of this lesson. `into_iter` usually comes from the `IntoIterator` trait, which the next lesson implements.

## The error's word order

C-WORD-ORDER lists errors from the standard library: `JoinPathsError`, `ParseBoolError`, `ParseCharError`, `ParseFloatError`, `ParseIntError`, `RecvTimeoutError`, `StripPrefixError`. "All of these use verb-object-error word order." The order itself doesn't matter much: "pay attention to consistency within the crate and consistency with similar functionality in the standard library." `ColorParseError` becomes `ParseColorError`:

```console runnable
$ sed -i 's/ColorParseError/ParseColorError/g' src/lib.rs
$ grep -n 'ParseColorError {' src/lib.rs
26:pub enum ParseColorError {
```

## The feature's name

C-FEATURE: "Do not include words in the name of a Cargo feature that convey zero meaning, as in use-abc or with-abc. Name the feature abc directly." Cargo names the implicit feature of an optional dependency after the dependency, `serde`, not `use-serde`, and features you declare should read the same. It's most common with the standard library: a crate that can work without it has a default feature called `std`, never `use-std`, and never a `no-std` feature, because "Cargo requires that features are additive so a feature named negatively like no-abc is practically never correct."

`with-names` becomes `names`, in `Cargo.toml` and in the `cfg`. `examples/names.rs` tries the function it gates:

```console runnable
$ sed -i 's/^with-names = \[\]/names = []/' Cargo.toml
$ sed -i 's/feature = "with-names"/feature = "names"/' src/lib.rs
$ sed -n '/features/,/^names/p' Cargo.toml
[features]
names = []
$ grep -n -B1 'fn from_name' src/lib.rs
67-    #[cfg(feature = "names")]
68:    pub fn from_name(name: &str) -> Option<Rgb> {
$ cat examples/names.rs
fn main() {
    println!("{:?}", tint::Rgb::from_name("rebeccapurple"));
}
$ cargo run -q --example names
error[E0599]: no associated function or constant named `from_name` found for struct `Rgb` in the current scope
  --> examples/names.rs:2:33
   |
 2 |     println!("{:?}", tint::Rgb::from_name("rebeccapurple"));
   |                                 ^^^^^^^^^ associated function or constant not found in `Rgb`
   |
note: if you're trying to build a new `Rgb`, consider using `Rgb::from_hex` which returns `Result<Rgb, ParseColorError>`
  --> src/lib.rs:35:5
   |
35 |     pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0599`.
error: could not compile `tint` (example "names") due to 1 previous error
```

Without the feature, `from_name` isn't in the crate at all, and rustc can only point at another constructor. With it:

```console runnable
$ cargo run -q --example names --features names
Some(Rgb { r: 102, g: 51, b: 153 })
$ cargo run -q --example names --features with-names
error: the package 'tint' does not contain this feature: with-names
```

The old name is gone, and anyone who turned it on gets an error: renaming a feature breaks callers like renaming a function does.

An example that needs a feature says so in `Cargo.toml`, with `required-features`. Cargo then skips it in a build without the feature, instead of failing, and running it names the feature:

```console runnable
$ printf '\n[[example]]\nname = "names"\nrequired-features = ["names"]\n' >> Cargo.toml
$ cat Cargo.toml
[package]
name = "tint"
version = "0.1.0"
edition = "2024"

[features]
names = []

[dependencies]

[[example]]
name = "names"
required-features = ["names"]
$ cargo run -q --example names
error: target `names` in package `tint` requires the features: `names`
Consider enabling them by passing, e.g., `--features="names"`
```

## Checking again

`--all-targets` checks the examples and tests as well as the library:

```console runnable
$ cargo clippy --all-targets
    Checking tint v0.1.0 (/home/learner/lab/tint)
warning: methods called `as_*` usually take `self` by reference or `self` by mutable reference
  --> src/palette.rs:52:19
   |
52 |     pub fn as_vec(self) -> Vec<Rgb> {
   |                   ^^^^
   |
   = help: consider choosing a less ambiguous name
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#wrong_self_convention
   = note: `#[warn(clippy::wrong_self_convention)]` on by default

warning: `tint` (lib test) generated 1 warning
warning: `tint` (lib) generated 1 warning (1 duplicate)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
```

One warning is left, `as_vec` in the palette, with the rest of the palette's names. The example runs as before, and `Debug` now prints `Rgb`:

```console runnable
$ cargo run -q --example show
#ff8800 luma 156 grey #9c9c9c
#cc3300 luma  90 grey #5a5a5a
#ffd700 luma 202 grey #cacaca
Err(BadLength(5))
Err(BadDigit('z'))
warm has 3 colors
the first is Rgb { r: 255, g: 136, b: 0 }
```

## Every rename breaks a caller

Every name changed in this lesson was public, and every change breaks code that used the old name. Cargo's SemVer rules list it first: "Major: renaming/moving/removing any public items". After a release, each rename would need a new major version, or `0.2.0` while the version starts with `0.`, and callers would have to change their code to upgrade. That's why Clippy keeps these lints off for public items by default.

`tint` is at `0.1.0` and unreleased, so this is the cheap time to fix names. The last lesson of this module comes back to it, with the SemVer rules and `cargo-semver-checks`, which compares two versions of a crate's API and reports the changes that break callers.

## Summary

- The Rust API Guidelines are recommendations from the library team, not rules. Their checklist names each guideline with a code like C-CASE, for reviews.
- C-CASE: `UpperCamelCase` for types, traits and variants, with acronyms as one word (`Rgb`, `Uuid`); `snake_case` for values and functions; `SCREAMING_SNAKE_CASE` for constants and statics. No `-rs` or `-rust` in a crate's name.
- C-CONV: `as_` is a free view, `to_` does work, borrowed or on a `Copy` value, and `into_` consumes `self`. `mut` goes where it is in the type: `as_mut_slice`.
- C-GETTER: getters have no `get_`: `name`, `name_mut`. `get` is for a single obvious thing, or a lookup by key or index.
- C-ITER and C-ITER-TY: `iter`, `iter_mut` and `into_iter`, returning `Iter`, `IterMut` and `IntoIter` from the collection's module.
- C-FEATURE: name a feature after what it adds, `std` or `names`, never `use-` or `with-`, and never a `no-` feature. C-WORD-ORDER: `ParseColorError`, like `ParseIntError`.
- rustc warns about casing. Clippy's `wrong_self_convention` and `upper_case_acronyms` check conversions and acronyms, on public items only with `avoid-breaking-exported-api = false` in `clippy.toml`.

## Check yourself

```quiz
id: conv-prefix
question: "`Rgb::as_hex(&self) -> String` formats a color as `#rrggbb`. Clippy's `wrong_self_convention` says nothing about it. Why does the lesson rename it `to_hex` anyway?"
options:
  - text: "`as_` promises a free view of the same data; `as_hex` builds a new `String`, which costs an allocation and formatting, so it's an expensive borrowed-to-owned conversion: `to_`"
    correct: true
  - text: "`as_` methods must take `self` by value"
    why: "That's backwards: `as_` takes `&self` or `&mut self`, which `as_hex` does. That's why Clippy, which checks only the receiver, is happy with it."
  - text: "Methods that return `String` must be called `to_string`"
    why: "`to_string` comes from `Display` through `ToString`. Any expensive conversion that borrows takes `to_`, whatever it returns: `to_lowercase`, `to_vec`, `to_hex`."
explain: "The prefix tells the caller the cost and the ownership: `as_` free, borrowed to borrowed; `to_` expensive, borrowed to borrowed or owned; `into_` consumes `self`. Clippy can check the receiver, but only a person knows that `as_hex` allocates."
```

```quiz
id: copy-to
question: "`Rgb` is `Copy`. Which signature follows the conventions for a method that returns the grey that looks as bright as the color?"
options:
  - text: "`fn to_grey(self) -> Rgb`"
    correct: true
  - text: "`fn into_grey(self) -> Rgb`"
    why: "`into_` says the value is used up, but a `Copy` value never is: the caller still has its color. The guidelines' example is `f64::to_radians(self)`: `into_radians` \"would be misleading because the input is not consumed\"."
  - text: "`fn as_grey(&self) -> Rgb`"
    why: "`as_` is for a free view of the same data, borrowed to borrowed. The grey is a new color, computed from the levels."
  - text: "`fn get_grey(&self) -> Rgb`"
    why: "It's a conversion, not a getter, and Rust's getters don't use `get_` anyway."
explain: "For `Copy` types, owned to owned is `to_`. Taking `self` instead of `&self` is the cheaper choice for a small `Copy` type, and Clippy's `wrong_self_convention` asks for it: on a `Copy` type, a `to_` method takes `self`."
```

```quiz
id: into-inner
question: "`BufWriter::into_inner` returns the writer inside, and flushes the buffer first, which can be slow and can fail. Why is it still `into_`?"
options:
  - text: "`into_` is about ownership, not cost: it consumes the `BufWriter`, and its cost is \"variable\" in the guidelines' table"
    correct: true
  - text: "Because flushing is free"
    why: "The guidelines say the opposite: it \"requires a potentially expensive flush of any buffered data\"."
  - text: "Because it's a getter for the field called `inner`"
    why: "A getter borrows. `into_inner` takes `self`: after it, the `BufWriter` is gone."
explain: "`as_` is free and `to_` is expensive, but `into_` ranges from free, like `String::into_bytes`, to expensive, like `BufWriter::into_inner`. What every `into_` has in common is that it consumes `self`."
```

```quiz
id: getter-get
question: "Which method names follow the getter convention? Choose every one that does."
options:
  - text: "`fn name(&self) -> &str` on `Palette`"
    correct: true
  - text: "`fn get(&self, index: usize) -> Option<Rgb>` on `Palette`"
    correct: true
  - text: "`fn get_name(&self) -> &str` on `Palette`"
    why: "\"With a few exceptions, the `get_` prefix is not used for getters in Rust code.\""
  - text: "`fn mut_name(&mut self) -> &mut String` on `Palette`"
    why: "The mutable getter puts `_mut` last: `name_mut`. The guidelines' example for a field `first` says \"Not get_first_mut, get_mut_first, or mut_first\"."
explain: "A getter is named after what it gets: `name`, `name_mut`. Plain `get` is kept for a single and obvious thing to get, like `Cell::get` or a lookup by index or key, with `get_mut` and `unsafe` `get_unchecked` beside it."
```

```quiz
id: iter-types
question: "A collection's `iter_mut` method returns an iterator. What should the iterator's type be called?"
options:
  - text: "`IterMut`, usually reached through its module, like `std::slice::IterMut`"
    correct: true
  - text: "`MutIter`"
    why: "C-ITER-TY: the type matches the method that produces it, word for word: `iter_mut` gives `IterMut`."
  - text: "Anything, as long as it implements `Iterator`"
    why: "The compiler doesn't mind, but the guidelines do: a caller who sees `IterMut` in a signature knows where it came from and what it yields."
explain: "`iter` gives `Iter`, `iter_mut` gives `IterMut`, `into_iter` gives `IntoIter`, and other methods name theirs the same way: `BTreeMap::keys` gives `Keys`. A module in front, `vec::IntoIter` or `palette::Iter`, keeps the short names apart."
```

```quiz
id: feature-name
question: "A crate makes its dependency on the standard library optional, with a feature that's on by default. What should the feature be called?"
options:
  - text: "`std`"
    correct: true
  - text: "`use-std`"
    why: "\"Do not call the feature use-std or with-std or any creative name that is not std.\""
  - text: "`no-std`, off by default"
    why: "Features are additive: turning one on may only add things. A `no-std` feature would take `std` away, and \"a feature named negatively like no-abc is practically never correct\"."
explain: "Cargo names the implicit feature of an optional dependency after the dependency: `serde`, not `with-serde`. Explicit features are named the same way, after what they add."
```

```quiz
id: word-order
question: "A crate parses network addresses, and needs an error type for an address that fails to parse. Following the standard library, what's it called?"
options:
  - text: "`ParseAddrError`"
    correct: true
  - text: "`AddrParseError`"
    why: "The standard library itself has `std::net::AddrParseError`, an old exception. Its other parse errors, `ParseIntError`, `ParseFloatError`, `ParseBoolError`, put the verb first, and the guidelines pick that order."
  - text: "`AddressError`"
    why: "It loses the verb: an address error could come from parsing, connecting or resolving."
explain: "C-WORD-ORDER: verb, object, `Error`. The order matters less than being the same everywhere in a crate, and the same as the standard library's for the same kind of thing."
```

```quiz
id: casing
question: "Which names follow RFC 430's casing? Choose every one that does."
options:
  - text: "A type called `Uuid`"
    correct: true
  - text: "A constant called `MAX_LEVEL`"
    correct: true
  - text: "A type called `RGB`"
    why: "In `UpperCamelCase`, an acronym counts as one word: `Rgb`, like `Uuid` and `Stdin`. Clippy's `upper_case_acronyms` flags `RGB`."
  - text: "A crate called `tint-rs`"
    why: "\"Crate names should not use -rs or -rust as a suffix or prefix. Every crate is Rust!\""
explain: "Types and traits are `UpperCamelCase`, values `snake_case`, constants and statics `SCREAMING_SNAKE_CASE`. rustc's lints warn about most of it, but to rustc `RGB` is camel case. Only Clippy's `upper_case_acronyms` points it out."
```

```quiz
id: exported-api
question: "`tint` had a public type `RGB` and a public method `into_grey(&self)`, but `cargo clippy` warned about neither. Why?"
options:
  - text: "`avoid-breaking-exported-api` is `true` by default: Clippy doesn't suggest renaming public items, since that breaks the crate's callers"
    correct: true
  - text: "`upper_case_acronyms` and `wrong_self_convention` are pedantic lints, off by default"
    why: "Both are on by default, as `#[warn(clippy::wrong_self_convention)]` on by default in the output shows. They skipped the public items, and found them once `clippy.toml` turned the setting off."
  - text: "Clippy only checks code that's used, and nothing called them"
    why: "`examples/show.rs` called `into_grey`. Lints look at definitions, used or not."
explain: "With `avoid-breaking-exported-api = false` in `clippy.toml`, the same lints flagged `RGB`, `into_grey` and `as_vec`. Turn it off while a crate is unreleased, or when you're ready for a major version."
```

## Practice

```task
id: palette-names
title: Name the palette's methods
goal: |
  The lesson renamed everything in `~/lab/tint`'s `src/lib.rs`. `src/palette.rs` still has the names it started with: `get_name`, `colors`, `colors_mut`, `slice_mut`, `as_vec`, and the iterator types `PaletteIter` and `PaletteIterMut`. Rename them as the guidelines say, so that a caller writes:

  - `palette.name()` for the palette's name. `get(index)` stays: it's one of the exceptions.
  - `palette.iter()` and `palette.iter_mut()` for its colors, returning types named `Iter` and `IterMut`, as `tint::palette::Iter` and `tint::palette::IterMut`.
  - `palette.as_mut_slice()` for a mutable slice of its colors.
  - `palette.into_vec()` for its colors as a `Vec<Rgb>`, consuming the palette without copying them.

  `tint` hasn't been released, so nobody depends on the old names: don't keep them. Update `examples/show.rs` too, so that `cargo clippy --all-targets` has nothing to say.
hints:
  - "`grep -n -E 'pub (fn|struct)' src/palette.rs` lists what to rename. One `sed -i` with a `s/.../.../` for each name does the methods; rename `PaletteIterMut` before `PaletteIter`, or `s/PaletteIter/Iter/g` turns it into `IterMut` anyway."
  - "`as_vec` takes `self`, so it consumes the palette and gives back the `Vec` it owned, for free: that's `into_`. `slice_mut` gives `&mut [Rgb]`: `as_`, with `mut` where it is in the type, `as_mut_slice`, like `Vec::as_mut_slice`."
  - "`examples/show.rs` calls `colors`, `get_name` and `as_vec`. `cargo build --all-targets` lists each call it can't find."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 1
checks:
  - name: "`name` gives the palette's name"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from_hex("#ff8800").unwrap());
          println!("{} {:?}", p.name(), p.get(0).map(|c| c.to_hex()));
      }
      RS
    expect: 'warm Some("#ff8800")'
    timeout: 120
  - name: "`iter` returns a `tint::palette::Iter`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::palette::Iter;
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          for hex in ["#ff8800", "#cc3300"] {
              p.push(Rgb::from_hex(hex).unwrap());
          }
          let colors: Iter<'_> = p.iter();
          let hex: Vec<String> = colors.map(|c| c.to_hex()).collect();
          println!("{}", hex.join(" "));
      }
      RS
    expect: "#ff8800 #cc3300"
    timeout: 120
  - name: "`iter_mut` returns a `tint::palette::IterMut`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::palette::IterMut;
      use tint::{Palette, Rgb};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from_hex("#ff8800").unwrap());
          let colors: IterMut<'_> = p.iter_mut();
          for c in colors {
              *c = c.to_grey();
          }
          println!("{}", p.get(0).unwrap().to_hex());
      }
      RS
    expect: "#9c9c9c"
    timeout: 120
  - name: "`as_mut_slice` and `into_vec`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb, WHITE};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(Rgb::from_hex("#ff8800").unwrap());
          let slice: &mut [Rgb] = p.as_mut_slice();
          slice[0] = WHITE;
          let colors: Vec<Rgb> = p.into_vec();
          println!("{}", colors[0].to_hex());
      }
      RS
    expect: "#ffffff"
    timeout: 120
  - name: The old names are gone
    run: |
      cd /home/learner/lab/tint 2>/dev/null || { echo "there is no ~/lab/tint"; exit 0; }
      old=$(grep -o -h -w -E 'fn (get_name|colors|colors_mut|slice_mut|as_vec)|PaletteIter|PaletteIterMut' src/*.rs | sed 's/^fn //' | sort -u | tr '\n' ' ')
      echo "old names: ${old:-none}"
    expect: "old names: none"
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  grep -n -E 'pub (fn|struct)' src/palette.rs
  sed -i 's/fn get_name/fn name/; s/fn colors(/fn iter(/; s/fn colors_mut(/fn iter_mut(/; s/fn slice_mut/fn as_mut_slice/; s/fn as_vec/fn into_vec/; s/PaletteIterMut/IterMut/g; s/PaletteIter/Iter/g' src/palette.rs
  sed -i 's/\.colors()/.iter()/g; s/get_name()/name()/; s/as_vec()/into_vec()/' examples/show.rs
  cargo clippy --all-targets
  cargo run -q --example show
```
