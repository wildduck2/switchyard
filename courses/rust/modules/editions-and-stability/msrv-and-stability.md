---
id: msrv-and-stability
title: "MSRV and stability"
summary: "Stable Rust ships every six weeks, and code that compiles on one release compiles on the next. A library's users don't all follow along, so it says which compilers it supports with `rust-version`. This lesson sets it, sees what Cargo and Clippy check against it, and has the MSRV-aware resolver pick dependencies that support it."
minutes: 45
objectives:
  - "Explain the stability promise, the three release channels, and the six-week train"
  - "Set `rust-version`, read Cargo's errors about it, and know what it doesn't check"
  - "Find standard library items newer than the MSRV with Clippy's `incompatible_msrv`"
  - "Make the resolver pick dependencies that support the MSRV, with `resolver = \"3\"` or `incompatible-rust-versions`"
  - "Read what `cargo add`, `cargo info` and `cargo update` say about Rust versions"
sources:
  - title: "The Cargo Book: Rust Version"
    url: https://doc.rust-lang.org/cargo/reference/rust-version.html
  - title: "The Cargo Book: Dependency Resolution, Rust version"
    url: https://doc.rust-lang.org/cargo/reference/resolver.html#rust-version
  - title: "The Cargo Book: Configuration, resolver.incompatible-rust-versions"
    url: https://doc.rust-lang.org/cargo/reference/config.html#resolverincompatible-rust-versions
  - title: "The Rust Programming Language: How Rust is Made and “Nightly Rust”"
    url: https://doc.rust-lang.org/book/appendix-07-nightly-rust.html
  - title: "Clippy's lints: incompatible_msrv"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#incompatible_msrv
resources:
  - title: "The Cargo Book: Continuous Integration, verifying rust-version"
    url: https://doc.rust-lang.org/cargo/guide/continuous-integration.html#verifying-rust-version
    kind: guide
    note: "A CI job that builds with the MSRV's own toolchain, the one check that covers everything."
  - title: "The Clippy book: Specifying the minimum supported Rust version"
    url: https://doc.rust-lang.org/clippy/configuration.html#specifying-the-minimum-supported-rust-version
    kind: reference
    note: "The `msrv` key in `clippy.toml`, and the lints that read it."
  - title: "The Cargo Book: SemVer Compatibility"
    url: https://doc.rust-lang.org/cargo/reference/semver.html
    kind: reference
    note: "Which version to bump when a library raises its `rust-version`."
---
## Stability without stagnation

Every Rust release since 2015 has been a 1.x. The Book's appendix on how Rust is made calls the idea "stability without stagnation", and states its rule: "you should never have to fear upgrading to a new version of stable Rust. Each upgrade should be painless, but should also bring you new features, fewer bugs, and faster compile times."

So code that compiles with one stable release compiles with the later ones. Changes that would break code go into editions, which each crate chooses, as the last four lessons showed. The few left, like fixes for soundness bugs, are announced first, as warnings in the `future-incompatible` lint group, before a later release makes them errors.

The promise runs one way only. Each release adds to the language and the standard library, and code that uses the additions doesn't compile with the releases before. That's what this lesson is about.

## Three channels, every six weeks

```console runnable
$ rustup toolchain list
nightly-aarch64-unknown-linux-gnu
1.99.0-aarch64-unknown-linux-gnu (active, default)
$ rustc --version
rustc 1.99.0 (b940084d7 2026-09-28)
$ rustc +nightly --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ cargo +nightly --version
cargo 1.101.0-nightly (29c5daa1a 2026-10-07)
```

- The sandbox has two toolchains: release 1.99.0, the default, and a nightly. `rustc --version` prints the version, the commit the compiler was built from, and that commit's date: 1.99.0 is from 2026-09-28.
- The nightly is `1.101.0-nightly`, built from the commit of 2026-10-10: two versions ahead of stable. Beta, 1.100.0, is between them, and isn't installed here.

The Book's "train model": a nightly is built from the main branch every night. Every six weeks, a beta branch is cut from nightly, and the beta before it becomes the stable release, so a change spends about six weeks in beta, where it's tested, before stable. "Rust releases every six weeks, like clockwork." A version number is a date too: 1.100 comes six weeks after 1.99, and 1.101 six weeks after that, with what's on nightly today.

Support is short: "The Rust project supports the most recent stable version. When a new stable version is released, the old version reaches its end of life (EOL). This means each version is supported for six weeks."

Many users still build with an older compiler. A Linux distribution ships one rustc, and keeps it for years. A company tests one toolchain, and moves on a schedule. A library they depend on has to say which compilers it supports, from its *minimum supported Rust version*, its MSRV.

## `rust-version`

```console runnable
$ cargo new -q --lib ahead
$ cat Cargo.toml
[package]
name = "ahead"
version = "0.1.0"
edition = "2024"
rust-version = "1.101"

[dependencies]
$ cargo build; echo "exit $?"
error: rustc 1.99.0 is not supported by the following package:
  ahead@0.1.0 requires rustc 1.101

exit 101
$ cargo +nightly build; echo "exit $?"
   Compiling ahead v0.1.0 (/home/learner/lab/msrv/ahead)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
exit 0
$ cargo build --ignore-rust-version; echo "exit $?"
   Compiling ahead v0.1.0 (/home/learner/lab/msrv/ahead)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
exit 0
```

- `rust-version = "1.101"`: the package says it needs Rust 1.101 or newer.
- `cargo build` with 1.99.0 stops before it compiles anything: `rustc 1.99.0 is not supported by the following package`, and `ahead@0.1.0 requires rustc 1.101`. The Cargo book: an error that "avoids reporting a less direct diagnostic like invalid syntax or missing functionality in the standard library". It covers every target of the package: binaries, tests, examples, benchmarks. Cargo checks each package it builds, so a dependency with a higher `rust-version` stops the build the same way.
- `cargo +nightly build` builds: 1.101.0-nightly counts as 1.101. "Compiler pre-release identifiers such as -nightly will be ignored while checking the Rust version."
- `cargo build --ignore-rust-version` builds too, with the compiler that isn't supported. It's for users who want to try anyway.

```console runnable
$ grep rust-version Cargo.toml; cargo build
rust-version = "^1.70"
error: unexpected version requirement, expected a version like "1.32"
 --> Cargo.toml:5:16
  |
5 | rust-version = "^1.70"
  |                ^^^^^^^
$ grep rust-version Cargo.toml; cargo build
rust-version = "1.70.0-beta.1"
error: unexpected prerelease field, expected a version like "1.32"
 --> Cargo.toml:5:16
  |
5 | rust-version = "1.70.0-beta.1"
  |                ^^^^^^^^^^^^^^^
$ grep rust-version Cargo.toml; cargo build
rust-version = "1.80"
error: failed to parse manifest at `/home/learner/lab/msrv/ahead/Cargo.toml`

Caused by:
  rust-version 1.80 is incompatible with the version (1.85.0) required by the specified edition (2024)
$ grep rust-version Cargo.toml; cargo build
rust-version = "1.85"
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
```

- The value is a bare version: "it cannot include semver operators or pre-release identifiers". `^1.70` is an `unexpected version requirement`, and `1.70.0-beta.1` an `unexpected prerelease field`. Both errors say what a valid one looks like: `expected a version like "1.32"`.
- `rust-version = "1.80"` with `edition = "2024"`: `rust-version 1.80 is incompatible with the version (1.85.0) required by the specified edition (2024)`. An edition needs a compiler that knows it: 2018 needs 1.31, 2021 needs 1.56, and 2024 needs 1.85.
- `1.85` builds.

`rust-version` came in Rust 1.56. The Cargo book says, for each manifest key, which version of Cargo first reads it: `MSRV: Respected as of 1.56` for this one. A workspace can set one for all its packages, in `[workspace.package]`, with `rust-version.workspace = true` in each.

## What `rust-version` doesn't check

```console runnable
$ cargo new -q --lib words
$ cat Cargo.toml
[package]
name = "words"
version = "0.1.0"
edition = "2021"
rust-version = "1.70"

[dependencies]
$ cat src/lib.rs
use std::sync::LazyLock;

static WORDS: LazyLock<Vec<&str>> = LazyLock::new(|| "red green blue".split(' ').collect());

/// How many words there are.
pub fn count() -> usize {
    WORDS.len()
}

/// Whether `n`, if there is one, is under 10.
pub fn small(n: Option<u32>) -> bool {
    n.map_or(true, |n| n < 10)
}
$ cargo build
   Compiling words v0.1.0 (/home/learner/lab/msrv/words)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ cargo clippy
    Checking words v0.1.0 (/home/learner/lab/msrv/words)
warning: current MSRV (Minimum Supported Rust Version) is `1.70.0` but this item is stable since `1.80.0`
 --> src/lib.rs:3:15
  |
3 | static WORDS: LazyLock<Vec<&str>> = LazyLock::new(|| "red green blue".split(' ').collect());
  |               ^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#incompatible_msrv
  = note: `#[warn(clippy::incompatible_msrv)]` on by default

warning: current MSRV (Minimum Supported Rust Version) is `1.70.0` but this item is stable in a `const` context since `1.80.0`
 --> src/lib.rs:3:37
  |
3 | static WORDS: LazyLock<Vec<&str>> = LazyLock::new(|| "red green blue".split(' ').collect());
  |                                     ^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#incompatible_msrv

warning: current MSRV (Minimum Supported Rust Version) is `1.70.0` but this item is stable since `1.80.0`
 --> src/lib.rs:3:37
  |
3 | static WORDS: LazyLock<Vec<&str>> = LazyLock::new(|| "red green blue".split(' ').collect());
  |                                     ^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#incompatible_msrv

warning: `words` (lib) generated 3 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `words` says it supports Rust 1.70, and uses `LazyLock`, stable since 1.80. `cargo build`, with 1.99, builds it: Cargo compares `rust-version` with the compiler it's running, and that's all. With Rust 1.70 it doesn't build: `LazyLock` wasn't stable yet.
- `cargo clippy` checks it. Clippy's `incompatible_msrv` lint reads `rust-version`, and checks each item of the standard library the crate uses against the version that stabilized it: `current MSRV (Minimum Supported Rust Version) is 1.70.0 but this item is stable since 1.80.0`.
- Three warnings for one line: the type `LazyLock`, the function `LazyLock::new`, and `LazyLock::new` again, `stable in a const context since 1.80.0`, since it's called in a `static`'s value, where only `const fn`s can be called.

```console runnable
$ cat src/lib.rs
use std::sync::OnceLock;

fn words() -> &'static [&'static str] {
    static WORDS: OnceLock<Vec<&str>> = OnceLock::new();
    WORDS.get_or_init(|| "red green blue".split(' ').collect())
}

/// How many words there are.
pub fn count() -> usize {
    words().len()
}

/// Whether `n`, if there is one, is under 10.
pub fn small(n: Option<u32>) -> bool {
    n.map_or(true, |n| n < 10)
}
$ cargo clippy
    Checking words v0.1.0 (/home/learner/lab/msrv/words)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ grep rust-version Cargo.toml; cargo clippy
rust-version = "1.85"
    Checking words v0.1.0 (/home/learner/lab/msrv/words)
warning: this `map_or` can be simplified
  --> src/lib.rs:15:5
   |
15 |     n.map_or(true, |n| n < 10)
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unnecessary_map_or
   = note: `#[warn(clippy::unnecessary_map_or)]` on by default
help: use `is_none_or` instead
   |
15 -     n.map_or(true, |n| n < 10)
15 +     n.is_none_or(|n| n < 10)
   |

warning: `words` (lib) generated 1 warning (run `cargo clippy --fix --lib -p words -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `OnceLock`, stable since 1.70, does the job of `LazyLock`, with a bit more code: a function holds the `static`, and `get_or_init` runs the closure on the first call, and returns the value after that. Clippy is clean.
- `map_or(true, …)` passes at 1.70. With `rust-version = "1.85"`, Clippy's `unnecessary_map_or` suggests `n.is_none_or(|n| n < 10)`. `is_none_or` is stable since 1.82, and the lints that suggest newer APIs check the MSRV first, so they never suggest one the crate's users can't compile.

`clippy.toml` can set its own `msrv` for Clippy, and an item can take `#[clippy::msrv = "1.80"]`, for code that only builds with a feature that needs a newer compiler.

Clippy only knows the standard library's items. A language feature, like `let … else` from 1.65, isn't one, and neither is a dependency that needs a newer compiler. The only check that covers everything is a build with the MSRV's own compiler, `rustup toolchain install 1.70` and `cargo +1.70 check`, in CI. The Cargo book's CI guide has a job for it, and tools like `cargo-msrv` find the lowest version a crate builds with.

## `cargo info` and `cargo add`

```console runnable
$ cargo new -q --vcs none echo
$ cat Cargo.toml
[package]
name = "echo"
version = "0.1.0"
edition = "2021"
rust-version = "1.70"

[dependencies]
$ cargo info clap | sed -n '1,6p'
    Updating crates.io index
clap #argument #cli #arg #parser #parse
A simple to use, efficient, and full-featured Command Line Argument Parser
version: 4.4.18 (latest 4.6.7)
license: MIT OR Apache-2.0
rust-version: 1.70.0
documentation: https://docs.rs/clap/4.4.18
$ cargo add clap 2>&1 | sed -n '1,3p'
    Updating crates.io index
warning: ignoring clap@4.6.7 (which requires rustc 1.85) to maintain echo's rust-version of 1.70
      Adding clap v4.4.18 to dependencies
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
clap = "4.4.18"
$ cargo tree --depth 1
echo v0.1.0 (/home/learner/lab/msrv/echo)
└── clap v4.6.7
```

- `echo` is a binary, with `rust-version = "1.70"`. `cargo info clap` shows `version: 4.4.18 (latest 4.6.7)` and `rust-version: 1.70.0`. In a package with a `rust-version`, it shows the newest version that supports it, with the newest of all beside it.
- `cargo add clap`: `warning: ignoring clap@4.6.7 (which requires rustc 1.85) to maintain echo's rust-version of 1.70`, then `Adding clap v4.4.18 to dependencies`. The requirement it writes is `clap = "4.4.18"`.
- `cargo tree --depth 1`, the direct dependencies, says `clap v4.6.7`. `"4.4.18"` means 4.4.18 or any later 4.x, and the resolver picked the newest: 4.6.7, which needs Rust 1.85. `cargo add` picked one version, and `Cargo.lock` another.

Versions here are the newest on crates.io when this lesson was captured. Yours will be newer, and so will what they need.

## The MSRV-aware resolver

```console runnable
$ sed -n '1,7p' Cargo.toml
[package]
name = "echo"
version = "0.1.0"
edition = "2021"
rust-version = "1.70"
resolver = "3"

$ cargo update
    Updating crates.io index
     Locking 16 packages to highest Rust 1.70 compatible versions
 Downgrading anstream v1.0.0 -> v0.6.21
 Downgrading anstyle-parse v1.0.0 -> v0.2.7
 Downgrading clap v4.6.7 -> v4.4.18 (available: v4.6.7, requires Rust 1.85)
 Downgrading clap_builder v4.6.7 -> v4.4.18 (available: v4.6.7, requires Rust 1.85)
 Downgrading clap_lex v1.1.1 -> v0.6.0
 Downgrading strsim v0.11.1 -> v0.10.0
 Downgrading windows-sys v0.61.2 -> v0.60.2
      Adding windows-targets v0.53.5
      Adding windows_aarch64_gnullvm v0.53.1
      Adding windows_aarch64_msvc v0.53.1
      Adding windows_i686_gnu v0.53.1
      Adding windows_i686_gnullvm v0.53.1
      Adding windows_i686_msvc v0.53.1
      Adding windows_x86_64_gnu v0.53.1
      Adding windows_x86_64_gnullvm v0.53.1
      Adding windows_x86_64_msvc v0.53.1
$ cargo tree --depth 1
echo v0.1.0 (/home/learner/lab/msrv/echo)
└── clap v4.4.18
$ cargo update --ignore-rust-version --dry-run
    Updating crates.io index
     Locking 7 packages to highest compatible versions
    Updating anstream v0.6.21 -> v1.0.0
    Updating anstyle-parse v0.2.7 -> v1.0.0
    Updating clap v4.4.18 -> v4.6.7
    Updating clap_builder v4.4.18 -> v4.6.7
    Updating clap_lex v0.6.0 -> v1.1.1
    Updating strsim v0.10.0 -> v0.11.1
    Updating windows-sys v0.60.2 -> v0.61.2
    Removing windows-targets v0.53.5
    Removing windows_aarch64_gnullvm v0.53.1
    Removing windows_aarch64_msvc v0.53.1
    Removing windows_i686_gnu v0.53.1
    Removing windows_i686_gnullvm v0.53.1
    Removing windows_i686_msvc v0.53.1
    Removing windows_x86_64_gnu v0.53.1
    Removing windows_x86_64_gnullvm v0.53.1
    Removing windows_x86_64_msvc v0.53.1
warning: not updating lockfile due to dry run
```

- `resolver = "3"`, in `[package]`, and `cargo update`: `Locking 16 packages to highest Rust 1.70 compatible versions`. It goes down: `Downgrading clap v4.6.7 -> v4.4.18 (available: v4.6.7, requires Rust 1.85)`, and `clap_builder` with it. `anstream`, `anstyle-parse`, `clap_lex` and `strsim` go down too. `windows-sys` 0.60.2 depends on the `windows-targets` packages, which are added.
- `cargo tree --depth 1`: `clap v4.4.18`.
- `cargo update --ignore-rust-version --dry-run`: what the update would be without the `rust-version`. `Locking 7 packages to highest compatible versions`, back to 4.6.7, and `warning: not updating lockfile due to dry run`.

Resolver 3 changes one default: the setting `incompatible-rust-versions`, from `allow` to `fallback`. The Cargo book:

- `allow`: "treat rust-version-incompatible versions like any other version"
- `fallback`: "only consider rust-version-incompatible versions if no other version matched"

Resolver 3 needs Cargo 1.84 or newer, and edition 2024 makes it the default.

## When nothing fits

```console runnable
$ cargo generate-lockfile
    Updating crates.io index
     Locking 24 packages to highest Rust 1.70 compatible versions
      Adding clap v4.4.18 (available: v4.6.7, requires Rust 1.85)
      Adding clap_builder v4.4.18 (available: v4.6.7, requires Rust 1.85)
      Adding windows-link v0.2.1 (requires Rust 1.71)
$ cargo tree -i windows-link; cargo tree -i windows-link --target all
warning: nothing to print.

To find dependencies that require specific target platforms, try to use option `--target all` first, and then narrow your search scope accordingly.
windows-link v0.2.1
└── windows-targets v0.53.5
    └── windows-sys v0.60.2
        ├── anstyle-query v1.1.5
        │   └── anstream v0.6.21
        │       └── clap_builder v4.4.18
        │           └── clap v4.4.18
        │               └── echo v0.1.0 (/home/learner/lab/msrv/echo)
        └── anstyle-wincon v3.0.11
            └── anstream v0.6.21 (*)
$ grep '^clap' Cargo.toml; cargo update clap
clap = "4.5"
    Updating crates.io index
     Locking 6 packages to highest Rust 1.70 compatible versions
    Updating anstream v0.6.21 -> v1.0.0
    Updating anstyle-parse v0.2.7 -> v1.0.0
    Updating clap v4.4.18 -> v4.6.7 (requires Rust 1.85)
    Updating clap_builder v4.4.18 -> v4.6.7 (requires Rust 1.85)
    Updating clap_lex v0.6.0 -> v1.1.1 (requires Rust 1.85)
    Updating strsim v0.10.0 -> v0.11.1
$ cargo update clap
    Updating crates.io index
     Locking 6 packages to highest Rust 1.70 compatible versions
 Downgrading anstream v1.0.0 -> v0.6.21
 Downgrading anstyle-parse v1.0.0 -> v0.2.7
 Downgrading clap v4.6.7 -> v4.4.18 (available: v4.6.7, requires Rust 1.85)
 Downgrading clap_builder v4.6.7 -> v4.4.18 (available: v4.6.7, requires Rust 1.85)
 Downgrading clap_lex v1.1.1 -> v0.6.0
 Downgrading strsim v0.11.1 -> v0.10.0
```

- A new lock file, from nothing: 24 packages, and `Adding windows-link v0.2.1 (requires Rust 1.71)`, with no `available`. No version of `windows-link` that matches the requirement supports 1.70, so it took one that doesn't: "the resolver won't error but will instead pick a version, even if its potentially suboptimal."
- `cargo tree -i windows-link` shows what depends on it, `-i` for inverted, and has `nothing to print`. `cargo tree` shows what's built for this computer, Linux, and `windows-link` is only built for Windows. With `--target all`, its path: `windows-targets`, `windows-sys`, then `anstyle-query` and `anstyle-wincon`, both used by `anstream`, which `clap_builder` uses. On Windows, with Rust 1.70, this would stop the build.
- `clap = "4.5"`: every clap from 4.5 on needs 1.74 or more, so `cargo update clap` updates to `v4.6.7 (requires Rust 1.85)`. A requirement above every compatible version is the other way past `fallback`, with `--ignore-rust-version` and `cargo update --precise`.
- `"4.4.18"` again, and `cargo update clap` goes back down.

## Without resolver 3

```console runnable
$ cat .cargo/config.toml
[resolver]
incompatible-rust-versions = "fallback"
$ rm Cargo.lock; cargo generate-lockfile; cargo tree --depth 1
    Updating crates.io index
     Locking 24 packages to highest Rust 1.70 compatible versions
      Adding clap v4.4.18 (available: v4.6.7, requires Rust 1.85)
      Adding clap_builder v4.4.18 (available: v4.6.7, requires Rust 1.85)
      Adding windows-link v0.2.1 (requires Rust 1.71)
echo v0.1.0 (/home/learner/lab/msrv/echo)
└── clap v4.4.18
$ CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=allow cargo update --dry-run
    Updating crates.io index
     Locking 7 packages to highest compatible versions
    Updating anstream v0.6.21 -> v1.0.0
    Updating anstyle-parse v0.2.7 -> v1.0.0
    Updating clap v4.4.18 -> v4.6.7
    Updating clap_builder v4.4.18 -> v4.6.7
    Updating clap_lex v0.6.0 -> v1.1.1
    Updating strsim v0.10.0 -> v0.11.1
    Updating windows-sys v0.60.2 -> v0.61.2
    Removing windows-targets v0.53.5
    Removing windows_aarch64_gnullvm v0.53.1
    Removing windows_aarch64_msvc v0.53.1
    Removing windows_i686_gnu v0.53.1
    Removing windows_i686_gnullvm v0.53.1
    Removing windows_i686_msvc v0.53.1
    Removing windows_x86_64_gnu v0.53.1
    Removing windows_x86_64_gnullvm v0.53.1
    Removing windows_x86_64_msvc v0.53.1
warning: not updating lockfile due to dry run
```

- With `resolver = "3"` gone, `echo` is back to edition 2021's default, resolver 2. `.cargo/config.toml` sets `incompatible-rust-versions = "fallback"` in its `[resolver]` table, and the new lock file is the same as resolver 3's: `clap v4.4.18`.
- Cargo reads `.cargo/config.toml` in the folder it runs in and in every folder above it, then `~/.cargo/config.toml`, so the setting can be for one package, for everything under a folder, or for all of a user's packages.
- `CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=allow`, the same setting as an environment variable, overrides the file for one command. `--dry-run` shows the update.

## No `rust-version`

```console runnable
$ cargo new -q --vcs none latest
$ grep -E '^(edition|rust-version)' Cargo.toml; cargo add -q clap; cargo tree --depth 1
edition = "2024"
latest v0.1.0 (/home/learner/lab/msrv/latest)
└── clap v4.6.7
$ rm Cargo.lock; cargo generate-lockfile
    Updating crates.io index
     Locking 15 packages to highest Rust 1.99.0 compatible versions
```

- `cargo new` writes `edition = "2024"`, so resolver 3, and no `rust-version`: `cargo add clap`, and it's `clap v4.6.7`.
- `Locking 15 packages to highest Rust 1.99.0 compatible versions`: with no `rust-version`, the resolver uses the version of the compiler that runs it. With an older compiler, it picks the versions that compiler can build.

## Choosing an MSRV

Which versions to support is a trade-off, and the Cargo book's advice is to choose a policy, and say what it is, so users can compare it with theirs. "The simplest policy to support is to always use the latest Rust version." Its examples of others: "“N-2”, meaning “latest version with a 2 release grace window for updating”", or "Every version from this calendar year with a one year grace window for updating".

"Changing rust-version is assumed to be a minor incompatibility": raise it with a new minor version, 1.4.0 after 1.3.2, not in a patch. Users on older compilers can stay on 1.3.x, and with resolver 3, Cargo picks it for them.

## Check yourself

```quiz
id: nightly-version
question: "A package has `rust-version = \"1.101\"`. Stable is 1.99.0, and the nightly is `1.101.0-nightly`. Which of them builds it?"
options:
  - text: "The nightly only: Cargo ignores `-nightly`, and reads it as 1.101"
    correct: true
  - text: "Neither: a nightly is a pre-release, below 1.101.0"
    why: "\"Compiler pre-release identifiers such as -nightly will be ignored while checking the Rust version.\""
  - text: "Both, since `rust-version` is only advice"
    why: "With 1.99.0, Cargo stops: `rustc 1.99.0 is not supported by the following package`. `--ignore-rust-version` is the way past it."
explain: "1.101.0-nightly is the compiler that becomes 1.101, about twelve weeks later."
```

```quiz
id: build-checks-less
question: "A crate has `rust-version = \"1.70\"`, and calls `LazyLock::new`, stable since 1.80. What does `cargo build` with Rust 1.99 do?"
options:
  - text: "It builds: Cargo only compares `rust-version` with the compiler it's running"
    correct: true
  - text: "It fails, with `this item is stable since 1.80.0`"
    why: "That's Clippy's `incompatible_msrv`. Cargo doesn't look at which items the code uses."
  - text: "It builds with the 1.70 version of the standard library"
    why: "There's one standard library per toolchain, 1.99's here. `rust-version` doesn't change the compiler or its library."
explain: "`cargo clippy` finds standard library items newer than the MSRV. A build with the MSRV's own compiler finds everything."
```

```quiz
id: edition-floor
question: "Why is `rust-version = \"1.80\"` with `edition = \"2024\"` an error?"
options:
  - text: "Edition 2024 needs a compiler that knows it, 1.85 or newer, so the package can't support 1.80"
    correct: true
  - text: "`rust-version` has to be a three-part version, like `1.80.0`"
    why: "\"1.80\" is fine: \"a bare version number with at least one component\"."
  - text: "Edition 2024 sets `rust-version` itself, and doesn't allow another"
    why: "It doesn't set one. Without `rust-version`, there's no MSRV, and Cargo checks nothing."
explain: "`rust-version 1.80 is incompatible with the version (1.85.0) required by the specified edition (2024)`."
```

```quiz
id: add-and-lock
question: "With `rust-version = \"1.70\"` and resolver 2, `cargo add clap` writes `clap = \"4.4.18\"`, and `cargo tree` shows `clap v4.6.7`, which needs Rust 1.85. Why?"
options:
  - text: "\"4.4.18\" allows any 4.x from 4.4.18 on, and resolver 2 picks the newest, whatever Rust it needs"
    correct: true
  - text: "`cargo add` writes the newest version, and only warns"
    why: "It wrote 4.4.18, the newest that supports 1.70: `ignoring clap@4.6.7 (which requires rustc 1.85)`."
  - text: "`cargo tree` shows the newest version on crates.io, not the one in `Cargo.lock`"
    why: "`cargo tree` shows what's in the lock file. After `resolver = \"3\"` and `cargo update`, it says `clap v4.4.18`."
explain: "`cargo add` chooses the requirement, the resolver chooses the version. Resolver 2's `incompatible-rust-versions` is `allow`."
```

```quiz
id: no-fit
question: "With `incompatible-rust-versions = \"fallback\"` and `rust-version = \"1.70\"`, a dependency has no version in its requirement that supports 1.70. What does the resolver do?"
options:
  - text: "It picks one anyway, and says what Rust it needs: `(requires Rust 1.71)`"
    correct: true
  - text: "It stops with an error, so the lock file never has a version the MSRV can't build"
    why: "\"the resolver won't error but will instead pick a version, even if its potentially suboptimal.\""
  - text: "It leaves the dependency out of the lock file"
    why: "Every dependency has to be in the lock file. `Adding windows-link v0.2.1 (requires Rust 1.71)`."
explain: "`fallback`: \"only consider rust-version-incompatible versions if no other version matched\"."
```

```quiz
id: no-rust-version
question: "An edition 2024 package has no `rust-version`. Run with Rust 1.99.0, which versions does `cargo generate-lockfile` pick?"
options:
  - text: "The newest that support Rust 1.99.0, the compiler running it"
    correct: true
  - text: "The newest of all, whatever Rust they need, since there's no MSRV"
    why: "That's resolver 2. Edition 2024 means resolver 3: `Locking 15 packages to highest Rust 1.99.0 compatible versions`."
  - text: "The newest that support Rust 1.85, the edition's first compiler"
    why: "The edition sets what `rust-version` can be, not the resolver's version. Without `rust-version`, it's the running compiler's."
explain: "So a user with an older compiler gets dependencies that compiler can build, even from a package that says nothing."
```

```quiz
id: msrv-suggestions
question: "At `rust-version = \"1.70\"`, Clippy says nothing about `n.map_or(true, |n| n < 10)`. At `\"1.85\"` it suggests `n.is_none_or(…)`. Why the difference?"
options:
  - text: "`is_none_or` is stable since 1.82, and Clippy checks the MSRV before it suggests a newer API"
    correct: true
  - text: "Clippy's lints only run on crates with an MSRV of 1.85 or newer"
    why: "`incompatible_msrv` ran at 1.70. Only the lints that suggest newer APIs depend on the MSRV."
  - text: "`map_or` is deprecated since 1.82"
    why: "It isn't. The lint is `unnecessary_map_or`: `is_none_or` says the same thing in fewer words."
explain: "A suggestion the crate's users can't compile would be a bug. `incompatible_msrv` is the same check, the other way: code that's already there."
```

```quiz
id: train-timing
question: "A feature is stabilized today, in nightly 1.101.0. Stable is 1.99. When can a library with `rust-version = \"1.99\"` use it?"
options:
  - text: "Once 1.101 is released, in about twelve weeks, and the library raises `rust-version` to 1.101"
    correct: true
  - text: "Now, with `#![feature]`, since it's stable"
    why: "It's stable in 1.101, not in 1.99. `#![feature]` is for unstable features, on nightly only."
  - text: "In six weeks, in 1.100"
    why: "1.100 is in beta now, cut from nightly before this change. The change rides the next train: 1.101."
explain: "Raising `rust-version` is a minor version of the library: \"Changing rust-version is assumed to be a minor incompatibility\"."
```

```command
id: update-ignoring-msrv
question: "In `~/lab/msrv/echo`, show what `cargo update` would change if it ignored `rust-version`, without changing `Cargo.lock`."
accept: [cargo update --ignore-rust-version --dry-run]
pattern: '^cargo update(?=.* --ignore-rust-version( |$))(?=.* --dry-run( |$))( (--ignore-rust-version|--dry-run)){2}$'
placeholder: cargo update …
```

## Practice

```task
id: stamp
title: Keep the promise
goal: |
  `~/lab/stamp` is a library with `rust-version = "1.70"`: its users build it with Rust 1.70. It has four functions:

      pub fn stamp(n: usize) -> String
      pub fn sheets(count: u32, per_sheet: u32) -> u32
      pub fn postable(weight: Option<u32>) -> bool
      pub fn row(stamp: &str, count: usize) -> Vec<String>

  Each one's documentation says what it does, and it does it. It builds with Rust 1.99, but a recent change used parts of the standard library that are newer than 1.70, and it doesn't build with 1.70 any more.

  Change the code so that it uses nothing newer than Rust 1.70, and every function does what it does now, for every input. Keep `rust-version = "1.70"`, and don't turn off or change what Clippy checks the MSRV against.
hints:
  - "`cargo clippy` lists each item that's too new, and the version it's stable since."
  - "`LazyLock` is 1.80. A list of three fixed prefixes doesn't need a lazy value at all: a `const` array does."
  - "`div_ceil` is 1.73. `(count + per_sheet - 1) / per_sheet` overflows when `count` is near `u32::MAX`: count the full sheets, and add one if there's a remainder."
  - "`is_none_or` and `iter::repeat_n` are 1.82. `map_or` and `vec![value; count]` are much older."
folder: /home/learner/lab/stamp
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/stamp/Cargo.toml ]; then
    pkg /home/learner/lab/stamp 2021
    sed -i 's/^edition = "2021"$/edition = "2021"\nrust-version = "1.70"/' /home/learner/lab/stamp/Cargo.toml
    cat > /home/learner/lab/stamp/src/lib.rs <<'RS'
  //! Stamps for parcels.

  use std::sync::LazyLock;

  static PREFIXES: LazyLock<Vec<String>> =
      LazyLock::new(|| ["A", "B", "C"].iter().map(|p| p.to_string()).collect());

  /// The stamp for parcel `n`: a prefix, A, B and C in turn, a dash, and `n`, with at least 4 digits.
  pub fn stamp(n: usize) -> String {
      format!("{}-{:04}", PREFIXES[n % PREFIXES.len()], n)
  }

  /// How many sheets `count` stamps need, with `per_sheet` stamps on a sheet.
  pub fn sheets(count: u32, per_sheet: u32) -> u32 {
      count.div_ceil(per_sheet)
  }

  /// Whether a parcel can be posted: its weight, if it's known, is under 2000 grams.
  pub fn postable(weight: Option<u32>) -> bool {
      weight.is_none_or(|w| w < 2000)
  }

  /// A row of `count` copies of `stamp`.
  pub fn row(stamp: &str, count: usize) -> Vec<String> {
      std::iter::repeat_n(stamp.to_string(), count).collect()
  }
  RS
  fi
checks:
  - name: Every function does what it did
    run: |
      sy-test /home/learner/lab/stamp <<'RS'
      use stamp::{postable, row, sheets, stamp};

      #[test]
      fn stamps() {
          assert_eq!(stamp(0), "A-0000");
          assert_eq!(stamp(4), "B-0004");
          assert_eq!(stamp(29), "C-0029");
          assert_eq!(stamp(12345), "A-12345");
      }

      #[test]
      fn sheets_round_up() {
          assert_eq!(sheets(0, 10), 0);
          assert_eq!(sheets(10, 10), 1);
          assert_eq!(sheets(11, 10), 2);
          assert_eq!(sheets(u32::MAX, 2), 2_147_483_648);
          assert_eq!(sheets(u32::MAX, u32::MAX), 1);
      }

      #[test]
      fn posting() {
          assert!(postable(None));
          assert!(postable(Some(1999)));
          assert!(!postable(Some(2000)));
      }

      #[test]
      fn rows() {
          assert_eq!(row("A-0001", 3), ["A-0001", "A-0001", "A-0001"]);
          assert!(row("A-0001", 0).is_empty());
      }
      RS
    expect: ok
    timeout: 180
  - name: The MSRV is still 1.70, and Clippy still checks against it
    run: |
      cd /home/learner/lab/stamp || exit 1
      v=$(cargo metadata -q --format-version 1 --no-deps | grep -o '"rust_version":"[0-9.]*"' | cut -d '"' -f 4)
      o=$(grep -r -l -E 'incompatible_msrv|clippy::msrv|^[[:space:]]*msrv[[:space:]]*=' src Cargo.toml clippy.toml .clippy.toml 2>/dev/null | wc -l)
      echo "rust-version=$v overrides=$o"
    expect: "rust-version=1.70 overrides=0"
    timeout: 60
  - name: Clippy, with nothing newer than the MSRV, and rustfmt are clean
    run: sy-lint /home/learner/lab/stamp
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/stamp
  cat > src/lib.rs <<'RS'
  //! Stamps for parcels.

  const PREFIXES: [&str; 3] = ["A", "B", "C"];

  /// The stamp for parcel `n`: a prefix, A, B and C in turn, a dash, and `n`, with at least 4 digits.
  pub fn stamp(n: usize) -> String {
      format!("{}-{n:04}", PREFIXES[n % PREFIXES.len()])
  }

  /// How many sheets `count` stamps need, with `per_sheet` stamps on a sheet.
  pub fn sheets(count: u32, per_sheet: u32) -> u32 {
      count / per_sheet + u32::from(count % per_sheet != 0)
  }

  /// Whether a parcel can be posted: its weight, if it's known, is under 2000 grams.
  pub fn postable(weight: Option<u32>) -> bool {
      weight.map_or(true, |w| w < 2000)
  }

  /// A row of `count` copies of `stamp`.
  pub fn row(stamp: &str, count: usize) -> Vec<String> {
      vec![stamp.to_string(); count]
  }
  RS
  cargo clippy
```

```task
id: pinned
title: A lock file for Rust 1.70
goal: |
  `~/lab/pinned` is a small program with `rust-version = "1.70"`, in edition 2021, and one dependency, `clap = "4"`:

      $ cargo run -q -- hello -n 3
      hello hello hello

  Its `Cargo.lock` was made with the resolver's defaults, and has versions that need a newer Rust than 1.70, so it doesn't build with 1.70.

  Make `Cargo.lock` pick, for every package built on this computer, versions that support Rust 1.70, and keep it that way: a `cargo update` later must not bring back a version that needs a newer Rust. Keep `rust-version = "1.70"`, edition 2021 and a dependency on clap 4, and the program working.
hints:
  - "`cargo tree` shows what's locked now, and `cargo info clap` the newest clap that supports 1.70."
  - "`cargo update --precise` fixes the lock file once, and the next `cargo update` undoes it. The resolver needs a setting."
  - "Two ways: a resolver version in `Cargo.toml`, or `incompatible-rust-versions` in `.cargo/config.toml`. Then `cargo update`."
folder: /home/learner/lab/pinned
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/pinned/Cargo.toml ]; then
    pkg /home/learner/lab/pinned 2021
    sed -i 's/^edition = "2021"$/edition = "2021"\nrust-version = "1.70"/' /home/learner/lab/pinned/Cargo.toml
    printf 'clap = "4"\n' >> /home/learner/lab/pinned/Cargo.toml
    cat > /home/learner/lab/pinned/src/main.rs <<'RS'
  use clap::{value_parser, Arg, Command};

  fn main() {
      let matches = Command::new("pinned")
          .about("Says a word, a number of times")
          .arg(Arg::new("word").required(true))
          .arg(
              Arg::new("times")
                  .short('n')
                  .long("times")
                  .value_parser(value_parser!(u8))
                  .default_value("2"),
          )
          .get_matches();
      let word = matches.get_one::<String>("word").expect("word is required");
      let times = *matches.get_one::<u8>("times").expect("times has a default");
      println!("{}", vec![word.as_str(); usize::from(times)].join(" "));
  }
  RS
    (cd /home/learner/lab/pinned && cargo generate-lockfile -q)
  fi
checks:
  - name: The program works
    run: |
      cd /home/learner/lab/pinned || exit 1
      cargo run -q -- hello -n 3 2>&1 | tail -n 5
    expect: hello hello hello
    timeout: 300
  - name: Every package supports Rust 1.70, now and after cargo update
    run: |
      cd /home/learner/lab/pinned || exit 1
      host=$(rustc -vV | sed -n 's/^host: //p')
      newer() {
        cargo metadata -q --format-version 1 --filter-platform "$host" | python3 -c '
      import json, sys
      def v(s): return tuple(int(x) for x in (s.split(".") + ["0", "0"])[:3])
      d = json.load(sys.stdin)
      root = d["resolve"]["root"]
      bad = sorted(p["name"] for p in d["packages"] if p["id"] != root and p.get("rust_version") and v(p["rust_version"]) > (1, 70, 0))
      print(",".join(bad) or "none")'
      }
      now=$(newer)
      t=$(mktemp -d)
      tar --exclude=./target -cf - . | tar -xf - -C "$t"
      after=$(cd "$t" && cargo update -q 2>/dev/null && newer)
      rm -rf "$t"
      echo "now=$now after-update=${after:-error}"
    expect: "now=none after-update=none"
    timeout: 180
  - name: rust-version, edition and clap are kept
    run: |
      cd /home/learner/lab/pinned || exit 1
      cargo metadata -q --format-version 1 --no-deps | python3 -c '
      import json, sys
      p = json.load(sys.stdin)["packages"][0]
      clap = [d["req"] for d in p["dependencies"] if d["name"] == "clap"]
      print("rust-version=%s edition=%s clap=%s" % (p["rust_version"], p["edition"], clap[0].lstrip("^=~").split(".")[0] if clap else "none"))'
    expect: "rust-version=1.70 edition=2021 clap=4"
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/pinned
    expect: ok
    timeout: 240
solution: |
  cd /home/learner/lab/pinned
  sed -i 's/^rust-version = "1.70"$/rust-version = "1.70"\nresolver = "3"/' Cargo.toml
  cargo update
  cargo build
```
