---
id: future-proofing-and-semver
title: "Future-proofing and SemVer"
summary: "A version number is a promise about what the next release can break. This lesson checks `tint` against a copy of its last release with cargo-semver-checks, watches a new enum variant and a new struct field break a client, marks both types `#[non_exhaustive]` so the next ones won't, seals a trait so only `tint` can implement it, and gives the crate the license and description it needs to be published."
minutes: 50
objectives:
  - "Say which changes need a major, minor or patch release under Cargo's SemVer rules, including for 0.x versions"
  - "Check a release against a baseline with `cargo semver-checks --baseline-root`, and read its lints"
  - "Use `#[non_exhaustive]` on enums and structs that will grow, and know what it costs the crate's users"
  - "Seal a trait with a supertrait in a private module, so the crate can add to it in a minor release"
  - "Keep fields private and implementation types behind newtypes, and keep derivable bounds off generic structs"
  - "Give a crate stable public dependencies, a permissive license and the metadata `cargo publish` needs"
sources:
  - title: "Rust API Guidelines: Future proofing"
    url: https://rust-lang.github.io/api-guidelines/future-proofing.html
  - title: "Rust API Guidelines: Necessities"
    url: https://rust-lang.github.io/api-guidelines/necessities.html
  - title: "The Cargo Book: SemVer Compatibility"
    url: https://doc.rust-lang.org/cargo/reference/semver.html
  - title: "cargo-semver-checks"
    url: https://github.com/obi1kenobi/cargo-semver-checks
resources:
  - title: "Semantic Versioning 2.0.0"
    url: https://semver.org/
    kind: reference
    note: "The specification Cargo's version numbers follow: what MAJOR, MINOR and PATCH mean, and how pre-release versions like `1.0.0-alpha` sort."
  - title: "The Cargo Book: Specifying Dependencies"
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html
    kind: reference
    note: "How Cargo reads a requirement like `tint = \"0.2.0\"`: the caret requirements, and the others, `~`, `=` and wildcards, for when a crate needs to be stricter."
---
## What future-proofing asks for

Once a crate is published, other people's code depends on its public API, and Cargo picks which of its versions they build with. Each release is a promise about what it didn't break, and its version number says which promise. Two short chapters of the guidelines are about keeping those promises cheap to keep:

| Code | Guideline | In this lesson |
|---|---|---|
| C-SEALED | Sealed traits protect against downstream implementations | `GplWriter`'s states |
| C-STRUCT-PRIVATE | Structs have private fields | `Nearest`, in the practice |
| C-NEWTYPE-HIDE | Newtypes encapsulate implementation details | `Iter`, and `Lumas` in the practice |
| C-STRUCT-BOUNDS | Data structures do not duplicate derived trait bounds | `GplWriter` |
| C-STABLE | Public dependencies of a stable crate are stable | bitflags and serde |
| C-PERMISSIVE | Crate and its dependencies have a permissive license | `Cargo.toml`'s `license` |

The Cargo Book has the rules for which changes break a crate's users, and a tool, cargo-semver-checks, checks a release against many of them. The lesson starts from `tint 10`: lesson 5's end, with the practice's swaps and `Gradient`'s `Debug`.

## What a version promises

[[cargo-in-depth]] covered the other side. A client that writes `tint = "0.1.0"` in its `Cargo.toml` gets a caret requirement, which matches every version Cargo considers compatible with 0.1.0, and `cargo update` takes the newest of them. So a release whose number says it's compatible has to be. If it isn't, the client's next `cargo update` breaks its build, and the client changed nothing.

The Cargo Book's chapter on SemVer compatibility sorts changes into three kinds:

- Major: a change that needs a new major version, like removing a public item.
- Minor: a change that needs only a new minor version, like adding one.
- Possibly-breaking: a change "that some projects may consider major and others consider minor", like adding a method that has the same name as one a client gets from a trait.

The chapter's terms assume version 1.0.0 or later. Before 1.0, Cargo moves each meaning one place to the right: in `0.y.z`, a change to `y` is a major release and a change to `z` a minor one, and in `0.0.z` every release is major. `tint` is at 0.1.0, so a release that breaks something is 0.2.0, and 0.1.1 can only add things.

## A baseline to check against

cargo-semver-checks compares two versions of a crate's public API: the current one and a baseline, which by default is the newest version on crates.io. It reads each one from rustdoc's JSON output, which describes every public item, and runs its lints over the pair. Each lint is a query for one kind of breaking change. `tint` isn't published, so the baseline is a copy of the crate, made before any change, and `--baseline-root` names its directory:

```console runnable
$ cargo semver-checks --version
cargo-semver-checks 0.51.0
$ mkdir ../tint-0.1.0 && cp -r Cargo.toml src examples ../tint-0.1.0/
$ cargo semver-checks --baseline-root ../tint-0.1.0
    Building tint v0.1.0 (current)
       Built [   1.859s] (current)
     Parsing tint v0.1.0 (current)
      Parsed [   0.002s] (current)
    Building tint v0.1.0 (baseline)
       Built [   1.828s] (baseline)
     Parsing tint v0.1.0 (baseline)
      Parsed [   0.002s] (baseline)
    Checking tint v0.1.0 -> v0.1.0 (no change; assume minor)
     Checked [   0.012s] 202 checks: 202 pass, 58 skip
     Summary no semver update required
    Finished [   5.344s] tint
```

- The copy needs `examples` as well as `src`. `Cargo.toml` lists the `json` and `names` examples, for their `required-features`, and Cargo won't read a manifest that lists an example it can't find.
- `Building` and `Parsing` happen twice, once for the current crate and once for the baseline. Building here means running rustdoc to get the JSON, about 2 seconds each the first time.
- `(no change; assume minor)`: both copies are 0.1.0, so the tool assumes the next release is a minor one, and checks for everything a minor release mustn't do.
- `202 checks: 202 pass, 58 skip`. The 58 skipped lints look for changes that need only a minor release, which this one is assumed to be.
- `no semver update required`: nothing has changed yet, so the API is the same.

The exit status says the same thing for scripts. The README gives 0 when nothing broke, and 100 when "the check completed and found one or more deny-level SemVer violations", so a CI job that runs it before `cargo publish` fails on a break.

## Two changes that break

`from_hex` gives a misleading error for a color without its `#`. `ff8800` is 6 characters, so it gets `BadLength(6)`, and the message says 7 were expected, as though a digit were missing. A new variant, `MissingHash`, says what's wrong. `from_hex` returns it when `strip_prefix('#')` finds no `#`, before it checks the length, and its `Display` arm says `expected # first, like #ff8800`. And `Nearest`, which `Palette::nearest` returns, gets the nearest color's brightness, as a fourth field, `luma`:

```console runnable
$ sed -n '/^pub enum ParseColorError/,/^}/p' src/lib.rs
pub enum ParseColorError {
    /// It doesn't start with `#`.
    MissingHash,
    /// It isn't 7 characters long, `#` and six hex digits; holds its length.
    BadLength(usize),
    /// It has a character that isn't a hex digit.
    BadDigit(char),
}
$ sed -n '/^pub struct Nearest/,/^}/p' src/palette.rs
pub struct Nearest {
    /// Where the color is in the palette.
    pub index: usize,
    /// The color.
    pub color: Rgb,
    /// How far it is from the target, squared: the sum of the squares of the three levels'
    /// differences.
    pub distance: u32,
    /// How bright the color looks.
    pub luma: Luma,
}
$ cargo semver-checks --baseline-root ../tint-0.1.0
    Building tint v0.1.0 (current)
       Built [   0.081s] (current)
     Parsing tint v0.1.0 (current)
      Parsed [   0.002s] (current)
    Building tint v0.1.0 (baseline)
       Built [   0.092s] (baseline)
     Parsing tint v0.1.0 (baseline)
      Parsed [   0.001s] (baseline)
    Checking tint v0.1.0 -> v0.1.0 (no change; assume minor)
     Checked [   0.012s] 202 checks: 200 pass, 2 fail, 0 warn, 58 skip

--- failure constructible_struct_adds_field: struct exhaustively constructible through public API adds field ---

Description:
A pub struct that could be exhaustively constructed with a literal using only public API has a new pub field, breaking existing exhaustive literals.
        ref: https://doc.rust-lang.org/reference/expressions/struct-expr.html
       impl: https://github.com/obi1kenobi/cargo-semver-checks/tree/v0.51.0/src/lints/constructible_struct_adds_field.ron

Failed in:
  field Nearest.luma in /home/learner/lab/tint/src/palette.rs:241

--- failure enum_variant_added: enum variant added on exhaustive enum ---

Description:
A publicly-visible enum without #[non_exhaustive] has a new variant.
        ref: https://doc.rust-lang.org/cargo/reference/semver.html#enum-variant-new
       impl: https://github.com/obi1kenobi/cargo-semver-checks/tree/v0.51.0/src/lints/enum_variant_added.ron

Failed in:
  variant ParseColorError:MissingHash in /home/learner/lab/tint/src/lib.rs:54

     Summary semver requires new major version: 2 major and 0 minor checks failed
    Finished [   1.233s] tint
```

- `constructible_struct_adds_field`: all of `Nearest`'s fields are public, so a client can build one with a struct literal, `Nearest { index: 0, color: BLACK, distance: 0 }`, and that literal now lacks `luma`.
- `enum_variant_added`: a client's `match` that names every variant of `ParseColorError` has no arm for `MissingHash`.
- Each failure has a description; a `ref` link to the rule it enforces, here sections of the Cargo Book's SemVer chapter; an `impl` link to the lint's source; and the place in the current code, `src/palette.rs:241` for the new field and `src/lib.rs:54` for the new variant.
- The summary asks for a new major version: 2 major checks failed.

## What a client sees

The tool's claim is that some client would break. Here's one: a crate beside `tint` that depends on the baseline copy, by path, as it would depend on a published 0.1.0. It matches on every `ParseColorError` variant and builds a `Nearest` with a literal, as a test might:

```console runnable
$ cat Cargo.toml
[package]
name = "client"
version = "0.1.0"
edition = "2024"

[dependencies]
tint = { path = "../tint-0.1.0" }
$ cat src/main.rs
use tint::palette::Nearest;
use tint::{BLACK, ParseColorError, Rgb};

fn why(e: &ParseColorError) -> &'static str {
    match e {
        ParseColorError::BadLength(_) => "the wrong length",
        ParseColorError::BadDigit(_) => "a bad digit",
    }
}

fn main() {
    for s in ["", "#ff88", "ff8800", "#ff88zz"] {
        println!("{s:?}: {}", why(&Rgb::from_hex(s).unwrap_err()));
    }
    let n = Nearest {
        index: 0,
        color: BLACK,
        distance: 0,
    };
    println!("{n:?}");
}
$ cargo run -q
"": the wrong length
"#ff88": the wrong length
"ff8800": the wrong length
"#ff88zz": a bad digit
Nearest { index: 0, color: Rgb { r: 0, g: 0, b: 0 }, distance: 0 }
$ sed -i 's|../tint-0.1.0|../tint|' Cargo.toml && cargo run -q
error[E0063]: missing field `luma` in initializer of `Nearest`
  --> src/main.rs:15:13
   |
15 |     let n = Nearest {
   |             ^^^^^^^ missing `luma`

error[E0004]: non-exhaustive patterns: `&ParseColorError::MissingHash` not covered
  --> src/main.rs:5:11
   |
 5 |     match e {
   |           ^ pattern `&ParseColorError::MissingHash` not covered
   |
note: `ParseColorError` defined here
  --> /home/learner/lab/tint/src/lib.rs:52:1
   |
52 | pub enum ParseColorError {
   | ^^^^^^^^^^^^^^^^^^^^^^^^
53 |     /// It doesn't start with `#`.
54 |     MissingHash,
   |     ----------- not covered
   = note: the matched value is of type `&ParseColorError`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
 7 ~         ParseColorError::BadDigit(_) => "a bad digit",
 8 ~         &ParseColorError::MissingHash => todo!(),
   |

Some errors have detailed explanations: E0004, E0063.
For more information about an error, try `rustc --explain E0004`.
error: could not compile `client` (bin "client") due to 2 previous errors
```

- Against the copy of 0.1.0, it builds and runs. `ff8800` is "the wrong length": the misleading error `MissingHash` replaces.
- `sed` points the dependency at `../tint`, the changed crate, which still says 0.1.0. That's what the client would get if `tint` published the change as 0.1.1 and the client ran `cargo update`.
- The two errors are the two lints. E0063: the struct literal has no `luma`. E0004: the `match` doesn't cover `MissingHash`.
- rustc's help suggests the arm `&ParseColorError::MissingHash => todo!()`, with `&` because `e` is a reference. The client's own arms leave the `&` out, and match ergonomics, from [[enums-and-patterns]], let them.

## Enums and structs that will grow

Both breaks come from a client knowing every variant and every field. The `#[non_exhaustive]` attribute takes that knowledge away from code outside the crate:

- A `match` on a non-exhaustive enum needs a wildcard arm, `_`, however many variants it names.
- A non-exhaustive struct can't be built with a struct literal, and a pattern that takes one apart needs `..`.

Inside `tint`, nothing changes. Outside, no code can depend on there being no more variants or fields, so adding one breaks nothing. The catch is that adding the attribute breaks the same clients, now:

```console runnable
$ sed -n '/^\/\/\/ Why a string/,/^pub enum/p' src/lib.rs
/// Why a string isn't a color.
#[derive(Debug, PartialEq)]
#[non_exhaustive]
pub enum ParseColorError {
$ cargo semver-checks --baseline-root ../tint-0.1.0
    Building tint v0.1.0 (current)
       Built [   0.096s] (current)
     Parsing tint v0.1.0 (current)
      Parsed [   0.003s] (current)
    Building tint v0.1.0 (baseline)
       Built [   0.089s] (baseline)
     Parsing tint v0.1.0 (baseline)
      Parsed [   0.001s] (baseline)
    Checking tint v0.1.0 -> v0.1.0 (no change; assume minor)
     Checked [   0.012s] 202 checks: 200 pass, 2 fail, 0 warn, 58 skip

--- failure enum_marked_non_exhaustive: enum marked #[non_exhaustive] ---

Description:
A public enum has been marked #[non_exhaustive]. Pattern-matching on it outside of its crate must now include a wildcard pattern like `_`, or it will fail to compile.
        ref: https://doc.rust-lang.org/cargo/reference/semver.html#attr-adding-non-exhaustive
       impl: https://github.com/obi1kenobi/cargo-semver-checks/tree/v0.51.0/src/lints/enum_marked_non_exhaustive.ron

Failed in:
  enum ParseColorError in /home/learner/lab/tint/src/lib.rs:53

--- failure struct_marked_non_exhaustive: struct marked #[non_exhaustive] ---

Description:
A public struct has been marked #[non_exhaustive], which will prevent it from being constructed using a struct literal outside of its crate. It previously had no private fields, so a struct literal could be used to construct it outside its crate.
        ref: https://doc.rust-lang.org/cargo/reference/semver.html#attr-adding-non-exhaustive
       impl: https://github.com/obi1kenobi/cargo-semver-checks/tree/v0.51.0/src/lints/struct_marked_non_exhaustive.ron

Failed in:
  struct Nearest in /home/learner/lab/tint/src/palette.rs:233

     Summary semver requires new major version: 2 major and 0 minor checks failed
    Finished [   1.104s] tint
$ sed -i 's/^version = "0.1.0"/version = "0.2.0"/' Cargo.toml && grep -n '^version' Cargo.toml
3:version = "0.2.0"
$ cargo semver-checks --baseline-root ../tint-0.1.0
    Building tint v0.2.0 (current)
       Built [   1.799s] (current)
     Parsing tint v0.2.0 (current)
      Parsed [   0.002s] (current)
    Building tint v0.1.0 (baseline)
       Built [   0.104s] (baseline)
     Parsing tint v0.1.0 (baseline)
      Parsed [   0.001s] (baseline)
    Checking tint v0.1.0 -> v0.2.0 (major change)
     Checked [   0.000s] 0 checks: 0 pass, 260 skip
     Summary no semver update required
    Finished [   3.443s] tint
$ cargo run -q
error[E0639]: cannot create non-exhaustive struct using struct expression
  --> src/main.rs:15:13
   |
15 |       let n = Nearest {
   |  _____________^
16 | |         index: 0,
17 | |         color: BLACK,
18 | |         distance: 0,
19 | |     };
   | |_____^

error[E0004]: non-exhaustive patterns: `&_` not covered
  --> src/main.rs:5:11
   |
 5 |     match e {
   |           ^ pattern `&_` not covered
   |
note: `ParseColorError` defined here
  --> /home/learner/lab/tint/src/lib.rs:53:1
   |
53 | pub enum ParseColorError {
   | ^^^^^^^^^^^^^^^^^^^^^^^^
   = note: the matched value is of type `&ParseColorError`
   = note: `ParseColorError` is marked as non-exhaustive, so a wildcard `_` is necessary to match exhaustively
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
 7 ~         ParseColorError::BadDigit(_) => "a bad digit",
 8 ~         &_ => todo!(),
   |

Some errors have detailed explanations: E0004, E0639.
For more information about an error, try `rustc --explain E0004`.
error: could not compile `client` (bin "client") due to 2 previous errors
$ cat src/main.rs
use tint::{BLACK, Palette, ParseColorError, Rgb};

fn why(e: &ParseColorError) -> &'static str {
    match e {
        ParseColorError::BadLength(_) => "the wrong length",
        ParseColorError::BadDigit(_) => "a bad digit",
        _ => "something else",
    }
}

fn main() {
    for s in ["", "#ff88", "ff8800", "#ff88zz"] {
        println!("{s:?}: {}", why(&Rgb::from_hex(s).unwrap_err()));
    }
    let p: Palette = [BLACK].into_iter().collect();
    let n = p.nearest(BLACK).unwrap();
    println!("{n:?}");
}
$ cargo run -q
"": something else
"#ff88": the wrong length
"ff8800": something else
"#ff88zz": a bad digit
Nearest { index: 0, color: Rgb { r: 0, g: 0, b: 0 }, distance: 0, luma: Luma(0) }
```

- The two failures from before are gone. With the attribute on, a new variant and a new field are allowed, and the attribute is the break: `enum_marked_non_exhaustive` and `struct_marked_non_exhaustive`. The Cargo Book lists it as a major change, and its advice is to "Mark structs, enums, and enum variants as #[non_exhaustive] when first introducing them, rather than adding #[non_exhaustive] later on."
- So `tint` takes the major release. `sed` sets the version to 0.2.0, and the check becomes `(major change)` with `0 checks: 0 pass, 260 skip`. A major release may break anything, so there's nothing to check.
- The client, against 0.2.0, fails twice. E0639: a non-exhaustive struct can't be built with a struct expression. E0004 again, and now the pattern it's missing is `&_`, and a note says a wildcard is needed because `ParseColorError` is non-exhaustive.
- The fixed client has a `_` arm, and gets its `Nearest` from `Palette::nearest`, the only way to get one now. `""` and `ff8800` are "something else": neither starts with `#`, so both are `MissingHash`.

The `_` arm has a cost. When `tint` adds a variant, the client's `match` still compiles, and the new variant goes to `_`, without the compiler pointing at the `match` that might want an arm for it. That's the right trade for an error type, which grows as a crate finds new ways to fail. It's the wrong one for an enum whose set is complete, like lesson 4's `Order`, which will never get a third direction.

The three kinds of change, the places of the version number before 1.0, the check that compares the two APIs, and the two breaks this lesson has already made:

```diagram semver-ladder
What a release may change, what its number has to say about it, and what cargo-semver-checks answers.
```

## A minor release

With 0.2.0 released, the next variant is a minor change. `from_hex("")` now answers `MissingHash`, which is true and not much help, so an empty string gets its own variant, `Empty`, checked first, with the message `expected a color like #ff8800, found nothing`. The baseline is a new copy, of 0.2.0, and the version 0.2.1:

```console runnable
$ mkdir ../tint-0.2.0 && cp -r Cargo.toml src examples ../tint-0.2.0/
$ sed -n '/^pub enum ParseColorError/,/^}/p' src/lib.rs
pub enum ParseColorError {
    /// It's empty.
    Empty,
    /// It doesn't start with `#`.
    MissingHash,
    /// It isn't 7 characters long, `#` and six hex digits; holds its length.
    BadLength(usize),
    /// It has a character that isn't a hex digit.
    BadDigit(char),
}
$ sed -n '/pub fn from_hex/,/MissingHash)?;/p' src/lib.rs
    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
        if s.is_empty() {
            return Err(ParseColorError::Empty);
        }
        let digits = s.strip_prefix('#').ok_or(ParseColorError::MissingHash)?;
$ sed -i 's/^version = "0.2.0"/version = "0.2.1"/' Cargo.toml && grep -n '^version' Cargo.toml
3:version = "0.2.1"
$ cargo semver-checks --baseline-root ../tint-0.2.0
    Building tint v0.2.1 (current)
       Built [   1.858s] (current)
     Parsing tint v0.2.1 (current)
      Parsed [   0.002s] (current)
    Building tint v0.2.0 (baseline)
       Built [   1.782s] (baseline)
     Parsing tint v0.2.0 (baseline)
      Parsed [   0.002s] (baseline)
    Checking tint v0.2.0 -> v0.2.1 (minor change)
     Checked [   0.012s] 202 checks: 202 pass, 58 skip
     Summary no semver update required
    Finished [   4.692s] tint
$ cargo run -q
"": something else
"#ff88": the wrong length
"ff8800": something else
"#ff88zz": a bad digit
Nearest { index: 0, color: Rgb { r: 0, g: 0, b: 0 }, distance: 0, luma: Luma(0) }
```

- `(minor change)`: 0.2.0 to 0.2.1 is a minor release, by the 0.x rule. All 202 checks for changes that need a major one pass.
- The client builds unchanged, `_` arm and all. `""` is still "something else", now as `Empty`.

## Sealed traits

`GplWriter`'s `Debug` from lesson 5 shows its state with `type_name::<S>()`, whose text isn't guaranteed. A trait can give each state a name instead: `State`, with a constant `NAME`, implemented for `Header` and `Colors`, and `Debug` prints `S::NAME`.

As an ordinary public trait, `State` could be implemented by any crate, for its own types, and each of those impls is code `tint` could break. Adding a constant or a method without a default is a major change, because every impl outside the crate lacks it. Nothing outside `tint` needs to implement `State`: only `tint` makes `GplWriter`s, in the two states it defines. So C-SEALED applies: seal it, and only `tint` can implement it:

```console runnable
$ sed -n '/^mod sealed/,/^impl State for Colors/p' src/gpl.rs
mod sealed {
    pub trait Sealed {}
}

/// A state a [`GplWriter`] can be in: [`Header`] or [`Colors`]. Sealed: no other crate can
/// implement it, so `tint` can add to it without breaking anyone.
pub trait State: sealed::Sealed {
    /// The state's name, as the writer's `Debug` shows it.
    const NAME: &'static str;
}

impl sealed::Sealed for Header {}
impl sealed::Sealed for Colors {}

impl State for Header {
    const NAME: &'static str = "Header";
}

impl State for Colors {
$ sed -n '/^impl<W, S: State> fmt::Debug/,/^}/p' src/gpl.rs
impl<W, S: State> fmt::Debug for GplWriter<W, S> {
    /// Shows the state, by its name, and not `out`, which needn't implement `Debug`.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GplWriter")
            .field("state", &S::NAME)
            .finish_non_exhaustive()
    }
}
$ cargo run -q --example debug
Palette { name: "", colors: [] }
Iter(Iter([]))
Channels(0x0) Luma(0)
GplWriter { state: "Header", .. }
GplWriter {
    state: "Colors",
    ..
}
$ cargo semver-checks --baseline-root ../tint-0.2.0
    Building tint v0.2.1 (current)
       Built [   0.097s] (current)
     Parsing tint v0.2.1 (current)
      Parsed [   0.002s] (current)
    Building tint v0.2.0 (baseline)
       Built [   0.086s] (baseline)
     Parsing tint v0.2.0 (baseline)
      Parsed [   0.002s] (baseline)
    Checking tint v0.2.0 -> v0.2.1 (minor change)
     Checked [   0.012s] 202 checks: 202 pass, 58 skip
     Summary no semver update required
    Finished [   1.180s] tint
$ tail -n 6 src/main.rs

struct Mine;

impl tint::gpl::State for Mine {
    const NAME: &'static str = "mine";
}
$ cargo build -q
error[E0277]: the trait bound `Mine: gpl::sealed::Sealed` is not satisfied
  --> src/main.rs:22:27
   |
22 | impl tint::gpl::State for Mine {
   |                           ^^^^ unsatisfied trait bound
   |
help: the trait `gpl::sealed::Sealed` is not implemented for `Mine`
  --> src/main.rs:20:1
   |
20 | struct Mine;
   | ^^^^^^^^^^^
help: the following other types implement trait `gpl::sealed::Sealed`
  --> /home/learner/lab/tint/src/gpl.rs:28:1
   |
28 | impl sealed::Sealed for Header {}
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `Header`
29 | impl sealed::Sealed for Colors {}
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `Colors`
note: required by a bound in `State`
  --> /home/learner/lab/tint/src/gpl.rs:23:18
   |
23 | pub trait State: sealed::Sealed {
   |                  ^^^^^^^^^^^^^^ required by this bound in `State`
   = note: `State` is a "sealed trait", because to implement it you also need to implement `tint::gpl::sealed::Sealed`, which is not accessible; this is usually done to force you to use one of the provided types that already implement it
   = help: the following types implement the trait:
             tint::gpl::Header
             tint::gpl::Colors

For more information about this error, try `rustc --explain E0277`.
error: could not compile `client` (bin "client") due to 1 previous error
```

- `mod sealed` is private to the `gpl` module, so no other crate can name `sealed::Sealed`. The trait in it is `pub`, so that it can appear in the bounds of the public `State`.
- `State: sealed::Sealed` makes `Sealed` a supertrait: a type implements `State` only if it implements `Sealed`, and only `tint` can write that impl. "The empty private Sealed supertrait cannot be named by downstream crates, so we are guaranteed that implementations of Sealed (and therefore TheTrait) only exist in the current crate."
- `State`'s doc comment says it's sealed, as the guideline asks, so nobody spends time trying to implement it.
- The `Debug` impl's `S: State` bound is on the impl, not on the struct: `GplWriter<W, S>` itself has no bounds.
- The `debug` example prints `"Header"` and `"Colors"`, and cargo-semver-checks passes 0.2.1 as a minor release: a new public trait is a new item.
- The client tries `impl tint::gpl::State for Mine` and gets E0277, `Mine: gpl::sealed::Sealed` not satisfied. rustc knows the pattern: its note calls `State` a sealed trait, and says the supertrait it needs isn't accessible.

Sealing lets `tint` add to `State` in a minor release, because it owns every impl. It doesn't free `tint` to take things away: "Note that removing a public method or changing the signature of a public method in a sealed trait are still breaking changes." Code outside the crate can't implement them, but it can still use them.

The struct without bounds is C-STRUCT-BOUNDS. `W: Write` is on the impls whose methods write, and `S: State` on the one impl that needs a name. Had the struct said `GplWriter<W: Write, S: State>`, every impl, and every type that holds a `GplWriter`, would have to repeat both bounds, and adding a bound to the struct later would break them all: "Generally speaking, adding a trait bound to a data structure is a breaking change because every consumer of that structure will need to start satisfying the additional bound." The guideline lists the bounds never to put on a struct, starting with the derivable ones, `Clone`, `PartialEq`, `Debug`, `Default`, because a derive puts the bound on its own impl. It calls bounds like `Write` "a grey area": they say what the type is for, and limit what it can be used for later.

## Private fields and newtypes

C-STRUCT-PRIVATE: "Making a field public is a strong commitment: it pins down a representation choice, and prevents the type from providing any validation or maintaining any invariants on the contents of the field, since clients can mutate it arbitrarily."

`Rgb`'s public fields are the kind the guideline allows: "Public fields are most appropriate for struct types in the C spirit: compound, passive data structures." Any three levels are a color, so there's nothing to check, and the fields are the representation, so there's nothing to hide. `Nearest` is different. Its fields are computed together, and `luma` and `distance` follow from `color`, so a caller that sets one makes the rest wrong. And each public field promises its name and type for as long as the major version lasts. The practice makes them private, behind methods, in 0.3.0. The Cargo Book notes that a struct with a private field can't be built with a struct literal "regardless of whether #[non_exhaustive] is used", so after that, the attribute does nothing more for `Nearest`.

C-NEWTYPE-HIDE is why `Palette::iter`, since lesson 1, returns `Iter<'_>`, a struct around `std::slice::Iter`, and not the slice iterator itself. If the palette kept its colors in another collection, `Iter` would wrap that one's iterator, and callers wouldn't notice. "Aside from simplifying the signature, this use of newtypes allows us to promise less to the client." `-> impl Iterator<Item = &Rgb>` would hide the type too, more briefly, but callers couldn't name it, to store one in a struct, and it would promise only the traits it lists. The guideline's warning: "returning an iterator that impls Debug or Clone or some combination of the other iterator extension traits can be problematic." The practice adds a second iterator, `Lumas`, as a newtype.

## What a stable crate needs

The Necessities chapter has two guidelines for a crate at 1.0 or ready for it. C-STABLE: "A crate cannot be stable (>=1.0.0) without all of its public dependencies being stable." A public dependency is one whose types or traits show up in the crate's own API. A new major version of it changes those types, so the crate's API changes with it, and the crate needs a new major version too. If that dependency is at 0.x, its major versions can come often. And "Be careful because public dependencies can sneak in at unexpected places": the chapter's example is a `From<other_crate::Error>` impl on the crate's own error type, which puts `other_crate` into the API through the impl.

C-PERMISSIVE: the Rust project's own code is licensed as MIT or Apache 2.0, at the user's choice, and crates that want to be usable wherever Rust is "are recommended to do the same", with `license = "MIT OR Apache-2.0"` in `Cargo.toml` and the two license texts beside it. A crate's dependencies' licenses apply to whoever ships it, so "a permissively-licensed crate should generally only depend on permissively-licensed crates."

`tint` has two public dependencies, bitflags, since `Channels` is a bitflags type, and serde, behind the `serde` feature, since `Rgb` implements its traits. And it has no license yet:

```console runnable
$ cargo tree -e normal --depth 1 --all-features
tint v0.2.1 (/home/learner/lab/tint)
├── bitflags v2.13.2
└── serde v1.0.229
$ cargo package --list --allow-dirty | head -n 5
warning: manifest has no description, license, license-file, documentation, homepage or repository
  |
  = note: see https://doc.rust-lang.org/cargo/reference/manifest.html#package-metadata for more info
Cargo.lock
Cargo.toml
Cargo.toml.orig
clippy.toml
examples/average.rs
$ sed -n '1,7p' Cargo.toml
[package]
name = "tint"
version = "0.2.1"
edition = "2024"
description = "Colors as red, green and blue levels, and named palettes of them."
license = "MIT OR Apache-2.0"

$ cargo package --list --allow-dirty | head -n 5
warning: manifest has no documentation, homepage or repository
  |
  = note: see https://doc.rust-lang.org/cargo/reference/manifest.html#package-metadata for more info
Cargo.lock
Cargo.toml
Cargo.toml.orig
clippy.toml
examples/average.rs
```

- `cargo tree -e normal --depth 1 --all-features` lists the direct dependencies, with every feature on so serde shows up. bitflags is at 2.13.2 and serde at 1.0.229: both past 1.0, so neither stops `tint` from reaching it.
- `cargo package --list` lists the files that `cargo package` would put in the `.crate` file, without building anything; `--allow-dirty` lets it run on a repository with changes that aren't committed. `Cargo.toml.orig` is the manifest as written; `Cargo.toml` in the package is the one Cargo rewrites for publishing.
- The warning names the metadata that's missing. crates.io refuses a crate without a description and a license, and [[cargo-in-depth]] published one with both, to the sandbox's registry.
- With `description` and `license`, the warning shrinks to the three links, for the crate's page on crates.io, which `tint` has nowhere to point yet.

```console runnable
$ cargo fmt --check && cargo clippy -q --all-targets -- -W missing_debug_implementations && cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`cargo fmt --check`, clippy and the tests all pass, as each lesson has left them.
## Check yourself

```quiz
id: zero-x-minor
question: "A client depends on `tint = \"0.2.0\"`. Which of these releases can its `cargo update` pick up?"
options:
  - text: "0.2.1, but not 0.3.0: before 1.0, the second number is the major one"
    correct: true
  - text: "Both: they share the major version, 0"
    why: "Cargo shifts the meanings one place for 0.x versions. 0.2 to 0.3 is a major release, and a caret requirement doesn't cross one."
  - text: "Neither: `0.2.0` matches exactly that version"
    why: "A plain version is a caret requirement, `^0.2.0`, which matches anything from 0.2.0 up to, not including, 0.3.0."
explain: "That's why `tint` went to 0.2.0 for `#[non_exhaustive]`, and to 0.2.1 for the `Empty` variant: a client on `\"0.2.0\"` gets the second and not the first."
```

```quiz
id: lints-replaced
question: "After `#[non_exhaustive]` went on `ParseColorError`, cargo-semver-checks stopped reporting `enum_variant_added` for `MissingHash`. Why?"
options:
  - text: "On a non-exhaustive enum a new variant breaks no one; the attribute itself is the break, and `enum_marked_non_exhaustive` reported that"
    correct: true
  - text: "The tool reports one failure per enum"
    why: "It reports every lint that fails. The variant stopped failing because it stopped being a break, against an enum that's non-exhaustive now."
  - text: "The variant was removed when the attribute went on"
    why: "`MissingHash` stayed. The client's `ff8800` still came back as it, through the `_` arm."
explain: "The lint is for a variant added \"on exhaustive enum\". Either way the release was major, and the attribute means the next variant, `Empty`, needed only 0.2.1."
```

```quiz
id: wildcard-cost
question: "What does a client give up when an enum it matches on is `#[non_exhaustive]`?"
options:
  - text: "When the crate adds a variant, the client's `match` still compiles and sends it to `_`, so the compiler no longer points at the code that might need a new arm"
    correct: true
  - text: "It can't match on the variants by name any more"
    why: "It can. The client still had arms for `BadLength` and `BadDigit`; it only needed a `_` as well."
  - text: "Matching gets slower, because `_` is checked at run time"
    why: "A `match` compiles the same way with a wildcard arm. The cost is in what the compiler can tell the client, not in speed."
explain: "That's why the attribute suits types that grow, like error enums, and not enums whose set is fixed, like `Order`."
```

```quiz
id: sealed-how
question: "What stops another crate from implementing `tint::gpl::State`?"
options:
  - text: "`State` has the supertrait `sealed::Sealed`, in a private module, so no other crate can name it to implement it"
    correct: true
  - text: "`State` has a constant, and traits with constants can't be implemented outside their crate"
    why: "Any crate can implement a trait with constants, by giving each a value. The client's `impl` did that, and failed on the supertrait."
  - text: "The `#[non_exhaustive]` attribute on the trait"
    why: "`#[non_exhaustive]` goes on structs, enums and variants, not traits. Sealing is done with a supertrait."
explain: "rustc's E0277 said `Mine` doesn't implement `Sealed`, and its note named the pattern: the supertrait isn't accessible from outside."
```

```quiz
id: sealed-change
question: "Which change to the sealed `State` trait still needs a major release?"
options:
  - text: "Removing `NAME`, since code outside `tint` can still use it, as `S::NAME`"
    correct: true
  - text: "Adding a constant without a default, like `const LETTER: char;`"
    why: "That's what sealing makes minor: every impl is in `tint`, and `tint` adds the constant to each in the same release."
  - text: "Implementing it for a third state type inside `tint`"
    why: "A new impl of a sealed trait is a new item for callers, a minor change. No client impl can conflict with it."
explain: "\"Note that removing a public method or changing the signature of a public method in a sealed trait are still breaking changes.\" Sealing stops other crates implementing the trait, not using it."
```

```quiz
id: struct-bounds
question: "Why does `GplWriter<W, S>` have no bounds, with `S: State` only on its `Debug` impl?"
options:
  - text: "A bound on the struct would have to be repeated by every impl and every type holding a writer, and adding one later would break them"
    correct: true
  - text: "Structs can't have trait bounds"
    why: "They can: `struct GplWriter<W: Write, S: State>` compiles. The guideline says not to, for derivable traits especially."
  - text: "Bounds on structs make the program slower"
    why: "Bounds are checked at compile time and cost nothing when the program runs. The cost is to the API's users."
explain: "C-STRUCT-BOUNDS: \"adding a trait bound to a data structure is a breaking change because every consumer of that structure will need to start satisfying the additional bound.\" On an impl, a bound limits only that impl."
```

```quiz
id: public-dependency
question: "`tint` 1.0 adds `impl From<other::Error> for ParseColorError`, where `other` is at 0.4. What has it done, by C-STABLE?"
options:
  - text: "Made `other` a public dependency, so `tint` would need a major release whenever `other` releases 0.5"
    correct: true
  - text: "Nothing: an impl isn't part of the public API"
    why: "A public impl between public types is part of the API: clients can call `.into()` with it. The guideline's own example is this `From` impl."
  - text: "Made `tint` depend on every version of `other`"
    why: "Cargo still resolves one version for the requirement. The trouble is that `other`'s next major version changes a type in `tint`'s API."
explain: "\"Be careful because public dependencies can sneak in at unexpected places.\" A crate whose API uses a 0.x crate's types can't promise more stability than that crate does."
```

```quiz
id: major-skips
question: "With the version at 0.2.0 and the baseline at 0.1.0, cargo-semver-checks ran `0 checks: 0 pass, 260 skip`. Why?"
options:
  - text: "0.1.0 to 0.2.0 is a major release, which may break anything, so no lint has anything to report"
    correct: true
  - text: "The baseline was out of date and had to be rebuilt"
    why: "It built the baseline as before. The release type decides which lints run, and a major release needs none."
  - text: "`#[non_exhaustive]` turns the checks off"
    why: "With the attribute on and the version at 0.1.0, two checks failed. The version change is what skipped them."
explain: "At 0.1.0 it ran 202 checks and skipped 58, the lints for changes that need only a minor release. A major release skips all 260."
```
## Practice

```task
id: nearest-private
title: Private fields, and the release they need
goal: |
  `#[non_exhaustive]` lets `tint` add fields to `Nearest`, but its four fields are still public, so each is a promise: a client can read `n.distance`, and renaming it or changing its type breaks them. Private fields promise nothing. In `~/lab/tint`'s `src/palette.rs`:

  - Make `Nearest`'s fields private.
  - Give `Nearest` a method for each, `index()`, `color()`, `distance()` and `luma()`, that takes `&self` and returns the field's value.

  Taking fields away is a breaking change, so give the release a new version in `Cargo.toml`: the smallest one that `cargo semver-checks --baseline-root ../tint-0.2.1` accepts. The setup left a copy of the 0.2.1 release in `~/lab/tint-0.2.1` to check against.
hints:
  - "A field without `pub` is private to its module, `palette`, so `nearest()` can still build a `Nearest` with a struct literal. Code outside the module, examples and other crates included, can't."
  - "The methods are one line each, like `pub fn index(&self) -> usize { self.index }`. Every field's type is `Copy`, so each returns a copy."
  - "In a 0.x release the second number is the major one: after 0.2.1, a breaking change is 0.3.0."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 11
  [ -e /home/learner/lab/tint-0.2.1/Cargo.toml ] || { mkdir -p /home/learner/lab/tint-0.2.1 && cd /home/learner/lab/tint && cp -r Cargo.toml src examples /home/learner/lab/tint-0.2.1/; }
checks:
  - name: "The methods return the fields"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Palette, Rgb, WHITE};

      fn main() {
          let p: Palette = [BLACK, WHITE].into_iter().collect();
          let n = p.nearest(Rgb::from([250, 250, 250])).unwrap();
          println!("{} {} {} {}", n.index(), n.color(), n.distance(), n.luma());
      }
      RS
    expect: "1 #ffffff 75 255"
    timeout: 120
  - name: "The fields are private to the crate's users"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      mkdir -p ../client/src
      printf '[package]\nname = "client"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ntint = { path = "../tint" }\n' > ../client/Cargo.toml
      cat > ../client/src/main.rs <<'RS'
      use tint::{BLACK, Palette};

      fn main() {
          let p: Palette = [BLACK].into_iter().collect();
          let n = p.nearest(BLACK).unwrap();
          println!("{} {} {} {:?}", n.index, n.color, n.distance, n.luma);
      }
      RS
      cd ../client
      private=$(cargo build --offline -q --target-dir $T 2>&1 | grep -o 'field `[a-z]*` of struct `Nearest` is private' | cut -d'`' -f2 | sort -u | xargs)
      echo "private: $private"
    expect: "private: color distance index luma"
    timeout: 120
  - name: "cargo-semver-checks accepts the new version"
    run: |
      @include shared/tint-check.sh
      [ -f /home/learner/lab/tint-0.2.1/Cargo.toml ] || { echo "there is no ~/lab/tint-0.2.1/Cargo.toml to check against"; exit 0; }
      tint_copy || exit 0
      cargo semver-checks --baseline-root /home/learner/lab/tint-0.2.1 2>&1 | grep -E '^ *(Checking|Summary) ' | awk '{ $1 = $1; printf "%s%s", (NR > 1 ? " / " : ""), $0 } END { print "" }'
    expect: "Checking tint v0.2.1 -> v0.3.0 (major change) / Summary no semver update required"
    timeout: 240
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings -W missing_debug_implementations 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  sed -i '/^pub struct Nearest {$/,/^}$/s/^    pub /    /' src/palette.rs
  cat >> src/palette.rs <<'RS'

  impl Nearest {
      /// Where the color is in the palette.
      pub fn index(&self) -> usize {
          self.index
      }

      /// The color.
      pub fn color(&self) -> Rgb {
          self.color
      }

      /// How far it is from the target, squared: the sum of the squares of the three levels'
      /// differences.
      pub fn distance(&self) -> u32 {
          self.distance
      }

      /// How bright the color looks.
      pub fn luma(&self) -> Luma {
          self.luma
      }
  }
  RS
  sed -i 's/^version = "0.2.1"$/version = "0.3.0"/' Cargo.toml
  cargo semver-checks --baseline-root ../tint-0.2.1
```

```task
id: palette-lumas
title: An iterator with a name
goal: |
  `Palette::iter` returns `Iter<'_>`, a newtype around the slice's iterator, so `tint` can change what's inside without changing the signature. Do the same for a new method, in `~/lab/tint`'s `src/palette.rs`:

  - `pub struct Lumas<'a>`, holding the slice's iterator in a private field, deriving `Clone` and `Debug`.
  - `impl Iterator for Lumas<'_>`, whose items are each color's `Luma`, in order.
  - `Palette::lumas(&self) -> Lumas<'_>`.

  `-> impl Iterator<Item = Luma>` would hide the type too, but a caller couldn't name it, to keep one in a struct's field, and it would promise only what the signature says: not `Clone`, and not `Debug`.
hints:
  - "`self.colors.iter()` is a `std::slice::Iter<'_, Rgb>`, and `Rgb::luma` takes `&self`, so `self.0.next().map(Rgb::luma)` is the next item."
  - "Deriving `Clone` and `Debug` on a newtype needs them on the field, and the slice's iterator has both."
  - "`tint::palette::Lumas` must be public for a caller to name it: `palette` is a public module, so a `pub struct` there is."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 11
checks:
  - name: "`lumas` yields each color's luma, as a type a caller can name"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::palette::Lumas;
      use tint::{BLACK, Palette, Rgb, WHITE};

      struct Held<'a> {
          lumas: Lumas<'a>,
      }

      fn main() {
          let p: Palette = [BLACK, Rgb::from([255, 136, 0]), WHITE].into_iter().collect();
          let held = Held { lumas: p.lumas() };
          let all: Vec<String> = held.lumas.map(|l| l.to_string()).collect();
          println!("{}", all.join(" "));
      }
      RS
    expect: "0 156 255"
    timeout: 120
  - name: "`Lumas` is `Clone` and `Debug`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Palette, WHITE};

      fn main() {
          let p: Palette = [BLACK, WHITE, BLACK].into_iter().collect();
          let mut a = p.lumas();
          a.next();
          let b = a.clone();
          let shown = format!("{:?}", p.lumas());
          println!("{} {} {}", a.count(), b.count(), shown.starts_with("Lumas"));
      }
      RS
    expect: "2 2 true"
    timeout: 120
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings -W missing_debug_implementations 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  cat >> src/palette.rs <<'RS'

  /// An iterator over how bright a palette's colors look, from [`Palette::lumas`].
  #[derive(Clone, Debug)]
  pub struct Lumas<'a>(std::slice::Iter<'a, Rgb>);

  impl Iterator for Lumas<'_> {
      type Item = Luma;
      fn next(&mut self) -> Option<Luma> {
          self.0.next().map(Rgb::luma)
      }
  }

  impl Palette {
      /// How bright each color looks, in order.
      pub fn lumas(&self) -> Lumas<'_> {
          Lumas(self.colors.iter())
      }
  }
  RS
  cargo clippy --all-targets -- -W missing_debug_implementations
```
