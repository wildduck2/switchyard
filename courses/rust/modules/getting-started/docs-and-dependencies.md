---
id: docs-and-dependencies
title: "Docs and dependencies"
summary: "Add crates with `cargo add`, with a version requirement and features, take them out with `cargo remove`, and see where Cargo keeps what it reads from crates.io. Then build the documentation of a package and every crate it uses with `cargo doc` and read it in your browser, and install std's own documentation to look things up offline with `rustup doc`."
minutes: 50
objectives:
  - Add crates with `cargo add`, choose a version with `crate@version` and features with `--features`, and read what it prints and what it writes to `Cargo.toml` and `Cargo.lock`
  - Remove a crate with `cargo remove`, and find a crate's name, versions and features with `cargo search` and `cargo info`
  - Build documentation with `cargo doc`, read a page of it, and serve it on one of the sandbox's ports to open it in your browser
  - Install the `rust-docs` component, and find a page of std's documentation offline with `rustup doc --path`
sources:
  - title: The Cargo Book, cargo add
    url: https://doc.rust-lang.org/cargo/commands/cargo-add.html
  - title: The Cargo Book, cargo remove
    url: https://doc.rust-lang.org/cargo/commands/cargo-remove.html
  - title: The Cargo Book, cargo doc
    url: https://doc.rust-lang.org/cargo/commands/cargo-doc.html
  - title: The Cargo Book, Features of dependencies
    url: https://doc.rust-lang.org/cargo/reference/features.html#dependency-features
  - title: The Rust Programming Language, Reading the Local Documentation
    url: https://doc.rust-lang.org/book/ch01-01-installation.html#reading-the-local-documentation
  - title: The rustup book, Components
    url: https://rust-lang.github.io/rustup/concepts/components.html
resources:
  - title: How to read rustdoc output
    url: https://doc.rust-lang.org/rustdoc/how-to-read-rustdoc.html
    kind: guide
    note: "The parts of a documentation page, and the search bar's shortcuts: `S` to search, `?` for help."
  - title: docs.rs
    url: https://docs.rs/
    kind: docs
    note: Every crate published on crates.io, documented version by version, in the same pages `cargo doc` builds.
  - title: Serde
    url: https://serde.rs/
    kind: guide
    note: "Serde's own guide: the attributes the derive macros take, the data formats, and implementing `Serialize` by hand."
  - title: The Cargo Book, cargo info
    url: https://doc.rust-lang.org/cargo/commands/cargo-info.html
    kind: reference
    note: Everything `cargo info` can show about a crate, and how it picks the version to show.
  - title: The Cargo Book, Dependency Resolution
    url: https://doc.rust-lang.org/cargo/reference/resolver.html
    kind: reference
    note: How Cargo picks the versions it writes to `Cargo.lock`, and how the features asked of one crate add up.
---

## Crates from the command line

In the guessing game you added `rand` by typing a line under `[dependencies]`, as the Book does. `cargo add` writes that line for you, after asking crates.io's index which versions of the crate exist and what features it has, and `cargo remove` takes it out again. This lesson tries both on a new package, `crates_tour`, with two crates: **serde**, a framework for turning Rust values into data formats and back, and **serde_json**, which does it for JSON. Then it builds the documentation of every crate the package uses with `cargo doc`, and installs std's own documentation to read offline with `rustup doc`.

The practice tasks at the end follow the same steps, and the first three work in `~/lab/crates_tour`: their **Open in the editor** opens VS Code there.

```console runnable
$ cd /home/learner/lab
$ cargo new crates_tour
    Creating binary (application) `crates_tour` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd crates_tour
$ cat Cargo.toml
[package]
name = "crates_tour"
version = "0.1.0"
edition = "2024"

[dependencies]
```

The new package's `[dependencies]` table is empty. Lesson 3 read the rest of this file.

## cargo add

`cargo add` takes the names of one or more crates:

```console runnable
$ cargo add serde serde_json
    Updating crates.io index
      Adding serde v1.0.229 to dependencies
             Features:
             + std
             - alloc
             - derive
             - rc
             - serde_derive
             - unstable
      Adding serde_json v1.0.153 to dependencies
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
     Locking 11 packages to highest Rust 1.99.0 compatible versions
```

Line by line:

- **`Updating crates.io index`**: Cargo reads what crates.io's index says about `serde` and `serde_json`: every version published, and each one's dependencies and features. *Where crates come from*, below, looks at the index.
- **`Adding serde v1.0.229 to dependencies`**: the newest version, written under `[dependencies]`.
- **`Features:`**: the parts of the crate you can switch on. `+` is on, `-` is off. `std` is on because it is one of serde's default features; the others stay off until you ask for them. *Features*, below, needs one of them.
- **`Adding serde_json v1.0.153`** and its features: the same, for the second crate.
- **`Locking 11 packages to highest Rust 1.99.0 compatible versions`**: Cargo picked a version of the two crates and of everything they depend on, and wrote them to `Cargo.lock`, as the first `cargo build` did in the guessing game. The index was read again for the crates they depend on.

```console runnable
$ cat Cargo.toml
[package]
name = "crates_tour"
version = "0.1.0"
edition = "2024"

[dependencies]
serde = "1.0.229"
serde_json = "1.0.153"
```

`"1.0.229"` is the caret requirement from the guessing game: any 1.x version from 1.0.229 on. `cargo add` writes the version it found, so the requirement starts at the version you build and test with.

Now a program that uses them. Write it in `src/main.rs`:

```rust title="src/main.rs"
use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, Debug)]
struct Lesson {
    title: String,
    minutes: u32,
}

fn main() {
    let lesson = Lesson {
        title: String::from("Docs and dependencies"),
        minutes: 45,
    };

    let json = serde_json::to_string(&lesson).expect("Failed to write JSON");
    println!("{json}");

    let back: Lesson = serde_json::from_str(&json).expect("Failed to read JSON");
    println!("{back:?}");
}
```

- **`use serde::{Deserialize, Serialize};`** brings two names from serde: `Serialize`, a trait for values that can be written out in a data format, and `Deserialize`, for values that can be built from one.
- **`#[derive(Serialize, Deserialize, Debug)]`** above `struct Lesson` asks for code that implements those three traits for `Lesson`, generated when it compiles: a **derive macro** reads the struct's fields and writes the implementation. `Debug` is std's, and is what `{back:?}` prints with. [[structs-and-methods]] covers structs and `derive`; [[procedural-macros]] shows how derive macros work.
- **`serde_json::to_string(&lesson)`** writes the lesson as a string of JSON. It returns a `Result`, as `read_line` did in the guessing game, and `expect` takes the string out of it, or stops the program with its message.
- **`serde_json::from_str(&json)`** reads JSON back. `let back: Lesson` tells it what to build.

Run it:

```console runnable
$ cargo run
 Downloading crates ...
  Downloaded serde_json v1.0.153
   Compiling serde_core v1.0.229
   Compiling zmij v1.0.23
   Compiling serde v1.0.229
   Compiling serde_json v1.0.153
   Compiling memchr v2.8.3
   Compiling itoa v1.0.18
   Compiling crates_tour v0.1.0 (/home/learner/lab/crates_tour)
error: cannot find derive macro `Serialize` in this scope
   --> src/main.rs:3:10
    |
  3 | #[derive(Serialize, Deserialize, Debug)]
    |          ^^^^^^^^^
    |
note: `Serialize` is a trait, not a derive macro
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/serde_core-1.0.229/src/ser/mod.rs:234:1
    |
234 | pub trait Serialize {
    | ^^^^^^^^^^^^^^^^^^^
    = help: consider implementing `Serialize` for your type manually
…
For more information about this error, try `rustc --explain E0277`.
error: could not compile `crates_tour` (bin "crates_tour") due to 4 previous errors
```

The first build downloads serde_json 1.0.153; the other crates came with the sandbox. Then rustc stops at the `derive` line: there is a trait named `Serialize`, its `note:` points into serde's source, but no derive macro by that name. Two error[E0277] follow from it: without the derives, `Lesson` implements neither trait, so `to_string` and `from_str` refuse it.

The `help:` line is worth reading with care: implementing `Serialize` for `Lesson` by hand would work, but it is the long way round, and not what is wrong. serde has the derive macros, behind a feature that is off: `- derive` in what `cargo add` printed.

## Features

`cargo add` on a crate that is already in `Cargo.toml` changes its entry. The Cargo book: "When you add a package that is already present, the existing entry will be updated with the flags specified."

```console runnable
$ cargo add serde --features derive
    Updating crates.io index
      Adding serde v1.0.229 to dependencies
             Features:
             + derive
             + serde_derive
             + std
             - alloc
             - rc
             - unstable
```

`+ derive` is on now, and so is `+ serde_derive`: the `derive` feature switches on serde's optional dependency `serde_derive`, the crate that has the macros. There is no `Locking` line, because `Cargo.lock` had `serde_derive` and the four crates it uses from the start. Here is the lock right after `cargo add serde serde_json`, 12 packages, `crates_tour` and the 11 that `Locking` counted:

```console runnable
$ grep '^name = ' Cargo.lock
name = "crates_tour"
name = "itoa"
name = "memchr"
name = "proc-macro2"
name = "quote"
name = "serde"
name = "serde_core"
name = "serde_derive"
name = "serde_json"
name = "syn"
name = "unicode-ident"
name = "zmij"
```

`Cargo.lock` lists the dependencies of every platform, not just this one, and `serde_core` names `serde_derive` as a dependency on a platform that never exists, `cfg(any())`, to keep the two crates at the same version. So it is always locked, and only built when something needs it.

```console runnable
$ cat Cargo.toml
[package]
name = "crates_tour"
version = "0.1.0"
edition = "2024"

[dependencies]
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.153"
```

The entry is an inline table now, the form the Cargo book's own example uses: `# Enables the derive feature of serde.` above `serde = { version = "1.0.118", features = ["derive"] }`.

```console runnable
$ cargo run
   Compiling proc-macro2 v1.0.107
   Compiling unicode-ident v1.0.26
   Compiling quote v1.0.47
   Compiling serde v1.0.229
   Compiling syn v3.0.7
   Compiling serde_derive v1.0.229
   Compiling crates_tour v0.1.0 (/home/learner/lab/crates_tour)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3.74s
     Running `target/debug/crates_tour`
{"title":"Docs and dependencies","minutes":45}
Lesson { title: "Docs and dependencies", minutes: 45 }
```

Five crates compile that did not before. `serde_derive` is a **procedural macro**: a crate the compiler loads and runs while it compiles yours, and `proc-macro2`, `quote`, `syn` and `unicode-ident` are what it uses to read and write Rust code. `serde` compiles again, with the feature on. The program prints the lesson as JSON, with the field names as keys, then the `Lesson` it read back, as `Debug` shows it.

```console runnable
$ cargo tree
crates_tour v0.1.0 (/home/learner/lab/crates_tour)
├── serde v1.0.229
│   ├── serde_core v1.0.229
│   └── serde_derive v1.0.229 (proc-macro)
│       ├── proc-macro2 v1.0.107
│       │   └── unicode-ident v1.0.26
│       ├── quote v1.0.47
│       │   └── proc-macro2 v1.0.107 (*)
│       └── syn v3.0.7
│           ├── proc-macro2 v1.0.107 (*)
│           ├── quote v1.0.47 (*)
│           └── unicode-ident v1.0.26
└── serde_json v1.0.153
    ├── itoa v1.0.18
    ├── memchr v2.8.3
    ├── serde_core v1.0.229
    └── zmij v1.0.23
```

`cargo tree` draws what is built: `serde_derive` is marked `(proc-macro)`, and `(*)` marks a crate whose dependencies were drawn above already. `serde_core` appears twice, once under each crate that uses it, and is built once.

## Version requirements

`crate@version` sets the requirement, instead of the newest version:

```console runnable
$ cargo add rand@0.8
    Updating crates.io index
      Adding rand v0.8 to dependencies
             Features as of v0.8.0:
             + alloc
             + getrandom
             + libc
             + rand_chacha
             + rand_hc
             + std
             + std_rng
             - log
             - nightly
             - packed_simd
             - serde
             - serde1
             - simd_support
             - small_rng
    Updating crates.io index
     Locking 11 packages to highest Rust 1.99.0 compatible versions
      Adding cfg-if v1.0.5
      Adding getrandom v0.2.17
      Adding libc v0.2.190
      Adding ppv-lite86 v0.2.21
      Adding rand v0.8.8 (available: v0.10.3)
      Adding rand_chacha v0.3.1
      Adding rand_core v0.6.4
      Adding syn v2.0.119
      Adding wasi v0.11.1+wasi-snapshot-preview1
      Adding zerocopy v0.8.62
      Adding zerocopy-derive v0.8.62
```

- **`Adding rand v0.8 to dependencies`**: the requirement is `0.8`, any 0.8.x version.
- **`Features as of v0.8.0`**: features can change from one version to the next, and the requirement allows 0.8.0, so Cargo lists the features of the oldest version it allows.
- **`Locking 11 packages`**: rand 0.8 and what it needs, 11 more packages. **`Adding rand v0.8.8 (available: v0.10.3)`**: Cargo locked 0.8.8, the newest 0.8, and says there is a newer version that the requirement leaves out.
- **`syn v2.0.119`**, beside the `syn` 3.0.7 that serde_derive uses: to Cargo, two major versions of a crate are two different crates, and one build can have both.
- **`wasi v0.11.1+wasi-snapshot-preview1`** is a dependency of `getrandom` on WebAssembly's WASI platform only. It is in `Cargo.lock` for the same reason as `serde_derive`, and is never built here.

```console runnable
$ grep -A4 '^\[dependencies\]' Cargo.toml
[dependencies]
rand = "0.8"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.153"
$ cargo tree --depth 1
crates_tour v0.1.0 (/home/learner/lab/crates_tour)
├── rand v0.8.8
├── serde v1.0.229
└── serde_json v1.0.153
$ grep -c '^name = ' Cargo.lock
23
```

`cargo add` keeps `[dependencies]` sorted by name. `cargo tree --depth 1` shows the direct dependencies only. The lock has 23 packages now.

## cargo remove

```console runnable
$ cargo remove rand
    Removing rand from dependencies
$ grep -A4 '^\[dependencies\]' Cargo.toml
[dependencies]
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.153"
$ grep -c '^name = ' Cargo.lock
12
$ grep -c '^name = "rand' Cargo.lock
0
```

`cargo remove` deletes the line from `Cargo.toml` and updates `Cargo.lock`: the 11 packages only `rand` needed are gone, and no package whose name starts with `rand` is left.

Removing a crate that is not there, or adding one that does not exist, is an error:

```console runnable
$ cargo remove rand
    Removing rand from dependencies
error: the dependency `rand` could not be found in `dependencies`
$ cargo add serde_jsonn
    Updating crates.io index
error: the crate `serde_jsonn` could not be found in registry index.
```

`Removing rand from dependencies` is printed before Cargo finds no `rand` to remove. `serde_jsonn` is a typo: the index has no crate by that name, and `cargo search`, below, finds names.

### Other tables

Crates that only tests, examples and benchmarks use go under `[dev-dependencies]`, with `--dev`. `--dry-run` shows what `cargo add` would do, and writes nothing:

```console runnable
$ cargo add --dev tempfile --dry-run
    Updating crates.io index
      Adding tempfile v3.27.0 to dev-dependencies
             Features:
             + getrandom
             - nightly
warning: aborting add due to dry run
$ grep -c tempfile Cargo.toml
0
```

`warning: aborting add due to dry run`: `Cargo.toml` has no `tempfile`. Without `--dry-run`, the line would go under `[dev-dependencies]`, and `cargo remove --dev tempfile` would take it out; `--build` is the same for build scripts. [[testing]] uses dev-dependencies.

## Finding a crate

```console runnable
$ cargo search serde_json --limit 3
serde_json = "1.0.153"                # A JSON serialization file format
serde_json_borrow = "0.9.0"           # Provides JSON deserialization into a borrowed DOM
serde_json_path_to_error = "0.1.5"    # A drop in replacement for serde_json where detailed errors are the default
... and 14159 crates more (use --limit N to see more)
note: to learn more about a package, run `cargo info <name>`
```

`cargo search` asks crates.io. Each line is a crate with its newest version, in the form of a line for `[dependencies]`, and its description; the count of crates more grows as crates are published. `cargo info` shows one crate:

```console runnable
$ cargo info serde_json
serde_json #json #serde #serialization
A JSON serialization file format
version: 1.0.153
license: MIT OR Apache-2.0
rust-version: 1.71
documentation: https://docs.rs/serde_json
repository: https://github.com/serde-rs/json
crates.io: https://crates.io/crates/serde_json/1.0.153
features:
 +default             = [std]
  std                 = [memchr/std, serde_core/std]
  alloc               = [serde_core/alloc]
  arbitrary_precision = []
  float_roundtrip     = []
  indexmap            = [dep:indexmap]
  preserve_order      = [indexmap, std]
  raw_value           = []
  unbounded_depth     = []
note: to see how you depend on serde_json, run `cargo tree --invert serde_json@1.0.153`
```

- **`version: 1.0.153`**: the version described.
- **`license`**, and **`rust-version: 1.71`**: the oldest Rust it builds with.
- **`documentation: https://docs.rs/serde_json`**: docs.rs builds the documentation of every crate published on crates.io, the same pages `cargo doc` builds below.
- **`features:`** every feature and what it switches on. `+default = [std]`: the `+` marks what is on by default. `std = [memchr/std, serde_core/std]` switches on the `std` feature of two of its dependencies, and `indexmap = [dep:indexmap]` an optional dependency.

## Where crates come from

The index is a file per crate on index.crates.io, with a line of JSON per version:

```console runnable
$ curl -s https://index.crates.io/se/rd/serde_json | wc -l
185
$ curl -s https://index.crates.io/se/rd/serde_json | tail -n 1 | jq -r '.name, .vers, .rust_version, .yanked'
serde_json
1.0.153
1.71
false
$ curl -s https://index.crates.io/se/rd/serde_json | tail -n 1 | jq -r '.deps[] | "\(.kind) \(.name) \(.req)" + (if .optional then " optional" else "" end) + (if .target then " for " + .target else "" end)'
dev automod ^1.0.11
normal indexmap ^2.2.3 optional
dev indoc ^2.0.2
normal itoa ^1.0
normal memchr ^2
dev ref-cast ^1.0.18
dev rustversion ^1.0.13
normal serde ^1.0.220 for cfg(any())
dev serde ^1.0.194
dev serde_bytes ^0.11.10
normal serde_core ^1.0.220
dev serde_derive ^1.0.166
dev serde_stacker ^0.1.8
dev trybuild ^1.0.108
normal zmij ^1.0
```

185 versions of serde_json today. The last line is 1.0.153: its `rust_version`, `yanked` (true for a version taken back by its authors, which Cargo no longer picks for a new lock), and its dependencies. Those marked `dev` are for serde_json's own tests, and Cargo never gets them for you; `indexmap` is the optional one behind a feature, and `serde ... for cfg(any())` is the same trick as `serde_derive`'s. Cargo reads these lines when it prints `Updating crates.io index`, and keeps them, with the crates it downloads, in `~/.cargo/registry`:

```console runnable
$ ls ~/.cargo/registry
CACHEDIR.TAG
cache
index
src
$ ls ~/.cargo/registry/index
index.crates.io-1949cf8c6b5b557f
$ ls ~/.cargo/registry/cache/*/ | grep '^serde_json-'
serde_json-1.0.140.crate
serde_json-1.0.152.crate
serde_json-1.0.153.crate
serde_json-1.0.64.crate
$ ls ~/.cargo/registry/src/*/ | grep '^serde_json-'
serde_json-1.0.140
serde_json-1.0.152
serde_json-1.0.153
serde_json-1.0.64
```

`index` holds the index lines Cargo read, `cache` the `.crate` files it downloaded, compressed, and `src` the same crates unpacked: the folder rustc's `note:` pointed into when the derive was missing. Every project in the sandbox shares them. 1.0.153 is the one the first build downloaded; the others came with the sandbox.

## Without a network

`cargo add` reads the index every time, so with no network it fails. A proxy that refuses every connection plays the part here:

```console runnable
$ cargo add rand@0.8 --config 'http.proxy="http://127.0.0.1:9"' --config 'net.retry=0'
    Updating crates.io index
error: failed to load source for dependency `rand`

Caused by:
  unable to update registry `crates-io`

Caused by:
  download of config.json failed

Caused by:
  [7] Could not connect to server (Failed to connect to index.crates.io:443 over proxy 127.0.0.1 after 0 ms: Could not connect to server)
```

`--offline` makes Cargo use only what it has, the crates the sandbox came with among them:

```console runnable
$ cargo add rand@0.8 --offline
      Adding rand v0.8 to dependencies
             Features as of v0.8.8:
             + alloc
             + getrandom
             + libc
             + rand_chacha
             + std
             + std_rng
             - log
             - min_const_gen
             - nightly
             - serde
             - serde1
             - small_rng
     Locking 14 packages to highest Rust 1.99.0 compatible versions
      Adding rand v0.8.8 (available: v0.10.3)
```

The features listed are those of v0.8.8, the 0.8 version the sandbox has. `Locking 14 packages`: this new package had no `Cargo.lock` yet, so every package `rand` needs counts, `proc-macro2`, `quote` and `unicode-ident` among them, which crates_tour had locked already. For a new lock, Cargo prints an `Adding` line only for a package with something to add, such as the newer `rand` there is. The Cargo book warns about offline work: "Beware that this may result in different dependency resolution than online mode."

## cargo doc

The Book, in the guessing game chapter: "Another neat feature of Cargo is that running the `cargo doc --open` command will build documentation provided by all your dependencies locally and open it in your browser."

```console runnable
$ cargo doc
    Checking unicode-ident v1.0.26
 Documenting unicode-ident v1.0.26
    Checking proc-macro2 v1.0.107
 Documenting proc-macro2 v1.0.107
    Checking quote v1.0.47
    Checking serde_core v1.0.229
 Documenting quote v1.0.47
 Documenting syn v3.0.7
    Checking syn v3.0.7
    Checking zmij v1.0.23
 Documenting serde_core v1.0.229
    Checking itoa v1.0.18
    Checking memchr v2.8.3
 Documenting serde_derive v1.0.229
 Documenting zmij v1.0.23
 Documenting itoa v1.0.18
 Documenting memchr v2.8.3
 Documenting serde v1.0.229
 Documenting serde_json v1.0.153
    Checking serde_json v1.0.153
    Checking serde v1.0.229
 Documenting crates_tour v0.1.0 (/home/learner/lab/crates_tour)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 4.21s
   Generated /home/learner/lab/crates_tour/target/doc/crates_tour/index.html
```

`cargo doc` runs rustdoc on every crate the package uses, then on the package. Each dependency gets two lines: `Checking`, which compiles it as `cargo check` does, because documenting a crate needs what the compiler knows about the crates it uses, and `Documenting`, which writes its pages. The order of the lines changes from run to run: Cargo does several at once. `Generated` names the package's first page.

```console runnable
$ ls target/doc
crates.js
crates_tour
help.html
itoa
memchr
proc_macro2
quote
search.index
serde
serde_core
serde_derive
serde_json
settings.html
src
src-files.js
static.files
syn
trait.impl
type.impl
unicode_ident
zmij
```

A folder per crate, named as the crate is in code: `proc_macro2`, with an underscore where the package's name has a dash. Beside them, `search.index` for the search bar, `src` with each crate's source as pages, and `static.files` with the pages' styles, scripts and fonts.

```console runnable
$ ls target/doc/crates_tour
all.html
fn.main.html
index.html
sidebar-items.js
struct.Lesson.html
```

A page per item, named `<kind>.<name>.html`: `struct.Lesson.html`, `fn.main.html`, and `index.html` for the crate itself. `Lesson` and `main` are private, but there all the same: the Cargo book says `--document-private-items` "will be enabled by default if documenting a binary target".

### Opening the docs

```console runnable
$ cargo doc --open
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
     Opening /home/learner/lab/crates_tour/target/doc/crates_tour/index.html
```

`--open` builds, then opens the first page in a browser, but the sandbox has no browser, so nothing opens. The Cargo book: "This will use your default browser unless you define another one in the `BROWSER` environment variable or use the `doc.browser` configuration option." With `BROWSER=echo`, the browser is `echo`, which prints the path it is given:

```console runnable
$ BROWSER=echo cargo doc --open
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
     Opening /home/learner/lab/crates_tour/target/doc/crates_tour/index.html
/home/learner/lab/crates_tour/target/doc/crates_tour/index.html
```

To read the pages in your own browser, serve `target/doc` over HTTP on a port the sandbox publishes. The Sandbox page lists them under **Ports on localhost**: 8080 to 8089, each one passed to the same port in the sandbox. Python's built-in server will do, run in the package's folder:

```console runnable
$ python3 -m http.server 8080 -d target/doc
Serving HTTP on 0.0.0.0 port 8080 (http://0.0.0.0:8080/) ...
172.19.0.1 - - [11/Oct/2026 14:55:11] "GET /crates_tour/index.html HTTP/1.1" 200 -
```

Then open <http://localhost:8080/crates_tour/index.html> on your machine.

- **`Serving HTTP on 0.0.0.0 port 8080`**: the server listens on `0.0.0.0`, every address the sandbox has, which is how the published port reaches it. The address to open is still `localhost`, on your machine.
- Each request gets a line: where it came from (`172.19.0.1`, the sandbox network's gateway, which is how your browser's requests arrive; yours may differ), the time, the request, and the status: `200` is found, `404` not found.

The server runs until you stop it, so start it in a second terminal, or stop it with Ctrl-C when you are done:

```console runnable
$ python3 -m http.server 8080 -d target/doc
Serving HTTP on 0.0.0.0 port 8080 (http://0.0.0.0:8080/) ...
^C
Keyboard interrupt received, exiting.
```

### A documentation page

The page for `Lesson` has the parts the rustdoc book describes. At the top, **Struct Lesson** and a link to its source. Then the docs: `Lesson` has no doc comment yet ([[tooling]] writes them), so the page starts with its definition and **Fields**. Then three lists:

- **Trait Implementations**: `impl Debug for Lesson`, `impl<'de> Deserialize<'de> for Lesson` and `impl Serialize for Lesson`, the three derives.
- **Auto Trait Implementations**: traits such as `Send` and `Sync` that the compiler implements by itself for a type whose fields have them. [[concurrency]] says what they mean.
- **Blanket Implementations**: traits implemented for every type that meets a condition, such as `From<T> for T`, and serde's `DeserializeOwned` for every type that implements `Deserialize`.

The left side has the crate's name and version, `crates_tour 0.1.0`, and links to the page's sections. The search bar is at the top: `S` jumps to it, and it takes paths, such as `serde_json::to_string` here or `Vec::new` in std's docs. `?` lists the other shortcuts. In VS Code, pointing at a name shows the same documentation, read from the source (lesson 4).

### Only the package

The Cargo book: "Documentation generation is cumulative: existing doc files in the target directory are preserved across different `cargo doc` invocations. To remove existing generated docs, pass `--doc` to cargo-clean(1)."

```console runnable
$ cargo clean --doc
     Removed 1228 files, 40.7MiB total
$ cargo doc --no-deps
 Documenting crates_tour v0.1.0 (/home/learner/lab/crates_tour)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
   Generated /home/learner/lab/crates_tour/target/doc/crates_tour/index.html
$ ls target/doc
crates.js
crates_tour
help.html
search.index
settings.html
src
src-files.js
static.files
trait.impl
```

`cargo clean --doc` removed `target/doc`, 1,228 files. `--no-deps` documents only the package, so there is one crate folder. Without the clean, the dependencies' folders from the first run would still be there.

## std's documentation, offline

The Book's installation chapter: "The installation of Rust also includes a local copy of the documentation so that you can read it offline. Run `rustup doc` to open the local documentation in your browser." That copy is the `rust-docs` component, and lesson 2 found it missing from the sandbox:

```console runnable
$ rustup component list --installed | grep -c docs
0
$ rustup doc --path std::vec::Vec
info: `rust-docs` not installed in toolchain `1.99.0-aarch64-unknown-linux-gnu`
help: run `rustup component add --toolchain 1.99.0-aarch64-unknown-linux-gnu rust-docs` to install it
error: unable to view documentation which is not installed
```

- **`info:`** what is missing, from which toolchain: 1.99.0 for `aarch64-unknown-linux-gnu`, a 64-bit Arm machine (`x86_64` on Intel and AMD).
- **`help:`** the command that installs it.
- **`error:`** and exit status 1.

The rustup book's list of components says of it: "This is a local copy of the Rust documentation. Use the `rustup doc` command to open the documentation in a web browser."

```console runnable
$ rustup component add rust-docs
info: downloading component rust-docs
    rust-docs installed                       23.16 MiB
$ rustup component list --installed | grep docs
rust-docs-aarch64-unknown-linux-gnu
```

The download is 23 MiB, compressed. Unpacked, it is much more, which is why the sandbox does not come with it:

```console runnable
$ du -sh $(rustc --print sysroot)/share/doc/rust/html
914M	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html
$ find $(rustc --print sysroot)/share/doc/rust/html -type f | wc -l
65979
```

914 MiB in 65,979 files: std, `core` and `alloc`, every book (the Book, Rust by Example, the Reference, the Cargo, rustc and rustdoc books, the Rustonomicon and more) and the index of error codes. It goes in the toolchain's folder, not `~/lab`, so a sandbox reset leaves it there.

### rustup doc --path

`rustup doc` opens a page in a browser, and `--path` prints the page's file instead:

```console runnable
$ rustup doc --path
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/index.html
$ rustup doc --path --std
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/index.html
$ rustup doc --path --book
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/book/index.html
```

With no topic, the index of all of it; `--std`, std's first page; `--book`, the Book. `rustup doc --help` has a flag for each book. A topic is the path of an item:

```console runnable
$ rustup doc --path std::vec::Vec
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/vec/struct.Vec.html
$ rustup doc --path std::collections::HashMap
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/collections/struct.HashMap.html
$ rustup doc --path usize
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/primitive.usize.html
$ rustup doc --path fn
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/keyword.fn.html
$ rustup doc --path 'println!'
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/macro.println!.html
$ rustup doc --path std::fs
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/fs/index.html
$ rustup doc --path std::fs::read_to_string
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/fs/fn.read_to_string.html
$ rustup doc --path std::iter::Iterator
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/iter/trait.Iterator.html
```

The files are named as in `target/doc`: `struct.Vec.html`; `primitive.usize.html` for a type built into the language; `keyword.fn.html`, a page about the keyword; `macro.println!.html`, a short page that sends you on to `macro.println.html`; `fn.read_to_string.html`; `trait.Iterator.html`; and `index.html` for a module. Two topics that fail:

```console runnable
$ rustup doc --path Vec
error: No document for 'Vec'
$ rustup doc --path std::iter::Iterator::map
error: No document for 'std::iter::Iterator::map'
```

A topic needs its whole path: `Vec` alone is not one. And methods are not topics: `map` is on `Iterator`'s page, where the browser's search finds it as `Iterator::map`.

### Reading it in your browser

```console runnable
$ rustup doc --std
info: opening docs named `std` in your browser
$ rustup doc --serve --std
info: serving docs at http://127.0.0.1:34873/std/index.html (press Ctrl-C to stop)
```

`rustup doc --std` "opens" std's page in the browser the sandbox does not have. `--serve` runs a server, but it listens on `127.0.0.1` inside the sandbox, on a port picked at random, and your browser cannot reach it: only ports 8080 to 8089 are published, and a server must listen on `0.0.0.0` to be reached through them. Ctrl-C stops it. Serve the folder with Python instead, on another free port:

```console runnable
$ python3 -m http.server 8081 -d "$(rustc --print sysroot)/share/doc/rust/html"
Serving HTTP on 0.0.0.0 port 8081 (http://0.0.0.0:8081/) ...
172.19.0.1 - - [11/Oct/2026 14:55:11] "GET /std/index.html HTTP/1.1" 200 -
```

`rustc --print sysroot` prints the toolchain's folder (lesson 1). Open <http://localhost:8081/std/index.html>, std's first page, with a tour of the library; `/book/index.html` is the Book. On your own machine, with Rust installed by rustup, `rustup doc --std` opens the page in your browser directly.

### An answer, offline

Say you want to know what `std::env::args` does:

```console runnable
$ rustup doc --path std::env::args
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/share/doc/rust/html/std/env/fn.args.html
```

At <http://localhost:8081/std/env/fn.args.html>, the page's title is **Function args**, and its first line answers: "Returns the arguments that this program was started with (normally passed via the command line)." Below it are **Panics**, the cases where it stops the program, and **Examples**. std's pages have the same parts as `Lesson`'s.

```quiz
id: derive-feature
question: "`Cargo.toml` has `serde = \"1.0.229\"`, and `#[derive(Serialize)]` fails with cannot find derive macro `Serialize` in this scope. What makes the macro available?"
options:
  - text: "`cargo add serde --features derive`"
    correct: true
  - text: "`cargo update serde`"
    why: "The version is not the problem: no version of serde has the derive macros with the `derive` feature off."
  - text: "`use serde::Serialize;` at the top of the file"
    why: The program has that already. It brings in the trait; the derive macro of the same name is only there with the `derive` feature.
explain: "`--features derive` updates the entry to `serde = { version = \"1.0.229\", features = [\"derive\"] }`, which switches on serde's optional dependency `serde_derive`, the crate with the macros."
```

```quiz
id: remove-lock
question: After `cargo remove rand`, what happens to the packages in `Cargo.lock` that only `rand` needed?
options:
  - text: "`cargo remove` takes them out of `Cargo.lock` at once"
    correct: true
  - text: They stay until the next `cargo update`
    why: "`cargo remove` updates `Cargo.lock` itself: the lock went from 23 packages to 12."
  - text: They stay, because `Cargo.lock` lists the dependencies of every platform
    why: It lists every platform's dependencies of the packages that are still used. Nothing uses `rand` any more.
explain: "`cargo remove` edits `Cargo.toml` and then updates `Cargo.lock` to match, as a build would."
```

```quiz
id: no-deps
question: "You run `cargo doc`, then `cargo doc --no-deps`. What does `target/doc` have?"
options:
  - text: The package's pages, and every dependency's pages from the first run
    correct: true
  - text: Only the package's pages
    why: "That takes `cargo clean --doc` first. `--no-deps` skips documenting the dependencies; it does not remove their pages."
  - text: "Nothing: `--no-deps` removes `target/doc` before it starts"
    why: Documentation generation is cumulative, and only `cargo clean --doc` removes it.
explain: "The Cargo book: \"existing doc files in the target directory are preserved across different `cargo doc` invocations.\""
```

```quiz
id: serve-port
question: "`rustup doc --serve --std` prints an address, but your browser cannot open it. Why?"
options:
  - text: "The server listens on `127.0.0.1` inside the sandbox, on a port the sandbox does not publish"
    correct: true
  - text: "`rust-docs` is not installed"
    why: Then `rustup doc` would say rust-docs is not installed and stop with an error, instead of serving.
  - text: "Browsers refuse addresses that start with `http://`"
    why: "<http://localhost:8081> opens: Python's server listens on `0.0.0.0`, on a port the sandbox publishes."
explain: The sandbox publishes ports 8080 to 8089, to servers that listen on every address. Serve the folder with `python3 -m http.server 8081 -d ...` instead.
```

```quiz
id: where-crates-live
question: "What are the three folders under `~/.cargo/registry`?"
options:
  - text: "`index`, the index lines Cargo read; `cache`, the compressed `.crate` files it downloaded; and `src`, the same crates unpacked — shared by every project on the machine"
    correct: true
  - text: "One per registry, one per crate and one per version"
    why: "The split is by kind of file, not by crate: every registry's index lives under `index`, every download under `cache`."
  - text: "`index`, `build` and `doc`"
    why: "Builds go in the project's own `target/`, and `cargo doc` writes into `target/doc`."
  - text: "A copy of crates.io, a lock file and a log"
    why: "The index is a file per crate rather than a copy of the site, and the lock file belongs to the project."
explain: "That `src` folder is where a compiler note points when a derive macro is missing: the dependency's own source, on disk, ready to read."
```

```quiz
id: offline-resolution
question: "`cargo add rand@0.8 --offline` succeeds on a machine with no network. What is the catch?"
options:
  - text: "It can only choose among the versions already downloaded, so the Cargo book warns that offline mode may resolve dependencies differently than online"
    correct: true
  - text: "Nothing: `--offline` reads the index from the lock file, so the answer is the same"
    why: "The lock file records what was chosen before; it is not an index of what exists."
  - text: "It adds the dependency without checking that it exists at all"
    why: "The crate has to be in the local registry already, which is why the features it printed are the local version's."
  - text: "It downgrades every other dependency to its oldest version"
    why: "Nothing else moves; only the new requirement is resolved against what is there."
explain: "The features it lists are the ones of the version it found locally, which is how you can tell an offline resolution from an online one after the fact."
```

```command
id: remove-dev
question: "Remove the dev-dependency `tempfile` from the package in the current folder."
accept: [cargo remove --dev tempfile]
pattern: '^cargo remove (--dev tempfile|tempfile --dev)$'
placeholder: cargo …
```

```command
id: doc-path
question: Print the path of the offline page for `std::fs::File`.
accept: [rustup doc --path std::fs::File]
pattern: '^rustup doc --path std::fs::File$'
placeholder: rustup …
```

```mistakes Common mistakes
- **A derive without its feature.** error: cannot find derive macro `Serialize` in this scope, with help: consider implementing `Serialize` for your type manually. The help is the long way round. A crate's docs say which feature has its macros; serde's is `derive`.
- **A typo in a crate's name.** error: the crate `serde_jsonn` could not be found in registry index. `cargo search` finds the name.
- **`cargo add` with no network.** It reads the index every time, and fails with failed to load source for dependency. `cargo add --offline` uses the crates Cargo already has.
- **Waiting for `cargo doc --open`.** The sandbox has no browser: Cargo prints `Opening` and nothing opens. Serve `target/doc` on a port from 8080 to 8089.
- **Python's own port.** `python3 -m http.server` with no port listens on 8000, which the sandbox does not publish. Give it one from 8080 to 8089.
- **A second server on the same port.** A server still running in another terminal keeps its port, and a new one there fails with OSError: [Errno 98] Address already in use. Stop the first with Ctrl-C, or use another port.
- **A short topic.** `rustup doc --path Vec` gives error: No document for 'Vec'. Give the whole path, `std::vec::Vec`. Methods are not topics: open their type's or trait's page.
```

## Practice

The first three tasks work in `~/lab/crates_tour`. On the second and third, **Prepare the sandbox for this task** makes the package as the first task leaves it, if `~/lab/crates_tour` is missing, and never changes a package that is there, except that the second task's adds `rand` to it.

```task
id: add-crates
title: Add serde and serde_json
goal: |
  Make the package `crates_tour` in `~/lab`, add `serde` with its `derive` feature and `serde_json` with `cargo add`, and give it the program from *cargo add*. `cargo run` prints the lesson as JSON, then as `Debug` shows it.
hints:
  - "`cargo add serde --features derive` adds the feature, to a new entry or to one that is there."
  - "With no network, `cargo add --offline` uses the crates the sandbox has."
folder: /home/learner/lab/crates_tour
checks:
  - name: serde is a dependency, with the derive feature
    run: |
      @include shared/deps.sh
      deps /home/learner/lab/crates_tour | awk '
        /^(There is no|error)/ {print; f = 1}
        $1 == "normal" && $2 == "serde" {print ($4 ~ /[[,]derive[],]/) ? "serde with derive" : "serde without derive: " $4; f = 1}
        END {if (!f) print "no serde in [dependencies]"}'
    expect: serde with derive
  - name: serde_json is a dependency
    run: |
      @include shared/deps.sh
      deps /home/learner/lab/crates_tour | awk '
        /^(There is no|error)/ {print; f = 1}
        $1 == "normal" && $2 == "serde_json" {print "serde_json"; f = 1}
        END {if (!f) print "no serde_json in [dependencies]"}'
    expect: serde_json
  - name: The program prints the lesson as JSON, then reads it back
    run: |
      cd /home/learner/lab/crates_tour 2>/dev/null || { echo "There is no folder /home/learner/lab/crates_tour"; exit 0; }
      sy-run
    expect: |
      {"title":"Docs and dependencies","minutes":45}
      Lesson { title: "Docs and dependencies", minutes: 45 }
solution: |
  cd /home/learner/lab
  cargo new crates_tour
  cd crates_tour
  cargo add serde --features derive
  cargo add serde_json
  cat > src/main.rs <<'RS'
  use serde::{Deserialize, Serialize};

  #[derive(Serialize, Deserialize, Debug)]
  struct Lesson {
      title: String,
      minutes: u32,
  }

  fn main() {
      let lesson = Lesson {
          title: String::from("Docs and dependencies"),
          minutes: 45,
      };

      let json = serde_json::to_string(&lesson).expect("Failed to write JSON");
      println!("{json}");

      let back: Lesson = serde_json::from_str(&json).expect("Failed to read JSON");
      println!("{back:?}");
  }
  RS
  cargo run
```

```task
id: remove-rand
title: Remove a crate
goal: |
  **Prepare the sandbox for this task** adds `rand = "0.8"` to `crates_tour`. Take it out with Cargo, so that `Cargo.lock` lets go of it too, and make sure the program still runs.
hints:
  - "`cargo remove rand`, in the package's folder."
  - Deleting the line from `Cargo.toml` by hand leaves `Cargo.lock` as it was until the next `cargo build` or `cargo run`.
folder: /home/learner/lab/crates_tour
setup: |
  @include shared/tour.sh
  tour
  cd /home/learner/lab/crates_tour && { grep -q '^rand = ' Cargo.toml || cargo add rand@0.8 --offline -q; }
checks:
  - name: rand is not a dependency
    run: |
      @include shared/deps.sh
      deps /home/learner/lab/crates_tour | awk '
        /^(There is no|error)/ {print; f = 1}
        $2 == "rand" {print "rand is still there: " $0; f = 1}
        END {if (!f) print "no rand"}'
    expect: no rand
  - name: Cargo.lock has no rand crates
    run: grep -c -E '^name = "rand(_chacha|_core)?"$' /home/learner/lab/crates_tour/Cargo.lock
    expect: "0"
  - name: The program still prints the lesson as JSON, then reads it back
    run: |
      cd /home/learner/lab/crates_tour 2>/dev/null || { echo "There is no folder /home/learner/lab/crates_tour"; exit 0; }
      sy-run
    expect: |
      {"title":"Docs and dependencies","minutes":45}
      Lesson { title: "Docs and dependencies", minutes: 45 }
solution: |
  cd /home/learner/lab/crates_tour
  cargo remove rand
  cargo run
```

```task
id: serve-docs
title: The docs in your browser
goal: |
  Build the documentation of `crates_tour` and of every crate it uses, and serve `target/doc` on port 8080, so that <http://localhost:8080/crates_tour/index.html> opens in your browser. Leave the server running while you check.
hints:
  - "`cargo doc` without `--no-deps` documents the dependencies too."
  - "`python3 -m http.server 8080 -d target/doc`, in the package's folder. Run it in a second terminal to keep the first one free."
folder: /home/learner/lab/crates_tour
setup: |
  @include shared/tour.sh
  tour
checks:
  - name: target/doc has the pages of crates_tour, serde and serde_json
    run: |
      cd /home/learner/lab/crates_tour/target/doc 2>/dev/null || { echo "There is no folder /home/learner/lab/crates_tour/target/doc"; exit 0; }
      for c in crates_tour serde serde_json; do [ -e $c/index.html ] && echo "$c" || echo "$c is missing"; done
    expect: |
      crates_tour
      serde
      serde_json
  - name: Port 8080 serves crates_tour's first page
    run: |
      code=$(curl -s -m 2 -o /dev/null -w '%{http_code}' http://localhost:8080/crates_tour/index.html)
      case $code in
        200) echo "200" ;;
        000) echo "nothing answers on port 8080" ;;
        *) echo "port 8080 answers $code for /crates_tour/index.html: is it serving target/doc?" ;;
      esac
    expect: "200"
    within: 10
solution: |
  cd /home/learner/lab/crates_tour
  cargo doc
  python3 -m http.server 8080 -d target/doc >/dev/null 2>&1 &
```

```task
id: std-offline
title: std's docs, offline
goal: |
  Install the `rust-docs` component. Then save the path that `rustup doc --path` prints for `std::process::exit` in `~/lab/exit.txt`.
hints:
  - "`rustup component add rust-docs` downloads 23 MiB and unpacks 914 MiB."
  - "`>` sends a command's output to a file: `rustup doc --path ... > ~/lab/exit.txt`."
checks:
  - name: rust-docs is installed
    run: rustup component list --installed | grep -c '^rust-docs'
    expect: "1"
  - name: ~/lab/exit.txt names the page of std::process::exit, and the page is there
    run: |
      f=/home/learner/lab/exit.txt
      if [ ! -e $f ]; then echo "There is no file $f"; exit 0; fi
      p=$(head -n 1 $f)
      if [ -f "$p" ]; then echo "${p#*/share/doc/rust/html/}"; else echo "There is no page $p"; fi
    expect: std/process/fn.exit.html
solution: |
  rustup component add rust-docs
  rustup doc --path std::process::exit > /home/learner/lab/exit.txt
  cat /home/learner/lab/exit.txt
```
