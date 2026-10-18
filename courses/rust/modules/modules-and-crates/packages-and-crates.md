---
id: packages-and-crates
title: Packages and crates
summary: "A crate is what one run of the compiler builds: a binary you can run, or a library other code links against. A package is a Cargo.toml and the crates it builds: at most one library, any number of binaries. Make both kinds, put a library and three binaries in one package, pick between binaries with `--bin`, `[[bin]]` and `default-run`, and set lints for a whole crate with an inner attribute at the top of its crate root."
minutes: 35
objectives:
  - Tell a package from a crate, and a binary crate from a library crate
  - Find a package's crate roots from Cargo's conventions, src/main.rs, src/lib.rs and src/bin
  - Call a package's library from its binaries by the library's name, with the dashes made underscores
  - Choose the binary to run with `--bin`, rename one with a `[[bin]]` table, and set a default with `default-run`
  - Put crate-wide attributes such as `#![warn(missing_docs)]` at the top of the crate root
sources:
  - title: The Rust Programming Language, 7.1 Packages and Crates
    url: https://doc.rust-lang.org/book/ch07-01-packages-and-crates.html
  - title: The Cargo Book, Cargo Targets
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
  - title: The Rust Reference, Crates and source files
    url: https://doc.rust-lang.org/reference/crates-and-source-files.html
resources:
  - title: The Cargo Book, Package Layout
    url: https://doc.rust-lang.org/cargo/guide/project-layout.html
    kind: reference
    note: "Where Cargo looks for the library, the binaries, examples, tests and benchmarks, in one tree."
  - title: The Cargo Book, the default-run field
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-default-run-field
    kind: reference
    note: "The `[package]` key that picks the binary `cargo run` starts when there are several."
  - title: The rustc book, missing-docs
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html#missing-docs
    kind: reference
    note: "The lint this lesson turns on for a whole crate, with the items it asks docs for."
---

## Packages and crates

Up to now every program here has been one package with one `src/main.rs`. Rust has two words for that, and they mean different things. The Book: "A crate is the smallest amount of code that the Rust compiler considers at a time." And: "A package is a bundle of one or more crates that provides a set of functionality. A package contains a Cargo.toml file that describes how to build those crates."

A crate comes in two kinds:

- A **binary crate** compiles to a program you can run. It must have a `main` function.
- A **library crate** has no `main` and does not compile to a program. It holds functions and types for other crates to use, the way `std` does.

And the rule for packages: "A package can contain as many binary crates as you like, but at most only one library crate. A package must contain at least one crate, whether that's a library or binary crate."

`cargo new` makes a package. The examples in this lesson run in `~/lab`:

```console runnable
$ cargo new my-project
    Creating binary (application) `my-project` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ ls my-project my-project/src
my-project:
Cargo.toml
src

my-project/src:
main.rs
$ cat my-project/Cargo.toml
[package]
name = "my-project"
version = "0.1.0"
edition = "2024"

[dependencies]
```

- `Creating binary (application) \`my-project\` package`: by default `cargo new` makes a package with one binary crate.
- The package is the folder with its `Cargo.toml`. `src/main.rs` is the code of its one crate.
- `Cargo.toml` names the package, `my-project`, but says nothing about `src/main.rs`.

Cargo finds the crates by convention. The Book: "Cargo follows a convention that src/main.rs is the crate root of a binary crate with the same name as the package." The **crate root** is "a source file that the Rust compiler starts from": the file it reads first, which pulls in the rest of the crate.

## A crate is one run of the compiler

The Reference puts it this way: "The Rust compiler is always invoked with a single source file as input, and always produces a single output crate." Cargo is a layer over that. Without Cargo, `rustc` can build the crate from its root:

```console runnable
$ rustc src/main.rs
$ ls
Cargo.toml
main
src
$ ./main
Hello, world!
```

- `rustc src/main.rs` reads the crate root and writes one executable, `main`, named after the file.
- That is the whole of a crate: one root file in, one output out. Cargo's job is to find the roots, run `rustc` once per crate in the right order and pass each one the crates it uses.

## A library crate

`cargo new --lib` makes a package with a library crate. The Book's restaurant, used through this module, starts here:

```console runnable
$ cargo new restaurant --lib
    Creating library `restaurant` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ ls restaurant/src
lib.rs
$ cat restaurant/src/lib.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_works() {
        let result = add(2, 2);
        assert_eq!(result, 4);
    }
}
```

- `src/lib.rs` in place of `src/main.rs`. The Book again: "if the package directory contains src/lib.rs, the package contains a library crate with the same name as the package, and src/lib.rs is its crate root."
- The new library holds one public function, `add`, and a test module that checks it. `pub` and `mod` are this module's next lessons; testing gets a module of its own later in the course.

Building it gives a library file, and there is nothing to run:

```console runnable
$ cargo build
   Compiling restaurant v0.1.0 (/home/learner/lab/restaurant)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
$ ls target/debug
build
deps
examples
incremental
librestaurant.d
librestaurant.rlib
$ cargo run
error: a bin target must be available for `cargo run`
```

- `librestaurant.rlib` is the compiled library: Rust's own format, which other crates link against. `.d` files list the sources each output depends on, so Cargo knows when to rebuild.
- `cargo run` refuses: "a bin target must be available". A library has no `main`, so there is no program to start.

## A library and a binary in one package

A package can have both `src/main.rs` and `src/lib.rs`, and then it has two crates. This package, `word-count`, starts as `cargo new word-count`, a binary, and gets a `src/lib.rs`:

```console runnable
$ cargo new word-count
    Creating binary (application) `word-count` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
/// Counts the words in `text`, the runs of characters between whitespace.
pub fn count(text: &str) -> usize {
    text.split_whitespace().count()
}
$ cat src/main.rs
fn main() {
    let text = "the quick brown fox";
    println!("{} words", word_count::count(text));
}
$ cargo run -q
4 words
```

- `src/lib.rs` defines `count` with `pub` in front, so code outside the library can call it. The `///` line is a doc comment, the text documentation tools show for `count`.
- `src/main.rs` calls it as `word_count::count(text)`: the library's name, `::`, then the function.
- The library is named after the package, but the Cargo Book says the name of the library "defaults to the name of the package, with any dashes replaced with underscores." `word-count` the package, `word_count` the library. A Rust path can't contain `-`.
- The binary keeps the dash: its name, and the program's file name, is `word-count`.

This is the shape the Book recommends: "packages with this pattern of containing both a library and a binary crate will have just enough code in the binary crate to start an executable that calls code defined in the library crate." The library can then be used by other programs and by tests; the binary is a thin front.

`cargo build -v` prints each `rustc` command Cargo runs, and shows the two crates being built:

```console runnable
$ cargo build -v
   Compiling word-count v0.1.0 (/home/learner/lab/word-count)
     Running `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc --crate-name word_count --edition=2024 src/lib.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type lib --emit=dep-info,metadata,link -C embed-bitcode=no -C debuginfo=2 --check-cfg 'cfg(docsrs,test)' --check-cfg 'cfg(feature, values())' -C metadata=713548b1ab17a275 -C extra-filename=-59dc4f0be0dd2f0f --out-dir /home/learner/lab/word-count/target/debug/deps -C incremental=/home/learner/lab/word-count/target/debug/incremental -L dependency=/home/learner/lab/word-count/target/debug/deps`
     Running `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc --crate-name word_count --edition=2024 src/main.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type bin --emit=dep-info,link -C embed-bitcode=no -C debuginfo=2 --check-cfg 'cfg(docsrs,test)' --check-cfg 'cfg(feature, values())' -C metadata=e906664892197550 -C extra-filename=-f8946d0a9104b3f5 --out-dir /home/learner/lab/word-count/target/debug/deps -C incremental=/home/learner/lab/word-count/target/debug/incremental -L dependency=/home/learner/lab/word-count/target/debug/deps --extern word_count=/home/learner/lab/word-count/target/debug/deps/libword_count-59dc4f0be0dd2f0f.rlib`
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.26s
```

- Two `rustc` runs, one per crate. The first is `--crate-name word_count … src/lib.rs … --crate-type lib`: the library, from its root.
- The second is `--crate-name word_count … src/main.rs … --crate-type bin`: the binary, from its root. It has the same crate name, `word_count`; Cargo gives the finished program the binary's name, `word-count`.
- The second ends with `--extern word_count=…/libword_count-….rlib`. That is how the binary sees the library: Cargo builds the library first, then hands its `.rlib` to the binary's compile under the name `word_count`.
- The hex after `-C metadata=` and `-C extra-filename=` is a hash Cargo computes from the package and its build settings. It keeps the files of different builds apart in `target/debug/deps`, and it differs from machine to machine.

With the dash, the path is no longer a path:

```console runnable
$ cat src/main.rs
fn main() {
    let text = "the quick brown fox";
    println!("{} words", word-count::count(text));
}
$ cargo build -q
error[E0425]: cannot find value `word` in this scope
 --> src/main.rs:3:26
  |
3 |     println!("{} words", word-count::count(text));
  |                          ^^^^ not found in this scope

error[E0433]: cannot find module or crate `count` in this scope
 --> src/main.rs:3:31
  |
3 |     println!("{} words", word-count::count(text));
  |                               ^^^^^ use of unresolved module or unlinked crate `count`
  |
  = help: if you wanted to use a crate named `count`, use `cargo add count` to add it to your `Cargo.toml`

Some errors have detailed explanations: E0425, E0433.
For more information about an error, try `rustc --explain E0425`.
error: could not compile `word-count` (bin "word-count") due to 2 previous errors
```

- `word-count::count(text)` parses as `word - count::count(text)`, a subtraction.
- [E0425](https://doc.rust-lang.org/error_codes/E0425.html), "cannot find value \`word\` in this scope", is the left side of that subtraction.
- [E0433](https://doc.rust-lang.org/error_codes/E0433.html), "cannot find module or crate \`count\`", is the right side, a path that starts with an unknown `count`. Its `help` about `cargo add` is a guess, and the wrong one here; the fix is the underscore.

## A binary sees only the library's public items

The Cargo Book: "Binaries can use the public API of the package's library." The binary is a separate crate, and to it the library is as foreign as `std`. Remove the `pub`:

```console runnable
$ cargo build -q
warning: function `count` is never used
 --> src/lib.rs:2:4
  |
2 | fn count(text: &str) -> usize {
  |    ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

error[E0603]: function `count` is private
 --> src/main.rs:3:38
  |
3 |     println!("{} words", word_count::count(text));
  |                                      ^^^^^ private function
  |
note: the function `count` is defined here
 --> src/lib.rs:2:1
  |
2 | fn count(text: &str) -> usize {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `word-count` (bin "word-count") due to 1 previous error
```

- [E0603](https://doc.rust-lang.org/error_codes/E0603.html), "function \`count\` is private". The binary found `count`, but it may not use it.
- The warning comes from the library's compile: a private `count` that nothing inside the library calls is dead code. Being called from the binary doesn't count, since the binary is another crate.
- Items in a crate are private unless marked `pub`. The next lesson is about where `pub` goes and what else can be made public.

## More binaries in src/bin

The Book: "A package can have multiple binary crates by placing files in the src/bin directory: each file will be a separate binary crate." Add `src/bin/longest.rs`:

```console runnable
$ cat src/bin/longest.rs
fn main() {
    let text = "the quick brown fox jumps";
    let longest = text.split_whitespace().max_by_key(|w| w.len()).unwrap_or("");
    println!("{} words, the longest is {longest:?}", word_count::count(text));
}
$ cargo run -q
error: `cargo run` could not determine which binary to run. Use the `--bin` option to specify a binary, or the `default-run` manifest key.
available binaries: longest, word-count
$ cargo run -q --bin longest
5 words, the longest is "jumps"
$ cargo run -q --bin word-count
4 words
$ ls target/debug
build
deps
examples
incremental
libword_count.d
libword_count.rlib
longest
longest.d
word-count
word-count.d
```

- `src/bin/longest.rs` is the crate root of a third crate, a binary named `longest`, after the file. It uses the library the same way, `word_count::count`.
- With two binaries, `cargo run` can't choose: "could not determine which binary to run", and it lists them, `longest, word-count`.
- `cargo run --bin longest` runs the binary named `longest`; `--bin word-count` runs the one from `src/main.rs`.
- `target/debug` now holds both programs, `longest` and `word-count`, next to the one library, `libword_count.rlib`.

A binary that needs more than one file gets a folder in `src/bin`, with a `main.rs` as its root:

```console runnable
$ find src -type f
src/bin/longest/main.rs
src/lib.rs
src/main.rs
$ cargo run -q --bin longest
5 words, the longest is "jumps"
```

- `src/bin/longest/main.rs` makes a binary named `longest`, after the folder. Other files in that folder can hold its modules, the subject of a later lesson in this module.

Every binary crate root needs a `main`. A file in `src/bin` without one:

```console runnable
$ cat src/bin/empty.rs
fn helper() {}
$ cargo build -q
error[E0601]: `main` function not found in crate `empty`
 --> src/bin/empty.rs:1:15
  |
1 | fn helper() {}
  |               ^ consider adding a `main` function to `src/bin/empty.rs`

For more information about this error, try `rustc --explain E0601`.
error: could not compile `word-count` (bin "empty") due to 1 previous error
```

[E0601](https://doc.rust-lang.org/error_codes/E0601.html), "`main` function not found in crate `empty`". Cargo made `src/bin/empty.rs` a binary named `empty` because it is in `src/bin`, so it needs a `main`. Code that is not a program goes in the library.

## Naming binaries with `[[bin]]`

Cargo's targets can be set in `Cargo.toml` too. Each binary gets a `[[bin]]` table; the double brackets are TOML's array of tables, so there can be as many as there are binaries. This one gives the binary from `src/main.rs` a shorter name:

```console runnable
$ cat Cargo.toml
[package]
name = "word-count"
version = "0.1.0"
edition = "2024"

[[bin]]
name = "wc"
path = "src/main.rs"

[dependencies]
$ cargo run -q --bin wc
4 words
$ cargo run -q --bin word-count
error: no bin target named `word-count` in default-run packages
help: available bin targets:
    longest
    wc
```

- `name = "wc"` is the binary's name, and the name of its file in `target/debug`. `path = "src/main.rs"` is its crate root.
- Because a `[[bin]]` table claims `src/main.rs`, Cargo doesn't also make the default `word-count` binary from it. `--bin word-count` now fails, and lists what there is: `longest` and `wc`.
- `longest` is still there with no table: Cargo still finds files in `src/bin` by itself. Setting `autobins = false` in `[package]` would turn that off, leaving only the binaries that have tables.

The library has a table too, `[lib]`, with the same keys. There is only one library, so it is a plain table, single brackets.

The error from `cargo run` named a second fix: the `default-run` key, which picks the binary `cargo run` starts when it is not told:

```console runnable
$ cat Cargo.toml
[package]
name = "word-count"
version = "0.1.0"
edition = "2024"
default-run = "wc"

[[bin]]
name = "wc"
path = "src/main.rs"

[dependencies]
$ cargo run -q
4 words
```

- `default-run = "wc"` goes in `[package]`. Plain `cargo run` starts `wc`; `--bin longest` still runs the other.

## Attributes for the whole crate

An attribute such as `#[derive(Debug)]` or `#[test]` is an **outer attribute**: written `#[…]`, it applies to the item after it. An **inner attribute** is written `#![…]`, with a `!`, and applies to the item it is written inside. At the top of the crate root, the item it is inside is the whole crate.

`missing_docs` is a lint that is off by default. Turned on at the top of `src/lib.rs`, it asks for documentation on everything the library makes public:

```console runnable
$ cat src/lib.rs
#![warn(missing_docs)]

pub fn count(text: &str) -> usize {
    text.split_whitespace().count()
}
$ cargo build -q
warning: missing documentation for the crate
 --> src/lib.rs:1:1
  |
1 | / #![warn(missing_docs)]
2 | |
3 | | pub fn count(text: &str) -> usize {
4 | |     text.split_whitespace().count()
5 | | }
  | |_^
  |
note: the lint level is defined here
 --> src/lib.rs:1:9
  |
1 | #![warn(missing_docs)]
  |         ^^^^^^^^^^^^

warning: missing documentation for a function
 --> src/lib.rs:3:1
  |
3 | pub fn count(text: &str) -> usize {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
```

- `#![warn(missing_docs)]` sets the lint to warn for the whole crate, from the first line of the crate root.
- "missing documentation for the crate": the crate itself needs a description, and its span is the whole file.
- "missing documentation for a function": `count` is `pub` and has no `///` line now.

Inner attributes go first, before any item. Placed after the function, the same line is an error:

```console runnable
$ cat src/lib.rs
/// Counts the words in `text`, the runs of characters between whitespace.
pub fn count(text: &str) -> usize {
    text.split_whitespace().count()
}

#![warn(missing_docs)]
$ cargo build -q
error: an inner attribute is not permitted in this context
 --> src/lib.rs:6:1
  |
6 | #![warn(missing_docs)]
  | ^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: inner attributes, like `#![no_std]`, annotate the item enclosing them, and are usually found at the beginning of source files
  = note: outer attributes, like `#[test]`, annotate the item following them

error: could not compile `word-count` (lib) due to 1 previous error
```

- "an inner attribute is not permitted in this context". The notes say both rules: inner attributes "are usually found at the beginning of source files", and outer attributes "annotate the item following them".

The crate's own documentation is an inner doc comment, `//!`, which describes the item it is inside, as `#!` does. With it and the `///` on `count`, the build is clean:

```console runnable
$ cat src/lib.rs
//! Word counting for plain text.
#![warn(missing_docs)]

/// Counts the words in `text`, the runs of characters between whitespace.
pub fn count(text: &str) -> usize {
    text.split_whitespace().count()
}
$ cargo build
   Compiling word-count v0.1.0 (/home/learner/lab/word-count)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
```

- `//! Word counting for plain text.` documents the crate; `#![warn(missing_docs)]` comes after it, and both are before the first item.
- `cargo build` prints no warning.

## Check yourself

```quiz
id: count-crates
question: "A package has `src/main.rs`, `src/lib.rs`, `src/bin/import.rs` and `src/bin/export.rs`. How many crates does it have?"
options:
  - text: "Four: one library and three binaries"
    correct: true
  - text: "One, the package"
    why: "A package is the `Cargo.toml` and the crates it builds; each crate root is its own crate."
  - text: "Two: one library and one binary, `src/bin` being part of `src/main.rs`"
    why: "Each file in `src/bin` is the root of a separate binary crate."
explain: "Each crate root is one crate: `src/lib.rs` the library, `src/main.rs` and each file in `src/bin` a binary. A package may have many binaries but at most one library."
```

```quiz
id: library-name
question: "The package is named `log-parser` and has `src/lib.rs` with `pub fn parse`. How does `src/main.rs` call `parse`?"
options:
  - text: "`log_parser::parse(…)`"
    correct: true
  - text: "`log-parser::parse(…)`"
    why: "That parses as `log - parser::parse(…)`, a subtraction; it fails with E0425 and E0433."
  - text: "`crate::parse(…)`"
    why: "`crate` is the binary's own crate; the library is a separate crate."
explain: "The library is named after the package with dashes replaced by underscores, and the binary reaches it by that name."
```

```quiz
id: which-binary
question: "A package has `src/main.rs` and `src/bin/seed.rs`, and `cargo run` fails with \"could not determine which binary to run\". Which change does not fix it?"
options:
  - text: "Add a `[lib]` table to `Cargo.toml`"
    correct: true
  - text: "Run `cargo run --bin seed`"
    why: "That fixes it: `--bin` names the binary to run."
  - text: "Add `default-run = \"seed\"` to `[package]`"
    why: "That fixes it: `cargo run` with no `--bin` starts the default."
explain: "With several binaries, `cargo run` needs to be told which one, with `--bin` or `default-run`; the library has nothing to do with it."
```

```quiz
id: private-from-bin
question: "In a package with a library and a binary, the library has `fn count(…)` with no `pub`, and `src/main.rs` calls it. What happens?"
options:
  - text: "E0603: the function is private, since the binary is a separate crate that can only use the library's public items"
    correct: true
  - text: "It compiles: both crates are in the same package"
    why: "Privacy is per crate, not per package; the binary uses the library like any other crate."
  - text: "E0425: the binary can't find `count`"
    why: "It finds it, which is why the error names the function and says it is private."
explain: "Binaries can use the public API of the package's library and nothing more."
```

```quiz
id: inner-attribute
question: "Where must `#![warn(missing_docs)]` go to apply to a whole library?"
options:
  - text: "At the top of `src/lib.rs`, before any item"
    correct: true
  - text: "Anywhere in `src/lib.rs`"
    why: "After an item it is an error, \"an inner attribute is not permitted in this context\"."
  - text: "Just above the first `pub fn`"
    why: "That is where an outer attribute, `#[…]`, goes; an inner one there is the same error."
explain: "`#![…]` applies to the item it is inside; at the start of the crate root that item is the crate."
```

```quiz
id: rustc-one-root-one-output
question: "`rustc src/main.rs` is run in a package by hand, with no Cargo. What comes out, and what does that say a crate is?"
options:
  - text: "One executable named after the file: a crate is one root file in and one output out, and Cargo's job is to find the roots and run the compiler once per crate"
    correct: true
  - text: "One object file per module in the crate, which Cargo would then link"
    correct: false
  - text: "Nothing: the compiler needs `Cargo.toml` to know the crate's name"
    correct: false
  - text: "One executable per file under `src/`, since every file is a crate"
    correct: false
explain: "The Reference puts it plainly: the compiler is invoked with a single source file and produces a single output crate. Everything about modules below that is one compilation, not several."
```

```command
id: run-a-binary
question: In a package with several binaries, run the one built from `src/bin/longest.rs`.
accept: [cargo run --bin longest]
pattern: '^cargo run( -q| --quiet)? --bin longest( -q| --quiet)?$'
placeholder: cargo run …
```

## Practice

```task
id: move-into-a-library
title: Move the code into a library
goal: |
  `~/lab/crates/temps` is a binary package whose `src/main.rs` holds two conversions, `to_fahrenheit` and `to_celsius`, and a `main` that prints four lines. Move both functions into a library crate in the same package, in `src/lib.rs`, so that other code can use them, and make `main` call them through the library. The program must print the same four lines, and `src/main.rs` must no longer define any function but `main`.
hints:
  - "Create `src/lib.rs` and move both functions there; Cargo makes it the root of a library named `temps`."
  - "The binary is a separate crate, so the functions need `pub`."
  - "In `main`, call `temps::to_fahrenheit(c)` and `temps::to_celsius(451.0)`."
folder: /home/learner/lab/crates/temps
setup: |
  @include shared/packages.sh
checks:
  - name: cargo run prints the four lines
    run: sy-run /home/learner/lab/crates/temps
    expect: |
      0 C is 32.0 F
      37 C is 98.6 F
      100 C is 212.0 F
      451 F is 232.8 C
  - name: src/main.rs defines only main
    run: grep -c -E 'fn to_' /home/learner/lab/crates/temps/src/main.rs
    expect: "0"
  - name: the library's functions can be called from another crate
    run: |
      sy-test /home/learner/lab/crates/temps <<'RS'
      #[test]
      fn converts_both_ways() {
          assert_eq!(temps::to_fahrenheit(100.0), 212.0);
          assert_eq!(temps::to_celsius(212.0), 100.0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/temps
    expect: ok
solution: |
  cd /home/learner/lab/crates/temps
  cat > src/lib.rs <<'RS'
  pub fn to_fahrenheit(celsius: f64) -> f64 {
      celsius * 9.0 / 5.0 + 32.0
  }

  pub fn to_celsius(fahrenheit: f64) -> f64 {
      (fahrenheit - 32.0) * 5.0 / 9.0
  }
  RS
  cat > src/main.rs <<'RS'
  fn main() {
      for c in [0.0, 37.0, 100.0] {
          println!("{c} C is {:.1} F", temps::to_fahrenheit(c));
      }
      println!("451 F is {:.1} C", temps::to_celsius(451.0));
  }
  RS
  cargo build
```

```task
id: add-a-second-binary
title: Add a second binary
goal: |
  `~/lab/crates/scores` has a library with `mean` and `best` and a binary, `src/main.rs`, that prints `mean: 85.5`. Add a second binary named `best` that prints the best of the same four scores, 78, 93, 85 and 86, as `best: 93`, using the library's `best`. Plain `cargo run` must still run the first binary and print `mean: 85.5`.
hints:
  - "A file in `src/bin` is a binary named after the file: `src/bin/best.rs`."
  - "`scores::best(&scores)` returns an `Option<u32>`; print what is inside it."
  - "With two binaries `cargo run` needs a default: `default-run = \"scores\"` in `[package]`."
folder: /home/learner/lab/crates/scores
setup: |
  @include shared/packages.sh
checks:
  - name: cargo run --bin best prints the best score
    run: cd /home/learner/lab/crates/scores && cargo run --offline -q --bin best
    expect: "best: 93"
  - name: plain cargo run still prints the mean
    run: cd /home/learner/lab/crates/scores && cargo run --offline -q
    expect: "mean: 85.5"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/scores
    expect: ok
solution: |
  cd /home/learner/lab/crates/scores
  mkdir -p src/bin
  cat > src/bin/best.rs <<'RS'
  fn main() {
      let scores = [78, 93, 85, 86];
      if let Some(best) = scores::best(&scores) {
          println!("best: {best}");
      }
  }
  RS
  sed -i 's/^edition = "2024"$/edition = "2024"\ndefault-run = "scores"/' Cargo.toml
  cargo build
```

```task
id: put-the-attribute-first
title: Put the attribute first
goal: |
  `~/lab/crates/units` is a library whose author wanted every public item documented, and wrote `#![deny(missing_docs)]` to make a missing doc an error. It does not build. Put the attribute where it applies to the whole crate, keep it as `deny`, and write the documentation it then asks for, so that `cargo build` succeeds.
hints:
  - "Read the error: an inner attribute has to come before any item in the file."
  - "With the attribute at the top, build again: each missing doc is now an error that names the item."
  - "The crate takes an inner doc comment, `//! …`, at the top; each `pub` item takes `/// …` above it, the constant too."
folder: /home/learner/lab/crates/units
setup: |
  @include shared/packages.sh
checks:
  - name: cargo build succeeds
    run: sy-build /home/learner/lab/crates/units
    expect: ok
  - name: the deny attribute is kept
    run: grep -c -F '#![deny(missing_docs)]' /home/learner/lab/crates/units/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/units
    expect: ok
solution: |
  cd /home/learner/lab/crates/units
  cat > src/lib.rs <<'RS'
  //! Conversions between miles and kilometers.
  #![deny(missing_docs)]

  /// Kilometers in one international mile.
  pub const KM_PER_MILE: f64 = 1.609344;

  /// Converts a distance in miles to kilometers.
  pub fn miles_to_km(miles: f64) -> f64 {
      miles * KM_PER_MILE
  }

  /// Converts a distance in kilometers to miles.
  pub fn km_to_miles(km: f64) -> f64 {
      km / KM_PER_MILE
  }
  RS
  cargo build
```
