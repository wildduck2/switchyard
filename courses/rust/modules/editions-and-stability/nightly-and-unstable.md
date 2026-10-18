---
id: nightly-and-unstable
title: "Nightly and unstable features"
summary: "New language features, library APIs and compiler options land on nightly first, behind feature gates that stable compilers refuse. This lesson builds with a nightly toolchain, turns gates on, follows features from unstable to stable or removed, pins a project's toolchain with `rust-toolchain.toml`, and uses `-Z` flags and Cargo's own unstable features."
minutes: 45
objectives:
  - "Run a nightly toolchain with `+nightly`, and see what it has installed"
  - "Turn on a feature gate with `#![feature]`, from the name in a compiler error"
  - "Read what a gate's error and warnings say about the feature's state: unstable, stable since a version, or removed"
  - "Choose a folder's toolchain with `rustup override` and `rust-toolchain.toml`, and know which one wins"
  - "Use `-Z` flags, `cargo-features` and the Unstable Book"
sources:
  - title: "The Rust Programming Language: How Rust is Made and “Nightly Rust”"
    url: https://doc.rust-lang.org/book/appendix-07-nightly-rust.html
  - title: "The Unstable Book"
    url: https://doc.rust-lang.org/nightly/unstable-book/
  - title: "The rustup book: Overrides"
    url: https://rust-lang.github.io/rustup/overrides.html
  - title: "The Cargo Book: Unstable Features"
    url: https://doc.rust-lang.org/cargo/reference/unstable.html
  - title: "Rust error codes: E0554"
    url: https://doc.rust-lang.org/error_codes/E0554.html
resources:
  - title: "Tracking issue for gen blocks"
    url: https://github.com/rust-lang/rust/issues/117078
    kind: reference
    note: "The issue a gate's error links to, where the feature's design and stabilization are discussed."
  - title: "rustup components history"
    url: https://rust-lang.github.io/rustup-components-history/
    kind: reference
    note: "Which recent nightlies have which components, like Clippy and rustfmt, for each platform."
  - title: "Rust Compiler Development Guide: Stabilizing a language feature"
    url: https://rustc-dev-guide.rust-lang.org/stabilization_guide.html
    kind: guide
    note: "How a feature goes from a gate on nightly to stable Rust."
---
## Nightly is a toolchain

The last lesson's train: a nightly every night, a beta every six weeks, and a stable release six weeks later. "If a new feature is under active development, it lands on the main branch, and therefore, in nightly, but behind a feature flag." Using one takes two things: a nightly compiler, and an attribute in the code that turns the feature on.

```console runnable
$ rustup toolchain list
nightly-aarch64-unknown-linux-gnu
1.99.0-aarch64-unknown-linux-gnu (active, default)
$ rustup show active-toolchain
1.99.0-aarch64-unknown-linux-gnu (default)
$ rustup component list --toolchain nightly --installed
cargo-aarch64-unknown-linux-gnu
miri-aarch64-unknown-linux-gnu
rust-src
rust-std-aarch64-unknown-linux-gnu
rustc-aarch64-unknown-linux-gnu
$ cargo +nightly clippy --version
error: 'cargo-clippy' is not installed for the toolchain 'nightly-aarch64-unknown-linux-gnu'.
help: run `rustup component add --toolchain nightly-aarch64-unknown-linux-gnu clippy` to install it
```

- Two toolchains, and `rustup show active-toolchain` names the one a command run here would use: 1.99.0, `(default)`, since nothing chooses another.
- `rustup component list --toolchain nightly --installed`: what this nightly has. The compiler, Cargo and the standard library, and Miri and the library's source, which the course's lessons on `unsafe` use. No Clippy, and no rustfmt: `'cargo-clippy' is not installed for the toolchain`.

Each toolchain has its own components, installed with `rustup component add`. A nightly is built every night, and a component that didn't build that night is missing from it: the rustup components history site lists which nightlies have which.

## Feature gates

`gen` blocks, the feature Rust 2024 reserved the keyword `gen` for, two lessons ago, are still unstable. A `gen` block makes an iterator, and each `yield` in it gives the next item.

````console runnable
$ cargo new -q --vcs none seq
$ cat src/main.rs
#![feature(gen_blocks)]

/// The first `count` square numbers, from 1.
fn squares(count: u32) -> impl Iterator<Item = u32> {
    gen move {
        for n in 1..=count {
            yield n * n;
        }
    }
}

fn main() {
    println!("{:?}", squares(5).collect::<Vec<_>>());
}
$ cargo build
   Compiling seq v0.1.0 (/home/learner/lab/nightly/seq)
error[E0554]: `#![feature]` may not be used on the stable release channel
 --> src/main.rs:1:1
  |
1 | #![feature(gen_blocks)]
  | ^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0554`.
error: could not compile `seq` (bin "seq") due to 1 previous error
$ rustc --explain E0554
Feature attributes are only allowed on the nightly release channel. Stable or
beta compilers will not comply.

Erroneous code example:

```
#![feature(lang_items)] // error: `#![feature]` may not be used on the
                        //        stable release channel
```

If you need the feature, make sure to use a nightly release of the compiler
(but be warned that the feature may be removed or altered in the future).
$ cargo +nightly run
   Compiling seq v0.1.0 (/home/learner/lab/nightly/seq)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/seq`
[1, 4, 9, 16, 25]
````

- `#![feature(gen_blocks)]`, at the top of the crate, is the gate: an inner attribute that turns the feature `gen_blocks` on for the whole crate.
- With stable 1.99.0, `cargo build` stops at the attribute: `error[E0554]: #![feature] may not be used on the stable release channel`. Not at the `gen` block: a stable compiler accepts no gate at all.
- `rustc --explain E0554`: "Feature attributes are only allowed on the nightly release channel. Stable or beta compilers will not comply." And the warning that comes with every unstable feature: "the feature may be removed or altered in the future".
- `cargo +nightly run` builds it, and runs it: `[1, 4, 9, 16, 25]`. `squares` returns an `impl Iterator`, and the `gen` block's code runs one `yield` at a time, as `collect` asks for the next item.

```console runnable
$ head -3 src/main.rs
/// The first `count` square numbers, from 1.
fn squares(count: u32) -> impl Iterator<Item = u32> {
    gen move {
$ cargo build
   Compiling seq v0.1.0 (/home/learner/lab/nightly/seq)
error[E0658]: gen blocks are experimental
 --> src/main.rs:3:5
  |
3 |     gen move {
  |     ^^^
  |
  = note: see issue #117078 <https://github.com/rust-lang/rust/issues/117078> for more information

error[E0658]: yield syntax is experimental
 --> src/main.rs:5:13
  |
5 |             yield n * n;
  |             ^^^^^^^^^^^
  |
  = note: see issue #43122 <https://github.com/rust-lang/rust/issues/43122> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `seq` (bin "seq") due to 3 previous errors
$ cargo +nightly build
   Compiling seq v0.1.0 (/home/learner/lab/nightly/seq)
error[E0658]: gen blocks are experimental
 --> src/main.rs:3:5
  |
3 |     gen move {
  |     ^^^
  |
  = note: see issue #117078 <https://github.com/rust-lang/rust/issues/117078> for more information
  = help: add `#![feature(gen_blocks)]` to the crate attributes to enable
  = note: this compiler was built on 2026-10-10; consider upgrading it if it is out of date

error[E0658]: yield syntax is experimental
 --> src/main.rs:5:13
  |
5 |             yield n * n;
  |             ^^^^^^^^^^^
  |
  = note: see issue #43122 <https://github.com/rust-lang/rust/issues/43122> for more information
  = help: add `#![feature(yield_expr)]` to the crate attributes to enable
  = note: this compiler was built on 2026-10-10; consider upgrading it if it is out of date

For more information about this error, try `rustc --explain E0658`.
error: could not compile `seq` (bin "seq") due to 3 previous errors
```

- The attribute removed. Stable 1.99.0: `error[E0658]: gen blocks are experimental`, and `yield syntax is experimental`, each with its *tracking issue*: `see issue #117078 <https://github.com/rust-lang/rust/issues/117078>`. A feature's tracking issue is where its design, its open questions and its stabilization are discussed.
- Nightly gives the same errors, and two more lines for each: `help: add #![feature(gen_blocks)] to the crate attributes to enable`, the gate's name, and `this compiler was built on 2026-10-10; consider upgrading it if it is out of date`, since a newer nightly may have changed the feature. Stable leaves out the `help`, because there's nothing to add on stable.
- The `yield` has a gate of its own, `yield_expr`, for `yield` outside a `gen` block. Inside one, `gen_blocks` was enough: that's how the first build passed.

## Library features

Unstable APIs of the standard library have gates too.

```console runnable
$ cargo new -q --vcs none join
$ cat src/main.rs
#![feature(iter_intersperse)]

fn main() {
    let words = ["red", "green", "blue"];
    let line: String = words.iter().copied().intersperse(", ").collect();
    println!("{line}");
}
$ cargo +nightly run
   Compiling join v0.1.0 (/home/learner/lab/nightly/join)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/join`
red, green, blue
$ cargo +nightly build
   Compiling join v0.1.0 (/home/learner/lab/nightly/join)
error[E0658]: use of unstable library feature `iter_intersperse`
 --> src/main.rs:3:46
  |
3 |     let line: String = words.iter().copied().intersperse(", ").collect();
  |                                              ^^^^^^^^^^^
  |
  = note: see issue #79524 <https://github.com/rust-lang/rust/issues/79524> for more information
  = help: add `#![feature(iter_intersperse)]` to the crate attributes to enable
  = note: this compiler was built on 2026-10-10; consider upgrading it if it is out of date

For more information about this error, try `rustc --explain E0658`.
error: could not compile `join` (bin "join") due to 1 previous error
```

- `intersperse` puts a separator between each two items of an iterator. With `#![feature(iter_intersperse)]`, on nightly: `red, green, blue`.
- Without it: `error[E0658]: use of unstable library feature iter_intersperse`, with its tracking issue, `#79524`. The method is in the standard library of every toolchain, stable too, marked unstable, and its documentation says so: "This is a nightly-only experimental API."

## A feature's life

A gate ends one of two ways: the feature is stabilized, and the gate isn't needed any more, or it's removed.

```console runnable
$ cargo new -q --vcs none life
$ cat src/main.rs
#![feature(let_chains)]
#![feature(never_type)]

fn parse(text: &str) -> Result<u8, std::num::ParseIntError> {
    text.parse()
}

fn always(n: u8) -> Result<u8, !> {
    Ok(n)
}

fn main() {
    if let Ok(n) = parse("7") && n > 5 {
        println!("{n}, {:?}", always(n));
    }
}
$ cargo +nightly run
   Compiling life v0.1.0 (/home/learner/lab/nightly/life)
warning: the feature `let_chains` has been stable since 1.88.0 and no longer requires an attribute to enable
 --> src/main.rs:1:12
  |
1 | #![feature(let_chains)]
  |            ^^^^^^^^^^
  |
  = note: `#[warn(stable_features)]` on by default

warning: the feature `never_type` has been stable since 1.100.0 and no longer requires an attribute to enable
 --> src/main.rs:2:12
  |
2 | #![feature(never_type)]
  |            ^^^^^^^^^^

warning: `life` (bin "life") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/life`
7, Ok(7)
$ cargo +nightly run
   Compiling life v0.1.0 (/home/learner/lab/nightly/life)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/life`
7, Ok(7)
$ cargo run
   Compiling life v0.1.0 (/home/learner/lab/nightly/life)
error[E0658]: the `!` type is experimental
 --> src/main.rs:6:32
  |
6 | fn always(n: u8) -> Result<u8, !> {
  |                                ^
  |
  = note: see issue #35121 <https://github.com/rust-lang/rust/issues/35121> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `life` (bin "life") due to 1 previous error
$ cat src/removed.rs
#![feature(box_syntax)]
fn main() {}
$ rustc +nightly --edition 2024 src/removed.rs
error[E0557]: feature has been removed
 --> src/removed.rs:1:12
  |
1 | #![feature(box_syntax)]
  |            ^^^^^^^^^^ feature has been removed
  |
  = note: removed in 1.70.0; see <https://github.com/rust-lang/rust/pull/108471> for more information
  = note: replaced with `#[rustc_box]`

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0557`.
```

- With nightly, two warnings: `the feature let_chains has been stable since 1.88.0 and no longer requires an attribute to enable`, and the same for `never_type`, `since 1.100.0`. The lint is `stable_features`. A gate for a stable feature still builds, and the warning says when to remove it.
- `let_chains` is `if let … && …`, stable since 1.88, in edition 2024. `never_type` is `!` as a type, anywhere a type goes: `Result<u8, !>` is a `Result` that can't be an `Err`.
- The gates removed, nightly builds with no warning: `7, Ok(7)`.
- Stable 1.99.0: `error[E0658]: the ! type is experimental`. "Stable since 1.100.0" means 1.100: in beta now, and stable six weeks after 1.99. Until then, a crate with `rust-version = "1.99"` can't use it. The `stable_features` warning names the version that crate would need.
- `#![feature(box_syntax)]`: `error[E0557]: feature has been removed`, `removed in 1.70.0`, with the pull request that removed it, and what replaced it, an attribute used inside the standard library. Code that used it built only with nightlies from before then.

## The Unstable Book

The Unstable Book has a chapter for each gate: "This book consists of a number of chapters, each one organized by a “feature flag.” That is, when using an unstable feature of Rust, you must use a flag". There are sections for language features, library features, and the compiler's `-Z` flags. Each chapter shows how to use the feature, and links its tracking issue.

It says what to expect of it: "Because this documentation relates to unstable features, we make no guarantees that what is contained here is accurate or up to date." It's published with each nightly, at `doc.rust-lang.org/nightly/unstable-book`. Cargo's own unstable features are in the Cargo book's "Unstable Features" chapter.

## A toolchain for a folder

`+nightly` on every command is easy to forget. rustup has two ways to make a folder use another toolchain.

```console runnable
$ head -2 src/main.rs
#![feature(gen_blocks)]

$ rustup override set nightly
info: override toolchain for /home/learner/lab/nightly/seq set to nightly-aarch64-unknown-linux-gnu
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (directory override for '/home/learner/lab/nightly/seq')
$ cargo run -q
[1, 4, 9, 16, 25]
$ rustup override list
/home/learner/lab/nightly/seq           	nightly-aarch64-unknown-linux-gnu
$ rustup override unset
info: override toolchain for '/home/learner/lab/nightly/seq' removed
$ rustup show active-toolchain
1.99.0-aarch64-unknown-linux-gnu (default)
```

- `#![feature(gen_blocks)]` back in `seq`.
- `rustup override set nightly`: `override toolchain for /home/learner/lab/nightly/seq set to nightly-aarch64-unknown-linux-gnu`. `rustup show active-toolchain` gives the reason too: `(directory override for '/home/learner/lab/nightly/seq')`.
- `cargo run -q`, with no `+nightly`, runs on nightly. It does in every folder under `seq` too.
- `rustup override list` lists the overrides. They're kept in rustup's settings, in `~/.rustup`, and not in the project: "The per-directory overrides are stored in a configuration file in rustup’s home directory." A clone of the project, on another computer, doesn't have it.
- `rustup override unset`, and the default is back.

```console runnable
$ cat rust-toolchain.toml
[toolchain]
channel = "nightly"
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/nightly/seq/rust-toolchain.toml')
$ cargo run -q
[1, 4, 9, 16, 25]
$ cd src && rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/nightly/seq/rust-toolchain.toml')
$ cargo +1.99.0 build 2>&1 | head -3
   Compiling seq v0.1.0 (/home/learner/lab/nightly/seq)
error[E0554]: `#![feature]` may not be used on the stable release channel
 --> src/main.rs:1:1
$ RUSTUP_TOOLCHAIN=1.99.0 rustc --version
rustc 1.99.0 (b940084d7 2026-09-28)
```

- `rust-toolchain.toml` in the project, with a `[toolchain]` table and a `channel`, is the setting that goes with the project, in git: `(overridden by '/home/learner/lab/nightly/seq/rust-toolchain.toml')`. The rustup book: "Some projects find themselves ‘pinned’ to a specific release of Rust and want this information reflected in their source repository."
- From `src`, the same: rustup looks for the file in the folder and the ones above it.
- `cargo +1.99.0 build` uses 1.99.0, and stops at the gate. So does the environment variable `RUSTUP_TOOLCHAIN`.

The order, from the rustup book, first one set wins:

1. "A toolchain override shorthand used on the command-line, such as cargo +beta."
2. "The RUSTUP_TOOLCHAIN environment variable."
3. "A directory override, set with the rustup override command."
4. "The rust-toolchain.toml file."
5. "The default toolchain."

With one exception: a directory override and a toolchain file are found by walking up from the current folder, and the closer one wins.

`channel = "nightly"` is whatever nightly each computer has. A project that needs a nightly usually pins one: `channel = "nightly-2026-10-10"`. rustup installs that toolchain the first time it's needed, so everyone builds with the same compiler, and the feature can't change under them. `components = ["clippy", "rustfmt"]` installs those with it. Then, the book says, "Cargo.lock should probably be tracked too".

## `-Z` flags, and Cargo's unstable features

Unstable options of the tools have a gate of their own: `-Z`.

```console runnable
$ cargo build -Z unstable-options
error: the `-Z` flag is only accepted on the nightly channel of Cargo, but this is the `stable` channel
See https://doc.rust-lang.org/book/appendix-07-nightly-rust.html for more information about Rust release channels.
$ cargo +nightly -Z help | head -12
Available unstable (nightly-only) flags:

    -Z allow-features              Allow *only* the listed unstable features
    -Z embed-metadata              Avoid embedding metadata in library artifacts
    -Z any-build-script-metadata   Allow any build script to specify env vars via cargo::metadata=key=value
    -Z avoid-dev-deps              Avoid installing dev-dependencies if possible
    -Z binary-dep-depinfo          Track changes to dependency artifacts
    -Z bindeps                     Allow Cargo packages to depend on bin, cdylib, and staticlib crates, and use the artifacts built by those crates
    -Z build-analysis              Record and persist build metrics across runs, with commands to query past builds.
    -Z build-dir-new-layout        Use the new build-dir filesystem layout
    -Z build-std                   Enable Cargo to compile the standard library itself as part of a crate graph compilation
    -Z build-std-features          Configure features enabled for the standard library itself when building the standard library
$ cargo +nightly -Z help | grep -c '^ *-Z '
47
$ rustc +nightly -Z help | grep -c '^ *-Z '
240
```

- Stable Cargo refuses `-Z` of any kind: `the -Z flag is only accepted on the nightly channel of Cargo, but this is the stable channel`, with a link to the Book's appendix on channels.
- `cargo +nightly -Z help` lists Cargo's: 47 here, from `-Z allow-features`, which limits the unstable features a build may use, to `-Z build-std`, which compiles the standard library itself, as part of the build: for a target that doesn't ship one, say. `rustc +nightly -Z help` has 240 of its own.

The Cargo book lists three ways to turn on an unstable Cargo feature: a `-Z` flag; `-Z unstable-options` along with a new command-line option; and, for new keys in `Cargo.toml`, `cargo-features` at the top of the manifest. Anything a `-Z` flag sets can also go in the `[unstable]` table of `.cargo/config.toml`.

```console runnable
$ cat Cargo.toml
cargo-features = ["test-dummy-unstable"]

[package]
name = "join"
version = "0.1.0"
edition = "2024"
im-a-teapot = true

[dependencies]
$ cargo build
error: failed to parse manifest at `/home/learner/lab/nightly/join/Cargo.toml`

Caused by:
  the cargo feature `test-dummy-unstable` requires a nightly version of Cargo, but this is the `stable` channel
  See https://doc.rust-lang.org/book/appendix-07-nightly-rust.html for more information about Rust release channels.
  See https://doc.rust-lang.org/cargo/reference/unstable.html for more information about using this feature.
$ cargo +nightly build
   Compiling join v0.1.0 (/home/learner/lab/nightly/join)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
```

- `cargo-features = ["test-dummy-unstable"]`, before any table, and `im-a-teapot = true`, a key in `[package]` that only exists with that feature. `test-dummy-unstable` is a feature Cargo keeps for its own tests, and the book uses it as the example.
- Stable Cargo can't read the manifest: `the cargo feature test-dummy-unstable requires a nightly version of Cargo, but this is the stable channel`.
- Nightly Cargo builds it.

## The next edition, on nightly

```console runnable
$ cat next.rs
fn main() {
    println!("hello from the next edition");
}
$ rustc --edition future next.rs
error: the crate requires edition future, but the latest edition supported by this Rust version is 2024

$ rustc +nightly --edition future next.rs
error: edition future is unstable and only available with -Z unstable-options

$ rustc +nightly --edition future -Z unstable-options next.rs && ./next
hello from the next edition
```

- `--edition future` is the next edition, before it has a year. Stable: `the crate requires edition future, but the latest edition supported by this Rust version is 2024`.
- Nightly: `edition future is unstable and only available with -Z unstable-options`. With it, `hello from the next edition`.

The next edition's changes are built and tested this way, on nightly, until it's released and gets its year, as 2024 did.

## Nightly, used well

Most projects never need nightly. When one does, the usual way:

- Pin a dated nightly in `rust-toolchain.toml`, and move it forward on purpose, after reading what changed.
- Keep the gates few, and know each one's tracking issue, to see where it's going.
- Remove a gate when the `stable_features` warning says its feature is stable, and move to stable when the last one is gone.

A library can also make nightly optional: a Cargo feature, say `nightly`, and `#![cfg_attr(feature = "nightly", feature(…))]`, so stable users build it without the gate, and nightly users can turn it on.

## Check yourself

```quiz
id: gate-on-stable
question: "A crate starts with `#![feature(gen_blocks)]`. What does stable Rust say?"
options:
  - text: "`error[E0554]`: `#![feature]` may not be used on the stable release channel, at the attribute itself"
    correct: true
  - text: "Nothing: the attribute is ignored, and the `gen` blocks are errors"
    why: "Stable stops at the attribute. Any `#![feature]`, for any feature, is an error on stable and beta."
  - text: "A warning, and the build goes on with the feature off"
    why: "\"Stable or beta compilers will not comply.\" It's an error, `E0554`."
explain: "Feature gates are what keep unstable features to nightly: \"If you’re using a beta or stable release of Rust, you can’t use any feature flags.\""
```

```quiz
id: missing-help
question: "Without the gate, nightly's error for a `gen` block ends with `help: add #![feature(gen_blocks)] to the crate attributes to enable`. Why does stable's error have no such line?"
options:
  - text: "On stable, there's no gate to add: `#![feature]` is itself an error there"
    correct: true
  - text: "Stable doesn't know the feature's name"
    why: "It names the tracking issue, `#117078`, which is the feature's. Its `help` is left out, not unknown."
  - text: "Stable can't use `gen` as a keyword"
    why: "In edition 2024, `gen` is reserved on every channel. The error is `gen blocks are experimental`, on both."
explain: "Both name the tracking issue. Only nightly says how to turn the feature on, and that its build date matters."
```

```quiz
id: stable-since
question: "Nightly 1.101 warns: `the feature never_type has been stable since 1.100.0 and no longer requires an attribute to enable`. The attribute removed, does the code build with stable 1.99.0?"
options:
  - text: "No: `the ! type is experimental`. It's stable from 1.100, which isn't released yet"
    correct: true
  - text: "Yes: the feature is stable, so every channel accepts it"
    why: "Stable in 1.100, in beta now. 1.99.0 was released before the feature was stabilized."
  - text: "Yes, with `rust-version = \"1.100\"`"
    why: "`rust-version` only says which compilers the crate supports. 1.99.0 would refuse it with that too: `rustc 1.99.0 is not supported`."
explain: "The `stable_features` warning names the version: the crate's `rust-version` has to be at least that, once the gate is gone."
```

```quiz
id: override-or-file
question: "A project builds only on nightly. Which makes `cargo build` use nightly for a teammate who clones it from git?"
options:
  - text: "A `rust-toolchain.toml` in the project, committed"
    correct: true
  - text: "`rustup override set nightly` in the project's folder"
    why: "\"The per-directory overrides are stored in a configuration file in rustup’s home directory\", on your computer, not in the project."
  - text: "`rustup default nightly`"
    why: "That changes your own default, for every project, and nothing in the project."
explain: "\"The rust-toolchain.toml/rust-toolchain files are suitable to check in to source control.\""
```

```quiz
id: precedence
question: "A project's `rust-toolchain.toml` says `channel = \"nightly\"`. In its folder, which toolchain does `cargo +1.99.0 build` use?"
options:
  - text: "1.99.0: `+toolchain` on the command line comes first"
    correct: true
  - text: "Nightly: the project's file wins over the command line"
    why: "The file is fourth in the order: after `+toolchain`, `RUSTUP_TOOLCHAIN` and a directory override."
  - text: "It's an error, since the two disagree"
    why: "rustup takes the first one that's set. Here 1.99.0 builds, and stops at the project's gate: `E0554`."
explain: "The order: `+toolchain`, `RUSTUP_TOOLCHAIN`, a directory override, `rust-toolchain.toml`, the default."
```

```quiz
id: dated-nightly
question: "Why would a project pin `channel = \"nightly-2026-10-10\"` rather than `\"nightly\"`?"
options:
  - text: "So everyone builds with the same nightly, and an unstable feature can't change under them"
    correct: true
  - text: "Because `\"nightly\"` isn't a valid channel in `rust-toolchain.toml`"
    why: "It is: `<channel>` is `stable|beta|nightly|<versioned>`, and the date is optional."
  - text: "So rustup updates it every night"
    why: "That's the opposite: a dated nightly never changes. Moving it forward is a change to the file, made on purpose."
explain: "An unstable feature \"may be removed or altered in the future\". A pinned nightly makes that change something you choose."
```

```quiz
id: z-on-stable
question: "`cargo build -Z unstable-options` with stable Cargo. What happens?"
options:
  - text: "An error: `the -Z flag is only accepted on the nightly channel of Cargo`"
    correct: true
  - text: "It builds, and ignores the flag"
    why: "Stable refuses every `-Z`, before it builds anything."
  - text: "It builds with the unstable options that have no effect on stable"
    why: "There are none: unstable options are a nightly thing, like `#![feature]` and `cargo-features`."
explain: "Three ways in, all nightly-only: `-Z` flags, `-Z unstable-options` with a new option, and `cargo-features` in `Cargo.toml`."
```

```quiz
id: removed-feature
question: "`#![feature(box_syntax)]` on today's nightly gives `error[E0557]: feature has been removed`. What does that say about code that used it?"
options:
  - text: "It built only with nightlies from before the removal, and needs rewriting to build with a newer one"
    correct: true
  - text: "It builds with stable instead, since the feature left nightly"
    why: "Removed isn't stabilized. A stabilized gate gets a warning, `stable_features`, not an error."
  - text: "It still builds, with a warning to remove the gate"
    why: "That's a stabilized feature's gate. A removed one is an error: `removed in 1.70.0`."
explain: "That's the risk E0554's explanation warns of: \"the feature may be removed or altered in the future\"."
```

```command
id: override-nightly
question: "In `~/lab/nightly/seq`, make rustup use the nightly toolchain for this folder, with a setting kept in rustup's home, not in the project."
accept: [rustup override set nightly]
pattern: '^rustup override set nightly$'
placeholder: rustup …
```

## Practice

```task
id: tide
title: A project on nightly
goal: |
  `~/lab/tide` is a Rust 2024 library of number sequences, made with `gen` blocks. It has one function, and doesn't build yet:

      pub fn squares(count: u32) -> impl Iterator<Item = u32>

  Add a second one, with a `gen` block too:

      pub fn collatz(start: u64) -> impl Iterator<Item = u64>

  It yields `start`, then each next number, and stops after it yields 1: half of `n` when `n` is even, and `3 * n + 1` when it's odd. `collatz(6)` yields `6, 3, 10, 5, 16, 8, 4, 2, 1`, and `collatz(0)` yields nothing.

  Then make the project build with nightly, for anyone who clones it: in its folder, `cargo build`, with no `+nightly`, must use nightly and build with no warnings, with the setting in the project's own files. Stable stays the default everywhere else.
hints:
  - "`cargo +nightly build` first: the error's `help` names the gate to add."
  - "`rustup override set` keeps its setting in `~/.rustup`, not in the project. The rustup book has a file for this."
  - "In `collatz`, `yield n` before working out the next number, and `break` after yielding 1."
folder: /home/learner/lab/tide
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tide/Cargo.toml ]; then
    pkg /home/learner/lab/tide 2024
    cat > /home/learner/lab/tide/src/lib.rs <<'RS'
  //! Number sequences, made with gen blocks.

  /// The first `count` square numbers, from 1.
  pub fn squares(count: u32) -> impl Iterator<Item = u32> {
      gen move {
          for n in 1..=count {
              yield n * n;
          }
      }
  }
  RS
  fi
checks:
  - name: squares and collatz yield the right numbers
    run: |
      sy-test /home/learner/lab/tide <<'RS'
      use tide::{collatz, squares};

      #[test]
      fn square_numbers() {
          assert_eq!(squares(4).collect::<Vec<_>>(), [1, 4, 9, 16]);
          assert_eq!(squares(0).count(), 0);
      }

      #[test]
      fn collatz_sequences() {
          assert_eq!(collatz(6).collect::<Vec<_>>(), [6, 3, 10, 5, 16, 8, 4, 2, 1]);
          assert_eq!(collatz(1).collect::<Vec<_>>(), [1]);
          assert_eq!(collatz(0).count(), 0);
          assert_eq!(collatz(27).count(), 112);
          assert_eq!(collatz(27).max(), Some(9232));
      }
      RS
    expect: ok
    timeout: 180
  - name: The project's own file makes it build with nightly, and stable stays the default
    run: |
      cd /home/learner/lab/tide || exit 1
      t=$(rustup show active-toolchain | cut -d ' ' -f 1); case $t in nightly*) t=nightly;; *) t=other;; esac
      f=no; { [ -f rust-toolchain.toml ] || [ -f rust-toolchain ]; } && f=yes
      b=$(cargo build -q 2>&1 | grep -c -E '^(warning|error)')
      o=$(rustup override list | grep -c '^/home/learner/lab/tide[[:space:]]')
      d=$(rustup default | cut -d ' ' -f 1); case $d in nightly*) d=nightly;; *) d=stable;; esac
      echo "toolchain=$t file=$f build=$b overrides=$o default=$d"
    expect: "toolchain=nightly file=yes build=0 overrides=0 default=stable"
    timeout: 120
  - name: Both functions are gen blocks
    run: |
      cd /home/learner/lab/tide || exit 1
      n=$(grep -c -E '(^|[^[:alnum:]_])gen (move )?\{' src/lib.rs)
      [ "$n" -ge 2 ] && n=2+
      echo "gen-blocks=$n"
    expect: "gen-blocks=2+"
solution: |
  cd /home/learner/lab/tide
  printf '[toolchain]\nchannel = "nightly"\n' > rust-toolchain.toml
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  old = "//! Number sequences, made with gen blocks.\n"
  assert t.count(old) == 1
  t = t.replace(old, old + "\n#![feature(gen_blocks)]\n")
  t += """
  /// The Collatz sequence from `start`, to 1: half of `n` when it's even, `3 * n + 1` when it's odd.
  pub fn collatz(start: u64) -> impl Iterator<Item = u64> {
      gen move {
          let mut n = start;
          while n > 0 {
              yield n;
              if n == 1 {
                  break;
              }
              n = if n % 2 == 0 { n / 2 } else { 3 * n + 1 };
          }
      }
  }
  """
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: steady
title: Back to stable
goal: |
  `~/lab/steady` is a Rust 2024 library, pinned to nightly by its `rust-toolchain.toml`, with three feature gates:

      pub fn listing(items: &[&str]) -> String
      pub fn first_big(text: &str, min: u8) -> Option<u8>
      pub fn size(count: u32) -> Result<&'static str, !>
      pub fn label(items: &[&str]) -> String

  Its users build with stable Rust, so it has to build with stable too. Move it to the sandbox's default toolchain, with no feature gates and no warnings, and keep every function doing what it does now. A caller's `let Ok(size) = size(3);` has to keep working too: `size` can never fail.
hints:
  - "Build with nightly first, and read the warnings: they say which gates are for features that are stable already, and since which version."
  - "Is that version out on the default toolchain yet? `rustc --version` says which one it is."
  - "`!` has a stable stand-in for a `Result` that can't fail: `std::convert::Infallible`, an enum with no variants. A `let Ok(…) =` on it is accepted too."
  - "`intersperse` is unstable. A slice of `&str` has a stable method that does the same."
folder: /home/learner/lab/steady
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/steady/Cargo.toml ]; then
    pkg /home/learner/lab/steady 2024
    printf '[toolchain]\nchannel = "nightly"\n' > /home/learner/lab/steady/rust-toolchain.toml
    cat > /home/learner/lab/steady/src/lib.rs <<'RS'
  //! Labels for boxes.

  #![feature(let_chains)]
  #![feature(never_type)]
  #![feature(iter_intersperse)]

  /// The items, separated by commas: `a, b, c`.
  pub fn listing(items: &[&str]) -> String {
      items.iter().copied().intersperse(", ").collect()
  }

  /// The first number in `text`, a list separated by commas, if it parses and is at least `min`.
  pub fn first_big(text: &str, min: u8) -> Option<u8> {
      if let Some(first) = text.split(',').next()
          && let Ok(n) = first.trim().parse::<u8>()
          && n >= min
      {
          Some(n)
      } else {
          None
      }
  }

  /// The size of box that `count` items need. It never fails.
  pub fn size(count: u32) -> Result<&'static str, !> {
      Ok(if count > 9 { "big" } else { "small" })
  }

  /// The label for a box of `items`: its size, and what's in it.
  pub fn label(items: &[&str]) -> String {
      let Ok(size) = size(items.len() as u32);
      format!("{size}: {}", listing(items))
  }
  RS
  fi
checks:
  - name: Every function does what it did
    run: |
      sy-test /home/learner/lab/steady <<'RS'
      use steady::{first_big, label, listing, size};

      #[test]
      fn listings() {
          assert_eq!(listing(&["a", "b", "c"]), "a, b, c");
          assert_eq!(listing(&["x"]), "x");
          assert_eq!(listing(&[]), "");
      }

      #[test]
      fn first_numbers() {
          assert_eq!(first_big("12, 3", 10), Some(12));
          assert_eq!(first_big(" 10", 10), Some(10));
          assert_eq!(first_big("8,30", 10), None);
          assert_eq!(first_big("x,30", 1), None);
      }

      #[test]
      fn sizes_never_fail() {
          let Ok(small) = size(3);
          let Ok(big) = size(10);
          assert_eq!((small, big), ("small", "big"));
          assert_eq!(label(&["a", "b"]), "small: a, b");
      }
      RS
    expect: ok
    timeout: 180
  - name: It builds with the default toolchain, with no gates and no warnings
    run: |
      cd /home/learner/lab/steady || exit 1
      t=$(rustup show active-toolchain | cut -d ' ' -f 1); case $t in nightly*) t=nightly;; *) t=default;; esac
      b=$(cargo build -q 2>&1 | grep -c -E '^(warning|error)')
      g=$(cat src/*.rs | grep -c '#!\[feature')
      echo "toolchain=$t build=$b gates=$g"
    expect: "toolchain=default build=0 gates=0"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/steady
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/steady
  rm rust-toolchain.toml
  cat > src/lib.rs <<'RS'
  //! Labels for boxes.

  use std::convert::Infallible;

  /// The items, separated by commas: `a, b, c`.
  pub fn listing(items: &[&str]) -> String {
      items.join(", ")
  }

  /// The first number in `text`, a list separated by commas, if it parses and is at least `min`.
  pub fn first_big(text: &str, min: u8) -> Option<u8> {
      if let Some(first) = text.split(',').next()
          && let Ok(n) = first.trim().parse::<u8>()
          && n >= min
      {
          Some(n)
      } else {
          None
      }
  }

  /// The size of box that `count` items need. It never fails.
  pub fn size(count: u32) -> Result<&'static str, Infallible> {
      Ok(if count > 9 { "big" } else { "small" })
  }

  /// The label for a box of `items`: its size, and what's in it.
  pub fn label(items: &[&str]) -> String {
      let Ok(size) = size(items.len() as u32);
      format!("{size}: {}", listing(items))
  }
  RS
  cargo build
```
