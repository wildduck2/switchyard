---
id: type-safety
title: "Type safety"
summary: "A type can say what a value means, and the compiler then checks every use of it. This lesson gives `tint` a `Luma` newtype that a level of red can't be passed as, enums in place of `bool` arguments, a set of channels as bitflags, and a GIMP palette writer whose header can't be skipped, because the typestate pattern makes writing a color first a compile error. It also covers the guidelines for crates that export macros."
minutes: 45
objectives:
  - "Wrap a primitive in a newtype so values with different meanings can't be mixed up, and give it only the traits that make sense"
  - "Replace `bool` and `Option` arguments with enums whose variants say what each choice means"
  - "Represent a set of flags with the bitflags crate, and use `contains`, `|`, `all`, `empty` and `bits`"
  - "Encode a multi-step protocol's states as type parameters with `PhantomData`, so out-of-order calls don't compile"
  - "Read compiler errors that come from a typestate API: a method found only for another state, and a state used after it was moved"
  - "Write declarative macros whose input looks like their output, that accept attributes and visibility, and that work in any scope"
sources:
  - title: "Rust API Guidelines: Type safety"
    url: https://rust-lang.github.io/api-guidelines/type-safety.html
  - title: "Rust API Guidelines: Macros"
    url: https://rust-lang.github.io/api-guidelines/macros.html
  - title: "bitflags"
    url: https://docs.rs/bitflags/latest/bitflags/
  - title: "std::marker::PhantomData"
    url: https://doc.rust-lang.org/std/marker/struct.PhantomData.html
resources:
  - title: "The Typestate Pattern in Rust"
    url: https://cliffle.com/blog/rust-typestate/
    kind: article
    note: "Cliff Biffle's walk through typestates: states as types, transitions as methods that consume `self`, and the variations with generics and traits."
  - title: "bitflags: an example generated type"
    url: https://docs.rs/bitflags/latest/bitflags/example_generated/index.html
    kind: docs
    note: "What `bitflags!` generates, documented as a real type: every method a flags type has, from `contains`, `insert` and `set` to `from_bits_truncate` and `from_bits_retain`, and the operator impls."
---
## What type safety asks for

The compiler checks types, not meanings. A `u8` that holds a level of red and a `u8` that holds a brightness are the same type, so a function that wants one accepts the other, and nothing complains until the output is wrong. The guidelines' type safety chapter is about giving values with different meanings different types, so the compiler checks the meaning too. The macros chapter is short, and it's about crates that export macros, like the `bitflags!` this lesson uses:

| Code | Guideline | In this lesson |
|---|---|---|
| C-NEWTYPE | Newtypes provide static distinctions | `Luma` |
| C-CUSTOM-TYPE | Arguments convey meaning through types, not `bool` or `Option` | `SortKey` and `Order` |
| C-BITFLAG | Types for a set of flags are `bitflags`, not enums | `Channels` |
| C-BUILDER | Builders enable construction of complex values | `Gradient`, in lesson 3 |
| C-EVOCATIVE | Input syntax is evocative of the output | `bitflags!` |
| C-MACRO-ATTR | Item macros compose well with attributes | the derive inside `bitflags!` |
| C-ANYWHERE | Item macros work anywhere that items are allowed | a macro that fails inside a function |
| C-MACRO-VIS | Item macros support visibility specifiers | `pub struct Channels` |
| C-MACRO-TY | Type fragments are flexible | a macro that fails on a relative path |

The last section goes past the guidelines to the typestate pattern, which uses the type system to order the steps of an API: a GIMP palette writer that can't write a color before its header.

The lesson starts from `tint 6`: lesson 3's end, with the practice's `AsRef`, `nearest` and `split_at_luma` on `Palette`.

## A brightness is not a level

Lesson 3's practice added `split_at_luma`, which splits a palette at a brightness. `Rgb::luma` measures brightness, and both are `u8`s. `examples/threshold.rs` wants the colors darker than orange, and passes orange's red level by mistake:

```console runnable
$ grep -n -A3 'pub fn luma' src/lib.rs
62:    pub fn luma(&self) -> u8 {
63-        let luma = 299 * u32::from(self.r) + 587 * u32::from(self.g) + 114 * u32::from(self.b);
64-        (luma / 1000) as u8
65-    }
$ grep -n 'pub fn split_at_luma' src/palette.rs
200:    pub fn split_at_luma(&self, threshold: u8) -> (Palette, Palette) {
$ cat examples/threshold.rs
use tint::{Palette, Rgb};

fn show(p: &Palette) -> String {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    format!("[{}]", hex.join(" "))
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let orange = Rgb::from([255, 136, 0]);
    let (dark, light) = warm.split_at_luma(orange.r);
    println!(
        "darker than orange: {}, the rest: {}",
        show(&dark),
        show(&light)
    );
}
$ cargo run -q --example threshold
darker than orange: [#ff8800 #cc3300 #ffd700], the rest: []
```

It compiles, because `orange.r` is a `u8` and so is `threshold`. Orange's red is 255, and every color's luma is below 255, so every color counts as darker than orange, itself included. Nothing in the types says that a luma and a level are different things.

C-NEWTYPE: "Newtypes can statically distinguish between different interpretations of an underlying type." Its example is distances: with `Miles` and `Kilometers` as separate types, a function that takes `Miles` "cannot accidentally be called with a Kilometers value." Here the newtype is `Luma`, a struct with one `u8` field. It goes in `src/lib.rs`, `luma` returns it, `to_grey` takes the number out of it with a pattern, and `split_at_luma` takes one. Then the build, with `--keep-going`, which builds every target even after one fails, so all the errors show at once:

```console runnable
$ sed -i 's/pub fn split_at_luma(&self, threshold: u8)/pub fn split_at_luma(\&self, threshold: Luma)/; s/^use crate::Rgb;$/use crate::{Luma, Rgb};/' src/palette.rs
$ sed -n '/^\/\/\/ How bright a color looks/,/^pub struct Luma/p' src/lib.rs
/// How bright a color looks, from 0 to 255, as [`Rgb::luma`] measures it: a brightness, not a level
/// of red, green or blue.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Luma(pub u8);
$ grep -n -A3 'pub fn luma' src/lib.rs
67:    pub fn luma(&self) -> Luma {
68-        let luma = 299 * u32::from(self.r) + 587 * u32::from(self.g) + 114 * u32::from(self.b);
69-        Luma((luma / 1000) as u8)
70-    }
$ grep -n -A1 'let Luma(l)' src/lib.rs
74:        let Luma(l) = self.luma();
75-        Rgb { r: l, g: l, b: l }
$ grep -n -E '^use crate|pub fn split_at_luma' src/palette.rs
5:use crate::{Luma, Rgb};
200:    pub fn split_at_luma(&self, threshold: Luma) -> (Palette, Palette) {
$ cargo build -q --all-targets --keep-going
error[E0308]: mismatched types
   --> examples/threshold.rs:14:44
    |
 14 |     let (dark, light) = warm.split_at_luma(orange.r);
    |                              ------------- ^^^^^^^^ expected `Luma`, found `u8`
    |                              |
    |                              arguments to this method are incorrect
    |
note: method defined here
   --> src/palette.rs:200:12
    |
200 |     pub fn split_at_luma(&self, threshold: Luma) -> (Palette, Palette) {
    |            ^^^^^^^^^^^^^
help: try wrapping the expression in `tint::Luma`
    |
 14 |     let (dark, light) = warm.split_at_luma(tint::Luma(orange.r));
    |                                            +++++++++++        +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `tint` (example "threshold") due to 1 previous error
error[E0308]: mismatched types
  --> examples/average.rs:18:56
   |
18 |         show(average(warm.iter().filter(|c| c.luma() > 100)))
   |                                             --------   ^^^ expected `Luma`, found integer
   |                                             |
   |                                             expected because this is `Luma`
   |
help: try wrapping the expression in `tint::Luma`
   |
18 |         show(average(warm.iter().filter(|c| c.luma() > tint::Luma(100))))
   |                                                        +++++++++++   +

error: could not compile `tint` (example "average") due to 1 previous error
error[E0277]: `Luma` doesn't implement `std::fmt::Display`
  --> examples/show.rs:12:13
   |
10 |             "{} luma {:3} grey {}",
   |                      ---- required by this formatting parameter
11 |             c.to_hex(),
12 |             c.luma(),
   |             ^^^^^^^^ `Luma` cannot be formatted with the default formatter
   |
   = help: the trait `std::fmt::Display` is not implemented for `Luma`
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `tint` (example "show") due to 1 previous error
```

- `pub struct Luma(pub u8)` is a tuple struct: one field, numbered `0`, and public, so `Luma(100)` makes one and `l.0` reads it. Every `u8` is a valid brightness, so there's nothing for a private field to protect. The practice has a newtype where there is.
- The derives are the traits a brightness needs: copying, printing with `{:?}`, `Default` as 0, comparing, sorting and hashing. `PartialOrd` and `Ord` compare by the field, so `Luma(90) < Luma(156)`.
- There's no `From<u8> for Luma` and no `Deref<Target = u8>`. Either would let a `u8` pass for a `Luma` without anyone writing `Luma(...)`, which is the mix-up the type is there to stop.
- `let Luma(l) = self.luma();` destructures it: `l` is the `u8` inside.

A newtype costs nothing at run time: `Luma` has the same size and layout as a `u8`, and `Luma(x)` compiles to nothing. What it changes is what the compiler accepts. The three errors are the whole cost of the change, each at a place that used a luma as a number:

- `examples/threshold.rs`: E0308, a `u8` where a `Luma` was expected: the bug, found. The compiler's help suggests `tint::Luma(orange.r)`, which would compile and still be wrong: wrapping a red level in `Luma` is a statement that it's a brightness. The fix is to pass orange's luma.
- `examples/average.rs`: `c.luma() > 100` compares a `Luma` with an integer. `Luma(100)` makes the 100 a brightness too.
- `examples/show.rs`: E0277, `Luma` doesn't implement `Display`, and `{:3}` needs it. A derive can't write `Display`, because there's no single right way to show a type to a user. For a brightness, the number is.

`Display` forwards to the `u8`'s, with `fmt::Display::fmt(&self.0, f)`, so the format's options, like the width 3 in `{:3}`, reach the number. `write!(f, "{}", self.0)` would print the same digits but ignore the width. Then the two examples get their fixes:

```console runnable
$ sed -n '/^impl fmt::Display for Luma/,/^}/p' src/lib.rs
impl fmt::Display for Luma {
    /// Writes the brightness as a number, with the format's width and other options.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(&self.0, f)
    }
}
$ sed -i 's/warm.split_at_luma(orange.r)/warm.split_at_luma(orange.luma())/' examples/threshold.rs
$ sed -i 's/c.luma() > 100/c.luma() > Luma(100)/; s/^use tint::{BLACK, Palette, Rgb, WHITE, average};$/use tint::{BLACK, Luma, Palette, Rgb, WHITE, average};/' examples/average.rs
$ cargo run -q --example show
#ff8800 luma 156 grey #9c9c9c
#cc3300 luma  90 grey #5a5a5a
#ffd700 luma 202 grey #cacaca
Err(BadLength(5))
Err(BadDigit('z'))
warm has 3 colors
the first is Rgb { r: 255, g: 136, b: 0 }
$ cargo run -q --example threshold
darker than orange: [#cc3300], the rest: [#ff8800 #ffd700]
$ cargo run -q --example average
a Vec: #ee8600
an array: #7f7f7f
a palette: #ee8600
bright ones: #ffaf00
```

`luma  90` is padded to 3 columns, so the width got through. The threshold is right now: orange's luma is 156, and only `#cc3300`, at 90, is darker. Orange itself isn't darker than itself, so it's with the rest.

## Choices with names

The palette gets a method to sort a copy of itself, which can sort by levels or by brightness, either way. Two `bool`s are the quickest way to write it, in `src/palette.rs`:

```rust
    /// A copy of the palette, sorted by luma if `by_luma` or else by level, red first, and highest
    /// first if `descending`.
    pub fn sorted(&self, by_luma: bool, descending: bool) -> Palette {
        let mut colors = self.colors.clone();
        if by_luma {
            colors.sort_by_key(|c| c.luma());
        } else {
            colors.sort();
        }
        if descending {
            colors.reverse();
        }
        Palette {
            name: self.name.clone(),
            colors,
        }
    }
```

`sort_by_key(|c| c.luma())` works because `Luma` derives `Ord`, and `sort()` uses `Rgb`'s own `Ord`, which compares red, then green, then blue. `examples/sort.rs` calls it:

```console runnable
$ cat examples/sort.rs
use tint::{Palette, Rgb};

fn show(p: &Palette) -> String {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    hex.join(" ")
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    println!("{}", show(&warm.sorted(true, false)));
    println!("{}", show(&warm.sorted(false, true)));
}
$ cargo run -q --example sort
#cc3300 #ff8800 #ffd700
#ffd700 #ff8800 #cc3300
```

The output is right, and the call sites don't say what it is. `sorted(true, false)` could mean anything, and `sorted(false, true)` is the same two words swapped, which compiles too. The reader has to look up the signature, and the writer has to remember which `bool` comes first. C-CUSTOM-TYPE: "Core types like bool, u8 and Option have many possible interpretations." Its prescription is "Use a deliberate type (whether enum, struct, or tuple) to convey interpretation and invariants." Here, two enums, each a choice, with variants that name the options:

```console runnable
$ sed -n '/^\/\/\/ What /,/^}/p; /^\/\/\/ Which way/,/^}/p; /A copy of the palette, sorted/,/^    }/p' src/palette.rs
/// What [`Palette::sorted`] sorts colors by.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SortKey {
    /// Their levels: red, then green, then blue, as `Rgb`'s `Ord` compares them.
    Levels,
    /// How bright they look: their [`Rgb::luma`].
    Brightness,
}
/// Which way [`Palette::sorted`] sorts.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Order {
    /// Lowest first.
    Ascending,
    /// Highest first.
    Descending,
}
    /// A copy of the palette, sorted by `key`, in `order`.
    pub fn sorted(&self, key: SortKey, order: Order) -> Palette {
        let mut colors = self.colors.clone();
        match key {
            SortKey::Levels => colors.sort(),
            SortKey::Brightness => colors.sort_by_key(|c| c.luma()),
        }
        if order == Order::Descending {
            colors.reverse();
        }
        Palette {
            name: self.name.clone(),
            colors,
        }
    }
$ cat examples/sort.rs
use tint::palette::{Order, SortKey};
use tint::{Palette, Rgb};

fn show(p: &Palette) -> String {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    hex.join(" ")
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    println!(
        "{}",
        show(&warm.sorted(SortKey::Brightness, Order::Ascending))
    );
    println!("{}", show(&warm.sorted(SortKey::Levels, Order::Descending)));
}
$ cargo run -q --example sort
#cc3300 #ff8800 #ffd700
#ffd700 #ff8800 #cc3300
```

- `SortKey` and `Order` live in the `palette` module, beside `Palette`, so the example imports them from `tint::palette`.
- The derives make them `Copy` values that compare with `==`, as `order == Order::Descending` does.
- `match key` handles every variant, and the compiler checks that it does.

The call reads `sorted(SortKey::Brightness, Order::Ascending)`, and the output is the same. Swapping the arguments is now a type error, since a `SortKey` isn't an `Order`. And when a third key is wanted, a variant is added. A third `bool` would have made every call site longer and less readable, and the guideline makes the same point: "Using custom types makes it easier to expand the options later on, for example by adding an ExtraLarge variant."

`Option` arguments get the same treatment. `fn new(name: Option<&str>)` makes callers write `None`, which says "no name" but not what happens without one. Two constructors, or an enum, say it in the name.

## A set of channels

An enum is one choice. "An enum allows an API to request exactly one choice from among many." Sometimes an argument is a set instead: `tint` gets `Rgb::invert`, which inverts the levels of some channels and keeps the others, and the caller picks any of red, green and blue, from none to all three. Three `bool`s are what C-CUSTOM-TYPE just ruled out. A `&[Channel]` slice of an enum works, but allows duplicates, and every check of whether red is in it is a search.

C-BITFLAG: in C, a set like this is an integer with one bit per flag, and "Rust's bitflags crate provides a typesafe representation of this pattern." `cargo add` adds it:

```console runnable
$ cargo add bitflags
    Updating crates.io index
      Adding bitflags v2.13.2 to dependencies
             Features:
             - arbitrary
             - bytemuck
             - example_generated
             - serde
             - serde_core
             - std
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding bitflags v2.13.2
```

- `Adding bitflags v2.13.2 to dependencies` writes `bitflags = "2.13.2"` to `Cargo.toml`'s `[dependencies]`.
- The `Features:` list is the crate's optional features. A `-` marks one that's off, and they're all off: `tint` needs none of them. With one on, it'd be marked `+`.
- `Locking 1 package` writes the version to `Cargo.lock`. "Rust 1.99.0 compatible" is Cargo picking the newest version whose `rust-version` the installed toolchain satisfies.

The macro declares the set, before the `BLACK` constant in `src/lib.rs`. `invert` takes one and goes before `mix`:

```console runnable
$ sed -n '/^bitflags::bitflags! {/,/^}/p; /The color with the levels of/,/^    }/p' src/lib.rs
bitflags::bitflags! {
    /// A set of channels, any of red, green and blue, as [`Rgb::invert`] takes them.
    #[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
    pub struct Channels: u8 {
        /// The red channel.
        const RED = 1;
        /// The green channel.
        const GREEN = 1 << 1;
        /// The blue channel.
        const BLUE = 1 << 2;
    }
}
    /// The color with the levels of `channels` inverted, each to `255 - level`, and the other
    /// levels kept.
    pub fn invert(self, channels: Channels) -> Rgb {
        let flip = |on: bool, level: u8| if on { 255 - level } else { level };
        Rgb {
            r: flip(channels.contains(Channels::RED), self.r),
            g: flip(channels.contains(Channels::GREEN), self.g),
            b: flip(channels.contains(Channels::BLUE), self.b),
        }
    }
$ cat examples/flags.rs
use tint::{Channels, Rgb};

fn main() {
    let orange = Rgb::from([255, 136, 0]);
    let red_blue = Channels::RED | Channels::BLUE;
    println!(
        "{red_blue:?} has green: {}",
        red_blue.contains(Channels::GREEN)
    );
    println!("red and blue inverted: {}", orange.invert(red_blue));
    println!("all inverted: {}", orange.invert(Channels::all()));
    println!("none inverted: {}", orange.invert(Channels::empty()));
    println!("{:?} is {:#05b}", Channels::all(), Channels::all().bits());
    println!("{:?}", Channels::from_bits(0b1000));
}
$ cargo run -q --example flags
Channels(RED | BLUE) has green: false
red and blue inverted: #0088ff
all inverted: #0077ff
none inverted: #ff8800
Channels(RED | GREEN | BLUE) is 0b111
None
```

- `pub struct Channels: u8` is a struct that holds a `u8`. Each `const` is one flag, a value with one bit set: `RED` is `1`, `GREEN` is `1 << 1`, which is 2, and `BLUE` is `1 << 2`, 4.
- `#[derive(...)]` and the doc comments are attributes on what the macro generates. bitflags implements the operators and its methods itself, so the derives are only the ordinary traits.
- `channels.contains(Channels::RED)` is whether the red bit is set. `flip` inverts a level if its channel is in the set.

`examples/flags.rs` uses the set's API:

- `Channels::RED | Channels::BLUE` is the union of two sets, with `|`, as with the bits of an integer. `&` is the intersection, `-` the difference, and `!` the complement.
- `{red_blue:?}` prints the flags by name: `Channels(RED | BLUE)`.
- `Channels::all()` is every flag, and `Channels::empty()` none.
- `.bits()` is the `u8` underneath, which is 7, printed in binary with `{:#05b}`: `0b111`, 5 characters, prefix included.
- `Channels::from_bits(0b1000)` turns an integer back into a set, and returns `None`, because bit 3 isn't a flag. `from_bits_truncate` would drop the unknown bits instead, and `from_bits_retain` keep them.

The output checks the arithmetic. Orange is `#ff8800`. Inverting red and blue makes red `255 - 255`, which is 0, keeps green at `0x88`, and makes blue `255 - 0`, which is 255: `#0088ff`. Inverting all three also turns green's 136 into 119, `0x77`. Inverting none changes nothing. `Channels` is one byte, `Copy`, and `contains` is a bit test, so the set costs no more than the integer a C library would have taken.

## Macros that work anywhere

`bitflags!` is what the macros chapter of the guidelines uses as its example, because it follows every one of them, and `Channels` used most of what they ask for. A macro that declares items should take input that looks like Rust (C-EVOCATIVE): "A good guide is to use syntax, especially keywords and punctuation, that is similar to what will be produced in the output of the macro." So `bitflags!` declares a `struct`, and its flags are `const`s ending in `;`, as constants do. It should accept attributes (C-MACRO-ATTR): "Macros that produce a struct or enum as output should support attributes so that the output can be used with derive." That's the `#[derive]` and the doc comments. And it should follow Rust's visibility rules (C-MACRO-VIS): "Private by default, public if pub is specified." That's the `pub` in `pub struct Channels`.

The other two guidelines are about where a macro is used, and the chapter shows each with a macro that breaks. `examples/broken.rs` has both, renamed, used where they work and where they don't. [[declarative-macros]] covers how `macro_rules!` matches and expands:

```console runnable
$ cat examples/broken.rs
// Two macros from the API guidelines that work in some places and not others

macro_rules! with_module {
    ($m:ident :: $t:ident) => {
        pub struct $t;
        pub mod $m {
            pub use super::$t;
        }
    };
}

macro_rules! wrapper {
    ($m:ident => $t:ty) => {
        pub mod $m {
            pub struct Wrapper(pub $t);
        }
    };
}

with_module!(m::T);

wrapper!(a => u8);
wrapper!(b => ::std::marker::PhantomData<()>);

struct S;
wrapper!(c => S);

fn main() {
    with_module!(n::U);
}
$ cargo build -q --example broken
error[E0432]: unresolved import `super::U`
  --> examples/broken.rs:7:21
   |
 7 |             pub use super::$t;
   |                     ^^^^^^^^^
...
29 |     with_module!(n::U);
   |     ------------------
   |     |               |
   |     |               no `U` in the root
   |     in this macro invocation
   |
   = note: this error originates in the macro `with_module` (in Nightly builds, run with -Z macro-backtrace for more info)
help: a similar name exists in the module
   |
29 -     with_module!(n::U);
29 +     with_module!(n::S);
   |

error[E0425]: cannot find type `S` in this scope
  --> examples/broken.rs:26:15
   |
26 | wrapper!(c => S);
   |               ^ not found in this scope
   |
   = help: consider importing this struct:
           crate::S

Some errors have detailed explanations: E0425, E0432.
For more information about an error, try `rustc --explain E0425`.
error: could not compile `tint` (example "broken") due to 2 previous errors
$ rm examples/broken.rs
```

- E0432 is `with_module!` in a function (C-ANYWHERE). It declares `pub struct U` and a module `n` that re-exports it with `pub use super::U`. `super` is the parent module of `n`, and a function isn't a module, so the parent is the crate root. `U` was declared inside `main`, not in the root, so it isn't there: "no `U` in the root". The same macro at the top of the file, `with_module!(m::T)`, works. The help suggests `n::S`, which only finds a struct with a similar name. The guideline's prescription is a test: "The test suite should include invocations of the macro in at least the module scope and function scope."
- E0425 is `wrapper!` with a relative path (C-MACRO-TY). It declares `pub mod c { pub struct Wrapper(pub S); }`, and a module starts with none of its parent's names in scope, so `S` isn't found inside `c`. `u8` worked, because primitive types are in scope everywhere, and so did `::std::marker::PhantomData<()>`, an absolute path. The guideline lists what a `$t:ty` should accept: primitives, relative paths, absolute paths, `super::` paths and generics.

The errors point inside the macro, at code the caller didn't write and can't change, which is why a macro crate tests these cases itself. The example is removed again.

## Steps in order: the typestate pattern

GIMP, Inkscape and Krita read palettes as `.gpl` text files: a `GIMP Palette` line, a `Name:` line, a `#` line, and then one color per line, its three levels and a name. Writing one is a protocol: the header comes first, once, then the colors. A writer whose methods are `header` and `color` on one type relies on callers calling them in that order, and finds out at run time, or never, when they don't.

[[trait-objects-and-advanced-traits]] encoded a blog post's states as types, a separate struct for each state, with methods that consume one and return the next. The typestate pattern here does the same with one generic struct: the state is a type parameter, `S`, and each state's methods are in an `impl` block for that state. `src/gpl.rs`:

```console runnable
$ cat src/gpl.rs
//! GIMP palettes: the `.gpl` text files that GIMP, Inkscape and Krita read, written a step at a time.

use std::io::{self, Write};
use std::marker::PhantomData;

use crate::Rgb;

/// The state of a [`GplWriter`] that hasn't written the header yet.
pub struct Header;

/// The state of a [`GplWriter`] that has written the header, and takes colors.
pub struct Colors;

/// Writes a GIMP palette to `W`: the header, with [`GplWriter::header`], and then the colors, with
/// [`GplWriter::color`]. `S` is the state, [`Header`] or [`Colors`], so a color can't be written
/// before the header: that doesn't compile.
pub struct GplWriter<W, S> {
    out: W,
    state: PhantomData<S>,
}

impl<W: Write> GplWriter<W, Header> {
    /// A writer to `out`, which writes the header first.
    pub fn new(out: W) -> GplWriter<W, Header> {
        GplWriter {
            out,
            state: PhantomData,
        }
    }

    /// Writes the header, with the palette's name, and returns the writer for the colors.
    pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
        writeln!(self.out, "GIMP Palette")?;
        writeln!(self.out, "Name: {name}")?;
        writeln!(self.out, "#")?;
        Ok(GplWriter {
            out: self.out,
            state: PhantomData,
        })
    }
}

impl<W: Write> GplWriter<W, Colors> {
    /// Writes a color: its levels, and its hex as its name.
    pub fn color(&mut self, c: Rgb) -> io::Result<()> {
        writeln!(self.out, "{:3} {:3} {:3}\t{c}", c.r, c.g, c.b)
    }

    /// Finishes the palette, and returns the writer it was written to.
    pub fn finish(self) -> W {
        self.out
    }
}
$ grep -n -E '^pub mod' src/lib.rs
3:pub mod gpl;
4:pub mod gradient;
5:pub mod palette;
$ cat examples/gpl.rs
use std::io::{self, Write};

use tint::gpl::GplWriter;
use tint::{Palette, Rgb};

fn main() -> io::Result<()> {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let mut gpl = GplWriter::new(io::stdout().lock()).header("warm")?;
    for &c in &warm {
        gpl.color(c)?;
    }
    gpl.finish().flush()
}
$ cargo run -q --example gpl
GIMP Palette
Name: warm
#
255 136   0	#ff8800
204  51   0	#cc3300
255 215   0	#ffd700
```

- `Header` and `Colors` are unit structs: types with no fields. They're never made into values. They exist to be `S`.
- `GplWriter<W, S>` has one real field, `out`, the writer it writes to. A struct has to use each of its type parameters in a field, and `state: PhantomData<S>` uses `S` without storing anything: `PhantomData` has no size. [[advanced-lifetimes]] has a lesson on `PhantomData`.
- `impl<W: Write> GplWriter<W, Header>` is where `new` and `header` are, so they exist only on a writer in the `Header` state. `new` returns one.
- `header(mut self, ...)` takes the writer by value, writes the three header lines, and returns a new `GplWriter<W, Colors>` around the same `out`. `mut` lets `writeln!` write to `self.out`. Writing can fail, so it's an `io::Result`, and `?` passes an error back to the caller.
- `impl<W: Write> GplWriter<W, Colors>` has `color` and `finish`. `color` takes `&mut self`, since colors are written many times. `finish` takes `self` and gives back `out`.
- The fields are private, so code outside `tint` can't build a `GplWriter` in the `Colors` state directly. `new` is the only way in, and it starts at `Header`.
- `lib.rs` declares the module, with `pub mod gpl;`.

In `examples/gpl.rs`, `GplWriter::new(io::stdout().lock())` writes to standard output, locked once rather than for each line. `header("warm")?` changes the state, the loop writes the colors, and `finish()` returns the lock, which `main` flushes, returning the result. `{:3}` right-aligns each level in 3 columns, and `\t` puts a tab before the name, which is the color's hex, as `Display` writes it.

What the pattern buys is in what doesn't compile. A writer that writes a color before its header:

```console runnable
$ cat examples/trap.rs
use std::io;

use tint::BLACK;
use tint::gpl::GplWriter;

fn main() -> io::Result<()> {
    let mut gpl = GplWriter::new(io::stdout().lock());
    gpl.color(BLACK)?;
    Ok(())
}
$ cargo run -q --example trap
error[E0599]: no method named `color` found for struct `GplWriter<StdoutLock<'_>, Header>` in the current scope
 --> examples/trap.rs:8:9
  |
8 |     gpl.color(BLACK)?;
  |         ^^^^^ method not found in `GplWriter<StdoutLock<'_>, Header>`
  |
  = note: the method was found for `GplWriter<W, Colors>`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `tint` (example "trap") due to 1 previous error
```

E0599: there's no method `color` on a `GplWriter<StdoutLock<'_>, Header>`. The note says where there is one, `GplWriter<W, Colors>`: the compiler names the state the call needs. And a writer whose header is written twice:

```console runnable
$ cat examples/trap.rs
use std::io::{self, Write};

use tint::BLACK;
use tint::gpl::GplWriter;

fn main() -> io::Result<()> {
    let start = GplWriter::new(io::stdout().lock());
    let mut dark = start.header("dark")?;
    dark.color(BLACK)?;
    let light = start.header("light")?;
    light.finish().flush()
}
$ cargo run -q --example trap
error[E0382]: use of moved value: `start`
  --> examples/trap.rs:10:17
   |
 7 |     let start = GplWriter::new(io::stdout().lock());
   |         ----- move occurs because `start` has type `GplWriter<StdoutLock<'_>, Header>`, which does not implement the `Copy` trait
 8 |     let mut dark = start.header("dark")?;
   |                          -------------- `start` moved due to this method call
 9 |     dark.color(BLACK)?;
10 |     let light = start.header("light")?;
   |                 ^^^^^ value used here after move
   |
note: `tint::gpl::GplWriter::<W, tint::gpl::Header>::header` takes ownership of the receiver `self`, which moves `start`
  --> src/gpl.rs:32:23
   |
32 |     pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
   |                       ^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `tint` (example "trap") due to 1 previous error
$ rm examples/trap.rs
```

E0382: `header` took `start` by value, so it was moved on line 8, and there's no `start` left on line 10. The note points at the `self` in `header`'s signature. With `&mut self`, both calls would compile, and the file would have two headers. Taking `self` makes each step one-way. The example is removed again.

The pattern has costs: every state is a type in the API, an error message shows the state's type parameter, and storing a writer whose state is decided at run time needs an enum over the states. It pays off when the order matters and getting it wrong is easy, as with protocols, connections and file formats.

## Checking again

Clippy, over everything, with serde on, and the tests:

```console runnable
$ cargo clippy --all-targets --features serde
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling unicode-ident v1.0.27
   Compiling serde_core v1.0.229
   Compiling syn v3.0.9
   Compiling serde v1.0.229
    Checking zmij v1.0.23
    Checking memchr v2.8.3
    Checking bitflags v2.13.2
   Compiling serde_derive v1.0.229
    Checking itoa v1.0.18
    Checking serde_json v1.0.154
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 2.04s
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`Checking bitflags v2.13.2` is the new dependency, checked once and then cached. No warnings, and the unit test passes. The second `test result` line is the doctests, and `tint` has none yet.

## Summary

- A newtype gives a value with its own meaning its own type, at no run-time cost, so a function that takes a `Luma` can't be passed a `u8` level by mistake. Give it the traits its meaning supports, and no `From` or `Deref` that would let the old type through. When it has an invariant to keep, make its field private (C-NEWTYPE).
- `Display` forwards to the inner value's with `fmt::Display::fmt(&self.0, f)`, so width and other format options still apply.
- Arguments are enums, not `bool` or `Option`: `sorted(SortKey::Brightness, Order::Ascending)` says what it does, and swapped arguments don't compile (C-CUSTOM-TYPE).
- A set of options is bitflags, not an enum: a flags type is an integer underneath, with `|`, `&`, `contains`, `all`, `empty`, `bits` and `from_bits` (C-BITFLAG).
- A macro that declares items mirrors Rust's syntax, accepts attributes and `pub`, works in a function as well as a module, and accepts any type a `ty` fragment can be, relative paths included. Its tests check each (C-EVOCATIVE, C-MACRO-ATTR, C-MACRO-VIS, C-ANYWHERE, C-MACRO-TY).
- The typestate pattern makes a protocol's states type parameters, with `PhantomData`. Each state's methods are in its own `impl` block, and the transitions take `self`, so calling a step out of order is E0599, and repeating one is E0382.
## Check yourself

```quiz
id: newtype-catch
question: "`split_at_luma` took a `u8`, and `warm.split_at_luma(orange.r)` compiled and split wrongly. After it took a `Luma`, what did the compiler say about that call?"
options:
  - text: "E0308: expected `Luma`, found `u8`"
    correct: true
  - text: "Nothing: a `u8` converts to a `Luma` on its own"
    why: "Rust doesn't convert between types implicitly, and `tint` has no `From<u8> for Luma` either. A `u8` is a `u8` until someone writes `Luma(...)`."
  - text: "A warning that `orange.r` might not be a brightness"
    why: "The compiler doesn't know what values mean. It knows types, and the newtype makes the meaning a type, so the mistake is an error, not a warning."
explain: "That's C-NEWTYPE: once a brightness and a level are different types, \"The compiler will remind us to perform the conversion\". The help suggested `tint::Luma(orange.r)`, which compiles but repeats the mistake. The fix was `orange.luma()`."
```

```quiz
id: newtype-traits
question: "Why does `Luma` have no `From<u8>` impl and no `Deref<Target = u8>`?"
options:
  - text: "Either would let a `u8` stand in for a `Luma`, or the reverse, without anyone writing `Luma(...)` or `.0`, which is the mix-up the type exists to stop"
    correct: true
  - text: "A tuple struct can't implement `From`"
    why: "Any struct can implement `From`. Leaving it out is a choice about what the type promises."
  - text: "They'd make `Luma` bigger than a `u8`"
    why: "Trait impls don't change a type's size. `Luma` is one byte whatever it implements."
explain: "With `From<u8>`, `split_at_luma(orange.r.into())` would compile, and `into()` hides what's converted. `Deref` would let a `Luma` call `u8` methods and pass as one, and lesson 3 kept `Deref` for smart pointers anyway."
```

```quiz
id: display-forward
question: "`Display for Luma` is `fmt::Display::fmt(&self.0, f)`. What would `write!(f, \"{}\", self.0)` get wrong?"
options:
  - text: "It would ignore the caller's format options, so `{:3}` wouldn't pad `90` to 3 columns"
    correct: true
  - text: "It wouldn't compile, because `write!` needs a `String`"
    why: "`write!` writes to anything with a `write_fmt` method, and a `Formatter` has one. It would compile."
  - text: "It would print the number in hex"
    why: "`{}` prints a `u8` in decimal. The digits would be the same; the padding would be lost."
explain: "`write!(f, \"{}\", ...)` formats with a new, empty set of options. Calling the inner value's `fmt` with the same `Formatter` passes the width, fill and alignment on. That's why `show` printed `luma  90`."
```

```quiz
id: bool-args
question: "What's wrong with `palette.sorted(true, false)` that `palette.sorted(SortKey::Brightness, Order::Ascending)` fixes?"
options:
  - text: "The call doesn't say what the `bool`s mean, and swapping them still compiles; with enums, it says, and a swap is a type error"
    correct: true
  - text: "`bool` arguments are slower than enum arguments"
    why: "Both are a byte or less, passed the same way. The difference is for the people reading and writing the call, and for the type checker."
  - text: "A method can't take two arguments of the same type"
    why: "It can, which is the trouble: two `bool`s in the wrong order are still two `bool`s."
explain: "C-CUSTOM-TYPE: \"Core types like bool, u8 and Option have many possible interpretations.\" An enum per choice names the options at every call site, and a third option is a new variant, not a third `bool`."
```

```quiz
id: flags-not-enum
question: "`invert` takes a `Channels`, a bitflags set, rather than an enum `Channel { Red, Green, Blue }`. Why?"
options:
  - text: "The caller picks any combination of channels, from none to all three, and an enum value is exactly one of them"
    correct: true
  - text: "An enum can't be passed by value"
    why: "Enums are passed by value all the time, and `SortKey` is. The question is whether the argument is one choice or a set."
  - text: "bitflags makes `invert` generic over the color type"
    why: "bitflags generates a set type, nothing more. `invert` takes `Rgb` and `Channels`."
explain: "C-BITFLAG: \"An enum allows an API to request exactly one choice from among many.\" For a set, a flags type stores one bit per flag in an integer, so `Channels::RED | Channels::BLUE` is the byte `0b101` and `contains` is a bit test."
```

```quiz
id: from-bits
question: "`Channels::from_bits(0b1000)` printed `None`. Why?"
options:
  - text: "Bit 3 isn't one of the flags, and `from_bits` refuses an integer with unknown bits"
    correct: true
  - text: "`0b1000` is too large for a `u8`"
    why: "It's 8, which fits. The flags are bits 0, 1 and 2, and 8 is bit 3."
  - text: "`from_bits` returns `None` whenever exactly one bit is set"
    why: "`Channels::from_bits(0b001)` would be `Some(Channels(RED))`. Only bits that aren't flags make it `None`."
explain: "`from_bits_truncate` would drop the unknown bit and return the empty set, and `from_bits_retain` would keep it. Which one to use depends on whether unknown bits from outside are an error."
```

```quiz
id: macro-anywhere
question: "`with_module!(n::U)` failed inside `main` with \"no `U` in the root\". Why does it work at the top of the file and not in a function?"
options:
  - text: "The macro writes `pub use super::U` inside `mod n`; a function isn't a module, so `super` is the crate root, and `U` was declared inside `main`, not there"
    correct: true
  - text: "Macros can't be called inside functions"
    why: "They can: `println!` is called in functions all the time. This macro's expansion is what breaks there."
  - text: "`U` is a reserved name"
    why: "`with_module!(m::T)` worked at the top level with an ordinary name, and `U` isn't reserved. The difference is where the macro was called."
explain: "C-ANYWHERE asks for item macros that work wherever items do, and \"The test suite should include invocations of the macro in at least the module scope and function scope.\""
```

```quiz
id: typestate-error
question: "Calling `color` on a `GplWriter` that hasn't written its header gave E0599. What makes it an error at compile time?"
options:
  - text: "`color` is defined only in `impl<W: Write> GplWriter<W, Colors>`, and a new writer's type is `GplWriter<W, Header>`, which has no such method"
    correct: true
  - text: "`color` checks a `header_written` field and panics"
    why: "There is no such field. The state is the type parameter `S`, and there's nothing to check at run time."
  - text: "`PhantomData` stops the call"
    why: "`PhantomData` only lets the struct mention `S` without storing it. The separate `impl` blocks decide which methods each state has."
explain: "The note named the state that has the method, `GplWriter<W, Colors>`. And `header` taking `self` makes the change of state one-way, so writing a second header is E0382, use of a moved value."
```
## Practice

```task
id: gradient-steps
title: Steps that can't be fewer than two
goal: |
  `Gradient::steps` takes a `usize`, so `steps(0)` and `steps(1)` compile, and `palette` has to guess what they mean. A gradient has both its ends, so it has at least 2 colors. Make the fewer impossible to ask for, with a newtype whose only constructor checks. In `~/lab/tint`'s `src/gradient.rs`:

  - Add `pub struct Steps(usize);`, a tuple struct whose field is private, deriving `Clone`, `Copy`, `Debug`, `PartialEq`, `Eq` and `Hash`.
  - Give it `Steps::new(n: usize) -> Option<Steps>`, `None` below 2, and `Steps::get(self) -> usize`.
  - Make `Gradient::steps` take a `Steps`, and `palette` use it. `Gradient::new` still makes 5 steps.

  `examples/gradient.rs` calls `steps(3)` and `steps(9)`: update it, so `cargo clippy --all-targets` stays silent.
hints:
  - "Inside `src/gradient.rs`, `Steps(n)` works, because the field is private to the module, not to the crate's users. Outside it, in an example or another crate, `Steps(1)` is an error, so `Steps::new` is the only way in."
  - "`Steps::new` can be `if n >= 2 { Some(Steps(n)) } else { None }`, or `(n >= 2).then_some(Steps(n))`."
  - "With 2 or more steps guaranteed, `palette` no longer needs `saturating_sub(1).max(1)`: `self.steps.get() - 1` is at least 1."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 7
checks:
  - name: "`Steps::new` refuses fewer than 2"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::gradient::Steps;

      fn main() {
          let made: Vec<Option<usize>> = (0..4).map(|n| Steps::new(n).map(Steps::get)).collect();
          println!("{made:?}");
      }
      RS
    expect: "[None, None, Some(2), Some(3)]"
    timeout: 120
  - name: "`Gradient::steps` takes a `Steps`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::gradient::Steps;
      use tint::{BLACK, Gradient, WHITE};

      fn main() {
          let mut grey = Gradient::new(BLACK, WHITE);
          print!("{} ", grey.palette().len());
          grey.steps(Steps::new(3).unwrap());
          let hex: Vec<String> = grey.palette().iter().map(|c| c.to_string()).collect();
          println!("{}", hex.join(" "));
      }
      RS
    expect: "5 #000000 #7f7f7f #ffffff"
    timeout: 120
  - name: "`Steps(1)` doesn't compile outside `tint`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::gradient::Steps;

      fn main() {
          println!("made one: {:?}", Steps(1));
      }
      RS
    match: "error\\[E0423\\]: cannot initialize a tuple struct which contains private fields"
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
  cat > src/gradient.rs <<'RS'
  //! Gradients: palettes that step evenly from one color to another.

  use crate::{Palette, Rgb};

  /// How many colors a gradient has, both ends included: always 2 or more.
  #[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
  pub struct Steps(usize);

  impl Steps {
      /// `n` steps, or `None` if `n` is below 2: a gradient has both its ends.
      pub fn new(n: usize) -> Option<Steps> {
          if n >= 2 { Some(Steps(n)) } else { None }
      }

      /// How many steps.
      pub fn get(self) -> usize {
          self.0
      }
  }

  /// A gradient from one color to another, set up a step at a time and then made into a [`Palette`]
  /// with [`Gradient::palette`].
  #[derive(Clone, Debug)]
  pub struct Gradient {
      from: Rgb,
      to: Rgb,
      steps: Steps,
      name: String,
  }

  impl Gradient {
      /// A gradient from `from` to `to`, of 5 colors, called `gradient`.
      pub fn new(from: Rgb, to: Rgb) -> Gradient {
          Gradient {
              from,
              to,
              steps: Steps(5),
              name: "gradient".to_string(),
          }
      }

      /// Sets how many colors the palette has, both ends included.
      pub fn steps(&mut self, steps: Steps) -> &mut Gradient {
          self.steps = steps;
          self
      }

      /// Sets the palette's name.
      pub fn name(&mut self, name: impl Into<String>) -> &mut Gradient {
          self.name = name.into();
          self
      }

      /// The palette: `steps` colors from `from` to `to`, evenly spaced, each level rounded down.
      pub fn palette(&self) -> Palette {
          let last = (self.steps.get() - 1) as i32;
          let level =
              |a: u8, b: u8, i: i32| (i32::from(a) + (i32::from(b) - i32::from(a)) * i / last) as u8;
          let mut palette = Palette::new(self.name.clone());
          for i in 0..=last {
              palette.push(Rgb {
                  r: level(self.from.r, self.to.r, i),
                  g: level(self.from.g, self.to.g, i),
                  b: level(self.from.b, self.to.b, i),
              });
          }
          palette
      }
  }
  RS
  cat > examples/gradient.rs <<'RS'
  use tint::gradient::Steps;
  use tint::{BLACK, Gradient, Palette, Rgb, WHITE};

  fn show(p: &Palette) {
      let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
      println!("{}: {}", p.name(), hex.join(" "));
  }

  fn main() {
      let three = Steps::new(3).expect("3 is at least 2");
      show(&Gradient::new(BLACK, WHITE).steps(three).palette());

      let mut fade = Gradient::new(Rgb::from([255, 136, 0]), WHITE);
      fade.name("fade");
      if std::env::args().any(|a| a == "--fine") {
          fade.steps(Steps::new(9).expect("9 is at least 2"));
      }
      show(&fade.palette());
  }
  RS
  cargo run -q --example gradient -- --fine
  cargo clippy --all-targets
```

```task
id: channels-of
title: Ask a color for its channels
goal: |
  `Rgb::invert` takes a set of `Channels`. Two more methods would make the set useful both ways. In `~/lab/tint`'s `src/lib.rs`, give `Rgb`:

  - `only(self, channels: Channels) -> Rgb`: the color with the levels of `channels` kept and the others 0. `#ff8800` with only red and blue is `#ff0000`.
  - `channels(self) -> Channels`: the channels whose level isn't 0. `#ff8800`'s are red and green, and black's are none.

  So `c.only(c.channels())` is `c` again, for every color. Keep `cargo clippy --all-targets` silent.
hints:
  - "`invert` shows the shape of `only`: a closure that takes whether a channel is in the set, and a level. Here it keeps the level or makes it 0."
  - "Start `channels` from `Channels::empty()` and turn on each one that's lit: `set.set(Channels::RED, self.r > 0)` sets or clears a flag by a `bool`. `|` with a `Channels::empty()` or `Channels::RED` chosen by `if` works too."
  - "bitflags prints an empty set as its bits, in hex: `Channels(0x0)`."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 7
checks:
  - name: "`only` keeps the chosen channels and zeroes the rest"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Channels, Rgb};

      fn main() {
          let orange = Rgb::from([255, 136, 0]);
          let kept = [Channels::RED | Channels::BLUE, Channels::all(), Channels::empty(), Channels::GREEN];
          let hex: Vec<String> = kept.iter().map(|&k| orange.only(k).to_string()).collect();
          println!("{}", hex.join(" "));
      }
      RS
    expect: "#ff0000 #ff8800 #000000 #008800"
    timeout: 120
  - name: "`channels` returns the channels that aren't 0"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Channels, Rgb, WHITE};

      fn main() {
          let orange = Rgb::from([255, 136, 0]);
          let teal = Rgb::from([0, 1, 128]);
          println!("{:?} {:?} {:?} {}", orange.channels(), teal.channels(), BLACK.channels(), WHITE.channels() == Channels::all());
      }
      RS
    expect: "Channels(RED | GREEN) Channels(GREEN | BLUE) Channels(0x0) true"
    timeout: 120
  - name: "`c.only(c.channels())` is `c`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::Rgb;

      fn main() {
          let mut kept = 0;
          for r in [0u8, 1, 200] {
              for g in [0u8, 7, 255] {
                  for b in [0u8, 128] {
                      let c = Rgb::from([r, g, b]);
                      kept += usize::from(c.only(c.channels()) == c);
                  }
              }
          }
          println!("{kept} of 18 kept");
      }
      RS
    expect: "18 of 18 kept"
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
  python3 - <<'PY'
  p = "src/lib.rs"
  t = open(p).read()
  mark = "    /// The color halfway between this one and `other`"
  assert t.count(mark) == 1
  methods = '''    /// The color with the levels of `channels` kept, and the other levels 0.
      pub fn only(self, channels: Channels) -> Rgb {
          let keep = |on: bool, level: u8| if on { level } else { 0 };
          Rgb {
              r: keep(channels.contains(Channels::RED), self.r),
              g: keep(channels.contains(Channels::GREEN), self.g),
              b: keep(channels.contains(Channels::BLUE), self.b),
          }
      }

      /// The channels whose levels aren't 0.
      pub fn channels(self) -> Channels {
          let mut lit = Channels::empty();
          lit.set(Channels::RED, self.r > 0);
          lit.set(Channels::GREEN, self.g > 0);
          lit.set(Channels::BLUE, self.b > 0);
          lit
      }

  '''
  open(p, "w").write(t.replace(mark, methods + mark))
  PY
  grep -n -A2 -E 'pub fn (only|channels)' src/lib.rs
  cargo clippy --all-targets
```
