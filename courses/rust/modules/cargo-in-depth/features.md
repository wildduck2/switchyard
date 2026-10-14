---
id: features
title: "Features"
summary: "A feature is a name in `Cargo.toml` that turns code on: `#[cfg(feature = \"...\")]` keeps an item out of the build unless someone enables it. This lesson writes a library with features, enables them from a dependent package and from the command line, makes some of them default and then turns those off, gives an example a feature it requires, and makes a dependency optional, behind a feature of its own name. Last, unification: one build of a crate gets every feature anyone in the build asked for, and `cargo tree -e features` shows who asked."
minutes: 40
objectives:
  - "Define features in `[features]`, gate code with `#[cfg(feature = \"...\")]`, and make one feature enable others"
  - "Enable a dependency's features in `Cargo.toml` and with `cargo add --features`"
  - "Set default features, and turn them off with `default-features = false` and `--no-default-features`"
  - "Use `--features`, `--all-features` and `required-features`"
  - "Make a dependency optional, and name the feature that enables it with `dep:`"
  - "Explain feature unification, and find who enables a feature with `cargo tree -e features -i`"
sources:
  - title: The Cargo Book, Features
    url: https://doc.rust-lang.org/cargo/reference/features.html
  - title: The Cargo Book, cargo tree
    url: https://doc.rust-lang.org/cargo/commands/cargo-tree.html
  - title: The Cargo Book, Dependency Resolution, Features
    url: https://doc.rust-lang.org/cargo/reference/resolver.html#features
  - title: The Cargo Book, cargo add
    url: https://doc.rust-lang.org/cargo/commands/cargo-add.html
resources:
  - title: The Cargo Book, Features Examples
    url: https://doc.rust-lang.org/cargo/reference/features-examples.html
    kind: guide
    note: "How real crates use features: minimal default sets, `std` features for no_std crates, renaming dependencies, proc-macros behind features."
  - title: The Cargo Book, SemVer Compatibility, Cargo
    url: https://doc.rust-lang.org/cargo/reference/semver.html#cargo
    kind: reference
    note: "Which feature changes are safe in a minor release, adding a feature, and which aren't, removing one or moving code behind one."
---

## Defining features

The Cargo Book: "Cargo “features” provide a mechanism to express conditional compilation and optional dependencies." A library, `swatch`, with three features in `[features]`, and code that only compiles when they're on:

```console runnable
$ cargo new --lib swatch
    Creating library `swatch` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "swatch"
version = "0.1.0"
edition = "2024"

[features]
hex = []
css = ["hex"]
names = []

[dependencies]
$ cat src/lib.rs
//! Colors, with extras behind features.

/// A color as red, green and blue.
#[derive(Debug, Clone, Copy)]
pub struct Color(pub u8, pub u8, pub u8);

#[cfg(feature = "hex")]
impl Color {
    /// The color as #rrggbb.
    pub fn hex(&self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.0, self.1, self.2)
    }
}

#[cfg(feature = "css")]
impl Color {
    /// The color as a CSS declaration.
    pub fn css(&self) -> String {
        format!("color: {};", self.hex())
    }
}

/// A color by its name.
#[cfg(feature = "names")]
pub fn named(name: &str) -> Option<Color> {
    match name {
        "red" => Some(Color(255, 0, 0)),
        "teal" => Some(Color(0, 128, 128)),
        _ => None,
    }
}

/// The features this build of swatch has.
pub fn features() -> Vec<&'static str> {
    let mut on = Vec::new();
    if cfg!(feature = "hex") {
        on.push("hex");
    }
    if cfg!(feature = "css") {
        on.push("css");
    }
    if cfg!(feature = "names") {
        on.push("names");
    }
    on
}
$ cargo build
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
$ cargo build -v --features css 2>&1 | grep -o -E -- "--(check-)?cfg '[^']*'"
--cfg 'feature="css"'
--cfg 'feature="hex"'
--check-cfg 'cfg(docsrs,test)'
--check-cfg 'cfg(feature, values("css", "hex", "names"))'
```

- Each feature is a name and a list of what it turns on. `hex = []` and `names = []` turn on nothing else. `css = ["hex"]` turns on `hex` too: `css()` calls `hex()`, so it can't work without it.
- `#[cfg(feature = "hex")]` keeps the `impl` block after it out of the build unless `hex` is on. `cfg!(feature = "hex")`, the macro, is `true` or `false`, and `features()` uses it to say which ones this build has.
- `cargo build` built `swatch` with no features: "By default, all features are disabled unless explicitly enabled."
- `--features css` turned on `css`, and `css` turned on `hex`: "Cargo sets features in the package using the rustc --cfg flag". `cargo build -v` prints each rustc command, and the `grep` kept its flags: `--cfg 'feature="css"'` and `--cfg 'feature="hex"'`.
- `--check-cfg 'cfg(feature, values("css", "hex", "names"))'` tells rustc which features exist, so it warns about a `cfg(feature = "...")` with a name that isn't one.

## Enabling a dependency's features

`poster`, a program that uses `swatch` from its folder, a path dependency:

```console runnable
$ cargo new poster
    Creating binary (application) `poster` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add --path ../swatch
      Adding swatch (local) to dependencies
             Features:
             - css
             - hex
             - names
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cat src/main.rs
use swatch::Color;

fn main() {
    let teal = Color(0, 128, 128);
    println!("{teal:?} is {}", teal.hex());
}
$ cargo build
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
error[E0599]: no method named `hex` found for struct `Color` in the current scope
 --> src/main.rs:5:37
  |
5 |     println!("{teal:?} is {}", teal.hex());
  |                                     ^^^ method not found in `Color`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `poster` (bin "poster") due to 1 previous error
$ cargo add --path ../swatch --features hex
      Adding swatch (local) to dependencies
             Features:
             + hex
             - css
             - names
$ grep '^swatch' Cargo.toml
swatch = { version = "0.1.0", path = "../swatch", features = ["hex"] }
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/poster`
Color(0, 128, 128) is #008080
```

- `cargo add` listed `swatch`'s features under `Features:`, with `-` for off. `poster` asked for none.
- `teal.hex()` didn't compile: without `hex`, `swatch` has no method `hex`, `no method named `hex` found for struct `Color``.
- `cargo add --path ../swatch --features hex` changed the line it wrote: `features = ["hex"]`. "Features of dependencies can be enabled within the dependency declaration." `+ hex` in the list, and `Color(0, 128, 128) is #008080`.
- `version = "0.1.0"` next to `path`: `cargo add` writes both for a path dependency, as lesson 2 did.

## A feature that enables another

`css` turns on `hex`:

```console runnable
$ cargo add --path ../swatch --features css
      Adding swatch (local) to dependencies
             Features:
             + css
             + hex
             - names
$ grep '^swatch' Cargo.toml
swatch = { version = "0.1.0", path = "../swatch", features = ["css", "hex"] }
$ cat src/main.rs
use swatch::Color;

fn main() {
    let teal = Color(0, 128, 128);
    println!("{teal:?} is {}, or {}", teal.hex(), teal.css());
}
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/poster`
Color(0, 128, 128) is #008080, or color: #008080;
$ cargo tree -e features
poster v0.1.0 (/home/learner/lab/poster)
├── swatch feature "css"
│   ├── swatch v0.1.0 (/home/learner/lab/swatch)
│   └── swatch feature "hex"
│       └── swatch v0.1.0 (/home/learner/lab/swatch)
├── swatch feature "default"
│   └── swatch v0.1.0 (/home/learner/lab/swatch)
└── swatch feature "hex" (*)
$ cargo tree -f '{p} {f}'
poster v0.1.0 (/home/learner/lab/poster) 
└── swatch v0.1.0 (/home/learner/lab/swatch) css,hex
```

- `cargo add --features css` added `css` to the features already there: `features = ["css", "hex"]`. `css` alone would turn on `hex` as well.
- `cargo tree -e features` shows the features as nodes in the tree: `poster` enables `swatch feature "css"`, which enables `swatch feature "hex"`. `(*)` marks a part it already showed.
- `swatch feature "default"`: `poster` asks for `swatch`'s default features, as every dependency does unless it says otherwise. `swatch` doesn't have a `default` yet, so it turns on nothing.
- `cargo tree -f '{p} {f}'` prints each package, `{p}`, with the features it's built with, `{f}`: `swatch` with `css,hex`.

## Default features

`default` is the feature that's on unless someone turns it off:

```console runnable
$ sed -i 's/^\[features\]$/[features]\ndefault = ["names"]/' ../swatch/Cargo.toml && sed -n '/^\[features\]/,$p' ../swatch/Cargo.toml
[features]
default = ["names"]
hex = []
css = ["hex"]
names = []

[dependencies]
$ cat src/main.rs
fn main() {
    let teal = swatch::named("teal").unwrap();
    println!("{teal:?} is {}", teal.css());
}
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/poster`
Color(0, 128, 128) is color: #008080;
$ cargo tree -f '{p} {f}'
poster v0.1.0 (/home/learner/lab/poster) 
└── swatch v0.1.0 (/home/learner/lab/swatch) css,default,hex,names
$ cargo add --path ../swatch --no-default-features
      Adding swatch (local) to dependencies
             Features:
             + css
             + hex
             - names
$ grep '^swatch' Cargo.toml
swatch = { version = "0.1.0", path = "../swatch", features = ["css", "hex"], default-features = false }
$ cargo build
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
error[E0425]: cannot find function `named` in crate `swatch`
  --> src/main.rs:2:24
   |
 2 |     let teal = swatch::named("teal").unwrap();
   |                        ^^^^^ not found in `swatch`
   |
note: found an item that was configured out
  --> /home/learner/lab/swatch/src/lib.rs:25:8
   |
24 | #[cfg(feature = "names")]
   |       ----------------- the item is gated behind the `names` feature
25 | pub fn named(name: &str) -> Option<Color> {
   |        ^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `poster` (bin "poster") due to 1 previous error
$ cargo add --path ../swatch --features names
      Adding swatch (local) to dependencies
             Features:
             + css
             + hex
             + names
$ grep '^swatch' Cargo.toml
swatch = { version = "0.1.0", path = "../swatch", features = ["css", "hex", "names"], default-features = false }
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/poster`
Color(0, 128, 128) is color: #008080;
```

- `default = ["names"]`: "When the package is built, the default feature is enabled which in turn enables the listed features." `poster` asked for no `names`, and `swatch::named` worked.
- `cargo add --no-default-features` wrote `default-features = false` on the line, and `named` was gone. rustc found the reason: `note: found an item that was configured out`, `the item is gated behind the `names` feature`.
- `--features names` turned on `names` itself, and now `poster` says in `Cargo.toml` every feature it uses.
- The Cargo Book on choosing defaults: "Another issue is that it can be a SemVer incompatible change to remove a feature from the default set, so you should be confident that you will keep those features."

## Features on the command line

In `swatch`'s folder, the flags pick the features of the package being built:

```console runnable
$ cargo tree -f '{p} {f}'
swatch v0.1.0 (/home/learner/lab/swatch) default,names
$ cargo tree -f '{p} {f}' --no-default-features
swatch v0.1.0 (/home/learner/lab/swatch) 
$ cargo tree -f '{p} {f}' --no-default-features --features css
swatch v0.1.0 (/home/learner/lab/swatch) css,hex
$ cargo tree -f '{p} {f}' --all-features
swatch v0.1.0 (/home/learner/lab/swatch) css,default,hex,names
$ cargo build --features nope
error: the package 'swatch' does not contain this feature: nope
help: there is a similarly named feature: names
$ cat examples/card.rs
fn main() {
    let red = swatch::Color(255, 0, 0);
    println!(".card {{ {} }}", red.css());
}
$ printf '\n[[example]]\nname = "card"\nrequired-features = ["css"]\n' >> Cargo.toml && tail -3 Cargo.toml
[[example]]
name = "card"
required-features = ["css"]
$ cargo run --example card
error: target `card` in package `swatch` requires the features: `css`
Consider enabling them by passing, e.g., `--features="css"`
$ cargo run --example card --features css
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/examples/card`
.card { color: #ff0000; }
```

- Plain: `default,names`. `--no-default-features`: nothing. `--no-default-features --features css`: `css,hex`. `--all-features`: every feature it has.
- `--features nope`: `the package 'swatch' does not contain this feature: nope`, and a guess: `there is a similarly named feature: names`.
- `required-features` on a target, here the example `card`, which calls `css()`: "The required-features field can be used to disable specific Cargo targets if a feature is not enabled." `cargo run --example card` said which features it needs and how to pass them, and ran with them.

## Optional dependencies

"Dependencies can be marked “optional”, which means they will not be compiled by default." `swatch` gets a function that looks a color up in sy-palette, and sy-palette as an optional dependency:

```console runnable
$ cargo add sy-palette@1 --registry sy --optional
    Updating `sy` index
      Adding sy-palette v1 to optional dependencies
      Adding feature `sy-palette`
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`) (available: v2.0.0)
$ grep '^sy-palette' Cargo.toml
sy-palette = ["dep:sy-palette"]
sy-palette = { version = "1", registry = "sy", optional = true }
$ cat >> src/lib.rs <<'RS'

/// A color by its name in sy-palette.
#[cfg(feature = "sy-palette")]
pub fn from_palette(name: &str) -> Option<Color> {
    let n = u32::from_str_radix(sy_palette::hex(name)?.trim_start_matches('#'), 16).ok()?;
    Some(Color((n >> 16) as u8, (n >> 8) as u8, n as u8))
}
RS
tail -7 src/lib.rs

/// A color by its name in sy-palette.
#[cfg(feature = "sy-palette")]
pub fn from_palette(name: &str) -> Option<Color> {
    let n = u32::from_str_radix(sy_palette::hex(name)?.trim_start_matches('#'), 16).ok()?;
    Some(Color((n >> 16) as u8, (n >> 8) as u8, n as u8))
}
$ cargo tree
swatch v0.1.0 (/home/learner/lab/swatch)
$ cargo tree --features sy-palette
swatch v0.1.0 (/home/learner/lab/swatch)
└── sy-palette v1.1.0 (registry `sy`)
$ cargo add --path ../swatch --features sy-palette
      Adding swatch (local) to dependencies
             Features:
             + css
             + hex
             + names
             + sy-palette
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`)
$ cat src/main.rs
fn main() {
    let red = swatch::from_palette("red").unwrap();
    println!("{red:?} is {}", red.css());
}
$ cargo run
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/poster`
Color(255, 0, 0) is color: #ff0000;
```

- `cargo add --optional` wrote `optional = true`, and `Adding feature `sy-palette``: `sy-palette = ["dep:sy-palette"]` in `[features]`. `dep:sy-palette` means the dependency, not a feature: a feature named after the dependency, that turns the dependency on.
- Without that line, Cargo would make the same feature itself: "By default, this optional dependency implicitly defines a feature that looks like this". `cargo add` writes it out.
- `cargo tree` doesn't show sy-palette, and `--features sy-palette` does. Nothing compiles it, or downloads it, until someone turns it on.
- `poster` turned it on with `--features sy-palette`, and `cargo run` compiled sy-palette first.

## Naming the feature with dep:

A feature named `palette`, not `sy-palette`, which is a detail of how `swatch` works:

```console runnable
$ sed -i 's/^sy-palette = \["dep:sy-palette"\]$/palette = ["dep:sy-palette"]/' Cargo.toml && sed -n '/^\[features\]/,/^$/p' Cargo.toml
[features]
default = ["names"]
hex = []
css = ["hex"]
names = []
palette = ["dep:sy-palette"]

$ sed -i 's/feature = "sy-palette"/feature = "palette"/' src/lib.rs && grep -n 'feature = "palette"' src/lib.rs
49:#[cfg(feature = "palette")]
$ cargo tree --features sy-palette
error: package `swatch v0.1.0 (/home/learner/lab/swatch)` does not have feature `sy-palette`

help: an optional dependency with that name exists, but the `features` table includes it with the "dep:" syntax so it does not have an implicit feature with that name
Dependency `sy-palette` would be enabled by these features:
	- `palette`
$ cargo tree --features palette
swatch v0.1.0 (/home/learner/lab/swatch)
└── sy-palette v1.1.0 (registry `sy`)
$ cargo build
error: failed to select a version for `swatch`.
    ... required by package `poster v0.1.0 (/home/learner/lab/poster)`
versions that meet the requirements `^0.1.0` (locked to 0.1.0) are: 0.1.0

package `poster` depends on `swatch` with feature `sy-palette` but `swatch` does not have that feature.
note: an optional dependency with that name exists, but that dependency uses the "dep:" syntax in the features table, so it does not have an implicit feature with that name.


failed to select a version for `swatch` which could resolve this conflict
$ sed -i '/^swatch/s/"sy-palette"/"palette"/' Cargo.toml && grep '^swatch' Cargo.toml
swatch = { version = "0.1.0", path = "../swatch", features = ["css", "hex", "names", "palette"], default-features = false }
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/poster`
Color(255, 0, 0) is color: #ff0000;
```

- `palette = ["dep:sy-palette"]` replaced `sy-palette = [...]`. "If you specify the optional dependency with the dep: prefix anywhere in the [features] table, that disables the implicit feature." So `swatch` has no feature called `sy-palette` now, and `cargo tree --features sy-palette` says so, with the feature that turns the dependency on: `palette`.
- `poster` still asked for `sy-palette`, and its build stopped in the resolver: `package `poster` depends on `swatch` with feature `sy-palette` but `swatch` does not have that feature`. Renaming a feature breaks the packages that use it.

## Unification

`poster` asks for `css` and no defaults. `border`, another library, uses `swatch` with its defaults:

```console runnable
$ sed -i 's|^swatch = .*|swatch = { path = "../swatch", default-features = false, features = ["css"] }|' Cargo.toml && grep '^swatch' Cargo.toml
swatch = { path = "../swatch", default-features = false, features = ["css"] }
$ cat src/main.rs
fn main() {
    let teal = swatch::Color(0, 128, 128);
    println!("{}", teal.css());
    println!("swatch features: {:?}", swatch::features());
}
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/poster`
color: #008080;
swatch features: ["hex", "css"]
$ cargo new --lib border
    Creating library `border` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add --path ../swatch
      Adding swatch (local) to dependencies
             Features:
             + names
             - css
             - hex
             - palette
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cat src/lib.rs
/// A color as a CSS border.
pub fn border(name: &str) -> String {
    let c = swatch::named(name).unwrap();
    format!("border: 1px solid rgb({}, {}, {});", c.0, c.1, c.2)
}
$ cargo tree -f '{p} {f}'
border v0.1.0 (/home/learner/lab/border) 
└── swatch v0.1.0 (/home/learner/lab/swatch) default,names
$ cargo add --path ../border
      Adding border (local) to dependencies
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding border v0.1.0 (/home/learner/lab/border)
$ cat src/main.rs
fn main() {
    let teal = swatch::Color(0, 128, 128);
    println!("{}", teal.css());
    println!("{}", border::border("red"));
    println!("swatch features: {:?}", swatch::features());
}
$ cargo run
   Compiling swatch v0.1.0 (/home/learner/lab/swatch)
   Compiling border v0.1.0 (/home/learner/lab/border)
   Compiling poster v0.1.0 (/home/learner/lab/poster)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/poster`
color: #008080;
border: 1px solid rgb(255, 0, 0);
swatch features: ["hex", "css", "names"]
$ cargo tree -f '{p} {f}'
poster v0.1.0 (/home/learner/lab/poster) 
├── border v0.1.0 (/home/learner/lab/border) 
│   └── swatch v0.1.0 (/home/learner/lab/swatch) css,default,hex,names
└── swatch v0.1.0 (/home/learner/lab/swatch) css,default,hex,names
$ cargo tree -e features -i swatch
swatch v0.1.0 (/home/learner/lab/swatch)
├── swatch feature "css"
│   └── poster v0.1.0 (/home/learner/lab/poster)
│       └── poster feature "default" (command-line)
├── swatch feature "default"
│   └── border v0.1.0 (/home/learner/lab/border)
│       └── border feature "default"
│           └── poster v0.1.0 (/home/learner/lab/poster) (*)
├── swatch feature "hex"
│   └── swatch feature "css" (*)
└── swatch feature "names"
    └── swatch feature "default" (*)
```

- Alone, `poster` got `["hex", "css"]`. In `border`'s own build, `swatch` has `default,names`.
- With both, there's one `swatch` in the build, with `["hex", "css", "names"]`, though `poster` said `default-features = false`. "When a dependency is used by multiple packages, Cargo will use the union of all features enabled on that dependency when building it. This helps ensure that only a single copy of the dependency is used."
- `cargo tree -e features -i swatch` shows where each of them comes from: `css` from `poster`, `default` from `border`, `names` from `default`. `(command-line)` marks the package Cargo was asked to build.
- A consequence: "features should be additive. That is, enabling a feature should not disable functionality, and it should usually be safe to enable any combination of features." A feature that took something out of `swatch` would take it out for `border` too, because `poster` asked for it.

```diagram feature-unification
One swatch in the build, with every feature poster and border ask for.
```

The resolver unifies features between the packages in a build, with three exceptions in resolver "2" and later: "Features enabled on platform-specific dependencies for target architectures not currently being built are ignored", "Build-dependencies and proc-macros do not share features with normal dependencies", and "Dev-dependencies do not activate features unless building a Cargo target that needs them (like tests or examples)." In those cases a crate can be built twice, with different features.

## Check yourself

```quiz
id: additive
question: "A library has a feature `no_std` that removes the parts of it that use `std`. Why do the Cargo docs say not to do this?"
options:
  - text: "Features unify: if any package in a build turns on `no_std`, every package that uses the library loses those parts"
    correct: true
  - text: "Feature names can't contain underscores"
    why: "They can: \"Feature names may include characters from the Unicode XID standard\", and `_` is fine on crates.io too."
  - text: "A feature can only add dependencies, not change code"
    why: "Features change code all the time with `#[cfg(feature = \"...\")]`. The rule is that they only add to it."
explain: "\"if you want to optionally support no_std environments, do not use a no_std feature. Instead, use a std feature that enables std.\""
```

```quiz
id: default-off
question: "Your package depends on `foo` with `default-features = false`, and `cargo tree -f '{p} {f}'` shows `foo` built with `default`. Why?"
options:
  - text: "Another package in the build depends on `foo` with its defaults, and `foo` gets the union"
    correct: true
  - text: "`default-features = false` only works with `--no-default-features`"
    why: "It works on its own. `poster` lost `named` with it, until `border` came along."
  - text: "`default` is always on for dependencies"
    why: "`poster` alone got `[\"hex\", \"css\"]`, with no `names`, which `default` turns on."
explain: "`cargo tree -e features -i foo` shows which package asked for `default`."
```

```quiz
id: dep-prefix
question: "`Cargo.toml` has `rayon = { version = \"1\", optional = true }` and `[features] parallel = [\"dep:rayon\"]`. What does `cargo build --features rayon` do?"
options:
  - text: "Fails: with `dep:` in `[features]`, there's no feature called `rayon`"
    correct: true
  - text: "Turns on rayon, the same as `--features parallel`"
    why: "That's the implicit feature, and `dep:` anywhere in `[features]` turns it off. `cargo tree --features sy-palette` failed once `palette = [\"dep:sy-palette\"]` was there."
  - text: "Turns on the feature called `rayon` in the rayon crate"
    why: "`--features` names the features of the package being built. A dependency's feature is `rayon/NAME`."
explain: "`dep:` lets a crate choose its features' names, and keep its dependencies out of its API."
```

```quiz
id: question-mark
question: "With `[features] serde = [\"dep:serde\", \"rgb?/serde\"]` and `rgb` optional, what does turning on `serde` do to `rgb`?"
options:
  - text: "Turns on rgb's `serde` feature, but only if something else turns on `rgb`"
    correct: true
  - text: "Turns on `rgb`, and its `serde` feature"
    why: "That's `rgb/serde`, without the `?`: \"The `package-name/feature-name` syntax will also enable package-name if it is an optional dependency.\""
  - text: "Nothing, until `rgb` is a required dependency"
    why: "`?/` is for optional dependencies: it acts as soon as `rgb` is on, whatever turned it on."
explain: "\"You can add a ? as in `package-name?/feature-name` which will only enable the given feature if something else enables the optional dependency.\""
```

```quiz
id: chain-flags
question: "`[features]` has `default = [\"names\"]`, `hex = []`, `css = [\"hex\"]` and `names = []`. Which features does `cargo build --no-default-features --features css` turn on?"
options:
  - text: "`css` and `hex`"
    correct: true
  - text: "`css` only"
    why: "`css = [\"hex\"]` turns on `hex` whenever `css` is on. `cargo tree -f '{p} {f}'` showed `css,hex`."
  - text: "`css`, `hex` and `names`"
    why: "`--no-default-features` turned off `default`, which is what turns on `names`."
explain: "A feature's list is what it turns on, and that list's features turn on theirs."
```

```quiz
id: required
question: "An example has `required-features = [\"css\"]`. What happens to it in `cargo build --examples` without `css`?"
options:
  - text: "Cargo skips it"
    correct: true
  - text: "It fails to compile, because the code it calls is gated"
    why: "Cargo doesn't try: required-features \"can be used to disable specific Cargo targets if a feature is not enabled\"."
  - text: "Cargo turns on `css` for it"
    why: "Cargo never turns on a feature by itself. `cargo run --example card` stopped and said to pass `--features=\"css\"`."
explain: "Only a command that names the target, such as `cargo run --example card`, makes it an error."
```

```quiz
id: build-deps
question: "With resolver \"2\", your package uses `foo` as a dependency, without `std`, and as a build-dependency with `std`. What does your library's code get?"
options:
  - text: "`foo` without `std`: build-dependencies don't share features with normal ones, so `foo` is built twice"
    correct: true
  - text: "`foo` with `std`, the union of the two"
    why: "That's resolver \"1\". Resolver \"2\" keeps them apart, so that a build script's `std` doesn't break a no_std build."
  - text: "An error: the two sets of features conflict"
    why: "Features never conflict in the resolver. With resolver \"1\" they'd unify, and with \"2\" they're two builds."
explain: "\"Build-dependencies and proc-macros do not share features with normal dependencies.\""
```

```command
id: no-defaults
question: "Build the package without its default features, and with its feature `css`."
accept: ["cargo build --no-default-features --features css", "cargo build --features css --no-default-features"]
pattern: '^cargo build (--no-default-features (--features|-F)[ =]css|(--features|-F)[ =]css --no-default-features)$'
placeholder: cargo build …
```

```command
id: who-enables
question: "Show how the features of the dependency `swatch` are turned on, from `swatch` back to the packages that ask for them."
accept: ["cargo tree -e features -i swatch", "cargo tree -i swatch -e features"]
pattern: '^cargo tree ((-e|--edges)[ =]features (-i|--invert)[ =]swatch|(-i|--invert)[ =]swatch (-e|--edges)[ =]features)$'
placeholder: cargo tree …
```

## Practice

```task
id: imperial
title: A feature of your own
goal: |
  `~/lab/units` is a library with three functions: `km`, `miles` and `feet`, each of a distance in meters. Most of its users want kilometers only.

  Put `miles` and `feet` behind a new feature called `imperial`, off by default, so that a package that depends on `units` has only `km` unless it turns `imperial` on.
hints:
  - "A feature with nothing else to turn on is `imperial = []`, in a `[features]` table."
  - "`#[cfg(feature = \"imperial\")]` above a function keeps it out of the build unless the feature is on."
folder: /home/learner/lab/units
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/units/Cargo.toml ]; then
    pkg /home/learner/lab/units
    cat > /home/learner/lab/units/src/lib.rs <<'RS'
  /// Meters as kilometers.
  pub fn km(meters: f64) -> f64 {
      meters / 1000.0
  }

  /// Meters as miles.
  pub fn miles(meters: f64) -> f64 {
      meters / 1609.344
  }

  /// Meters as feet.
  pub fn feet(meters: f64) -> f64 {
      meters / 0.3048
  }
  RS
  fi
checks:
  - name: Without features, units has km and nothing else
    run: |
      # a package that depends on units, with each function in turn
      d=/var/cache/sy-grade/units-plain
      rm -rf $d && mkdir -p $d/src && cd $d || exit 1
      printf '[package]\nname = "units-plain"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nunits = { path = "/home/learner/lab/units" }\n' > Cargo.toml
      echo 'fn main() { println!("{} km", units::km(1500.0)); }' > src/main.rs
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
      for f in miles feet; do
        echo "fn main() { println!(\"{}\", units::$f(100.0)); }" > src/main.rs
        if cargo build -q 2>/dev/null; then echo "$f is there"; else echo "no $f"; fi
      done
    expect: |
      1.5 km
      no miles
      no feet
    timeout: 120
  - name: With imperial, it has miles and feet
    run: |
      d=/var/cache/sy-grade/units-imperial
      rm -rf $d && mkdir -p $d/src && cd $d || exit 1
      printf '[package]\nname = "units-imperial"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nunits = { path = "/home/learner/lab/units", features = ["imperial"] }\n' > Cargo.toml
      echo 'fn main() { println!("{:.3} km, {:.1} miles, {:.0} feet", units::km(1609.344), units::miles(1609.344), units::feet(1609.344)); }' > src/main.rs
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: 1.609 km, 1.0 miles, 5280 feet
    timeout: 120
solution: |
  cd /home/learner/lab/units
  printf '\n[features]\nimperial = []\n' >> Cargo.toml
  sed -i 's|^/// Meters as miles\.$|#[cfg(feature = "imperial")]\n&|; s|^/// Meters as feet\.$|#[cfg(feature = "imperial")]\n&|' src/lib.rs
  cargo build --features imperial
```

```task
id: optional-palette
title: An optional dependency
goal: |
  `~/lab/tints` is a library with two functions. `lighter(color)` makes a color, as `0xRRGGBB`, lighter. `lighter_named(name)` does the same to a color it looks up in sy-palette, which is `tints`'s one dependency.

  Most of its users call `lighter` only, and don't need sy-palette. Make sy-palette an optional dependency, turned on by a feature called `named`, and put `lighter_named` behind that feature, so that:

  - a package that depends on `tints` without features has `lighter` and no sy-palette in its build;
  - with `features = ["named"]`, it has `lighter_named` too;
  - `tints` has no feature called `sy-palette`.
hints:
  - "`cargo add --optional` makes a dependency optional, and writes a feature named after it."
  - "`dep:NAME` in a feature's list turns on the optional dependency `NAME`, and stops Cargo from making a feature called `NAME`."
folder: /home/learner/lab/tints
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tints/Cargo.toml ]; then
    pkg /home/learner/lab/tints
    echo 'sy-palette = { version = "1", registry = "sy" }' >> /home/learner/lab/tints/Cargo.toml
    cat > /home/learner/lab/tints/src/lib.rs <<'RS'
  /// A lighter tint of a color, as 0xRRGGBB: halfway to white.
  pub fn lighter(color: u32) -> u32 {
      ((color >> 1) & 0x7f7f7f) + 0x808080
  }

  /// A lighter tint of a color from sy-palette, by name.
  pub fn lighter_named(name: &str) -> Option<u32> {
      let hex = sy_palette::hex(name)?;
      Some(lighter(u32::from_str_radix(hex.trim_start_matches('#'), 16).ok()?))
  }
  RS
  fi
checks:
  - name: Without features, it has lighter, and no sy-palette
    run: |
      d=/var/cache/sy-grade/tints-plain
      rm -rf $d && mkdir -p $d/src && cd $d || exit 1
      printf '[package]\nname = "tints-plain"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ntints = { path = "/home/learner/lab/tints" }\n' > Cargo.toml
      echo 'fn main() { println!("{:#08x}", tints::lighter(0xff0000)); }' > src/main.rs
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
      cargo tree -q -e normal --prefix none 2>&1
    expect: |
      0xff8080
      tints-plain v0.1.0 (/var/cache/sy-grade/tints-plain)
      tints v0.1.0 (/home/learner/lab/tints)
    timeout: 120
  - name: With named, it has lighter_named
    run: |
      d=/var/cache/sy-grade/tints-named
      rm -rf $d && mkdir -p $d/src && cd $d || exit 1
      printf '[package]\nname = "tints-named"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ntints = { path = "/home/learner/lab/tints", features = ["named"] }\n' > Cargo.toml
      echo 'fn main() { println!("{:#08x}", tints::lighter_named("red").unwrap()); }' > src/main.rs
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: "0xff8080"
    timeout: 120
  - name: There's no feature called sy-palette
    run: |
      cd /home/learner/lab/tints || exit 1
      cargo tree -q --features sy-palette 2>&1 | head -n 1
    expect: "error: package `tints v0.1.0 (/home/learner/lab/tints)` does not have feature `sy-palette`"
    timeout: 120
solution: |
  cd /home/learner/lab/tints
  cargo add sy-palette@1 --registry sy --optional
  sed -i 's/^sy-palette = \["dep:sy-palette"\]$/named = ["dep:sy-palette"]/' Cargo.toml
  sed -i 's|^/// A lighter tint of a color from sy-palette, by name\.$|#[cfg(feature = "named")]\n&|' src/lib.rs
  cargo build --features named
```

```task
id: plain-tiles
title: Who turned it on?
goal: |
  `~/lab/mosaic` has three packages: `app`, a program, and two libraries it depends on, `tiles` and `grout`. `tiles` has a default feature, `glaze`, and `app` turns it off with `default-features = false`. Yet `cargo run` in `~/lab/mosaic/app` prints:

  ```
  100 glazed tiles and 2 kg of grout
  ```

  Find out with `cargo tree` which package turns `glaze` on, and change that package's `Cargo.toml` so that `app` prints `100 plain tiles and 2 kg of grout`. Keep `glaze` as `tiles`'s default feature, and don't change any `.rs` file.
hints:
  - "`cargo tree -e features -i tiles` shows each of `tiles`'s features, and the packages that turn it on."
  - "A feature is on in the build if any package asks for it."
folder: /home/learner/lab/mosaic
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/mosaic/app/Cargo.toml ]; then
    M=/home/learner/lab/mosaic
    pkg $M/tiles
    pkg $M/grout
    pkg $M/app
    printf '\n[features]\ndefault = ["glaze"]\nglaze = []\n' >> $M/tiles/Cargo.toml
    cat > $M/tiles/src/lib.rs <<'RS'
  /// What the tiles look like.
  pub fn finish() -> &'static str {
      if cfg!(feature = "glaze") { "glazed" } else { "plain" }
  }

  /// Tiles for an area in square meters, at 25 a square meter.
  pub fn count(area: u32) -> u32 {
      area * 25
  }
  RS
    echo 'tiles = { path = "../tiles" }' >> $M/grout/Cargo.toml
    cat > $M/grout/src/lib.rs <<'RS'
  /// Kilograms of grout for an area in square meters: 1 for every 50 tiles.
  pub fn kilos(area: u32) -> u32 {
      tiles::count(area).div_ceil(50)
  }
  RS
    echo 'grout = { path = "../grout" }' >> $M/app/Cargo.toml
    echo 'tiles = { path = "../tiles", default-features = false }' >> $M/app/Cargo.toml
    cat > $M/app/src/main.rs <<'RS'
  fn main() {
      println!("{} {} tiles and {} kg of grout", tiles::count(4), tiles::finish(), grout::kilos(4));
  }
  RS
  fi
checks:
  - name: The tiles are plain
    run: |
      cd /home/learner/lab/mosaic/app || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: 100 plain tiles and 2 kg of grout
    timeout: 120
  - name: glaze is still tiles's default, and still glazes
    run: |
      cd /home/learner/lab/mosaic/tiles || exit 1
      cargo tree -q -f '{p} {f}' --prefix none 2>&1
      d=/var/cache/sy-grade/tiles-default
      rm -rf $d && mkdir -p $d/src && cd $d || exit 1
      printf '[package]\nname = "tiles-default"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ntiles = { path = "/home/learner/lab/mosaic/tiles" }\n' > Cargo.toml
      echo 'fn main() { println!("{}", tiles::finish()); }' > src/main.rs
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: |
      tiles v0.1.0 (/home/learner/lab/mosaic/tiles) default,glaze
      glazed
    timeout: 120
  - name: app still uses grout and tiles
    run: |
      cd /home/learner/lab/mosaic/app || exit 1
      cargo tree -q --depth 1 -e normal --prefix none 2>&1
    expect: |
      app v0.1.0 (/home/learner/lab/mosaic/app)
      grout v0.1.0 (/home/learner/lab/mosaic/grout)
      tiles v0.1.0 (/home/learner/lab/mosaic/tiles)
    timeout: 120
solution: |
  cd /home/learner/lab/mosaic/app
  cargo tree -e features -i tiles
  sed -i 's|^tiles = { path = "../tiles" }$|tiles = { path = "../tiles", default-features = false }|' ../grout/Cargo.toml
  cargo run
```
