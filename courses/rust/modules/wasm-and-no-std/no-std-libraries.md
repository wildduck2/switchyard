---
id: no-std-libraries
title: "no_std libraries"
summary: "A library that doesn't use the operating system can say so with `#![no_std]`, and then it works on targets that have no `std` at all: a microcontroller, a kernel, a WebAssembly module with nothing around it. This lesson writes a size parser on `core` alone, sees which names go missing without `std` and where they live instead, adds `alloc` for `String` and `Vec`, tests the crate on the host, proves it has no `std` by building it for `thumbv7em-none-eabihf`, gives it a `std` feature for what only `std` can do, and builds a `no_std` binary to see the panic handler and the global allocator that `std` had been providing."
minutes: 70
objectives:
  - "Write a `#![no_std]` library on `core`, and say which parts of `std` are re-exports of `core` and `alloc` and which need an operating system"
  - "Use `alloc` for `Box`, `Vec`, `String`, `format!` and `BTreeMap` with `extern crate alloc`, and say why `HashMap` isn't there"
  - "Test a `no_std` crate on the host, using `std` in its tests"
  - "Check that a crate and its dependencies don't need `std` by building them for a target that has no `std`"
  - "Put the parts that need `std` behind a `std` Cargo feature"
  - "Say what a `no_std` binary has to provide that `std` provides for a program: a panic handler, a global allocator, and an entry point"
  - "Name the lang items `std` was filling in, and keep a static the linker would drop with `#[used]`"
sources:
  - title: "The Rust Reference, Application binary interface (ABI)"
    url: https://doc.rust-lang.org/reference/abi.html
  - title: "The Rust Unstable Book, lang_items"
    url: https://doc.rust-lang.org/unstable-book/language-features/lang-items.html
  - title: "The Embedded Rust Book: A no_std Rust Environment"
    url: https://docs.rust-embedded.org/book/intro/no-std.html
  - title: "The Rustonomicon: Beneath std"
    url: https://doc.rust-lang.org/nomicon/beneath-std.html
  - title: "The Rustonomicon: #[panic_handler]"
    url: https://doc.rust-lang.org/nomicon/panic-handler.html
  - title: "Crate core"
    url: https://doc.rust-lang.org/core/index.html
  - title: "Crate alloc"
    url: https://doc.rust-lang.org/alloc/index.html
  - title: "Trait core::alloc::GlobalAlloc"
    url: https://doc.rust-lang.org/core/alloc/trait.GlobalAlloc.html
  - title: "Trait core::fmt::Write"
    url: https://doc.rust-lang.org/core/fmt/trait.Write.html
  - title: "The Rust Reference: Preludes"
    url: https://doc.rust-lang.org/reference/names/preludes.html
  - title: "The Embedded Rust Book: Collections"
    url: https://docs.rust-embedded.org/book/collections/index.html
resources:
  - title: "heapless"
    url: https://docs.rs/heapless/latest/heapless/
    kind: docs
    note: "`Vec`, `String`, maps and queues with a capacity fixed at compile time, which need no allocator: the usual collections on a `no_std` target without a heap."
  - title: "hashbrown"
    url: https://docs.rs/hashbrown/latest/hashbrown/
    kind: docs
    note: "The hash table inside `std`'s `HashMap`, as a crate that works on `alloc` alone, with a hasher that you choose."
  - title: "Cargo Book: Features"
    url: https://doc.rust-lang.org/cargo/reference/features.html
    kind: reference
    note: "How features are declared and enabled, why they should be additive, and the `std` feature convention that `no_std` crates follow."
---
## A library that needs no operating system

The platform support table in the last lesson had a `*` next to `thumbv7em-none-eabihf`: there's no `std` for it, only `core`. A program for a microcontroller has no files to open, no standard output and no threads, because there's no operating system to ask for them. Plenty of code never asks: parsing, formatting, arithmetic, data structures. A library like that can say so with `#![no_std]`, and then it works on every target Rust has, the microcontroller included. This lesson builds one, `~/lab/units`, which reads sizes like `4K` and `64M`:

```console runnable
$ cargo new --lib units
    Creating library `units` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
//! Sizes like `4K` and `64M`, read without the standard library.
#![no_std]

mod parse;

pub use parse::{SizeError, parse_size};
$ cat src/parse.rs
//! Reading sizes.

use core::error::Error;
use core::fmt;

/// What was wrong with a size
#[derive(Debug, PartialEq, Eq)]
pub enum SizeError {
    /// There was nothing to read
    Empty,
    /// The part before the unit isn't a whole number
    BadNumber,
    /// The last character is neither a digit nor a unit
    BadUnit(char),
    /// The size doesn't fit in a `u64`
    TooBig,
}

impl fmt::Display for SizeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            SizeError::Empty => write!(f, "the size is empty"),
            SizeError::BadNumber => write!(f, "the size doesn't start with a whole number"),
            SizeError::BadUnit(c) => write!(f, "{c} isn't a unit: use K, M or G"),
            SizeError::TooBig => write!(f, "the size is too big"),
        }
    }
}

impl Error for SizeError {}

/// Reads a size: a number of bytes, or a number followed by K, M or G, which are powers of 1024
pub fn parse_size(s: &str) -> Result<u64, SizeError> {
    let s = s.trim();
    let last = s.chars().last().ok_or(SizeError::Empty)?;
    let (digits, shift) = match last {
        '0'..='9' => (s, 0),
        'K' | 'k' => (&s[..s.len() - 1], 10),
        'M' | 'm' => (&s[..s.len() - 1], 20),
        'G' | 'g' => (&s[..s.len() - 1], 30),
        c => return Err(SizeError::BadUnit(c)),
    };
    let n: u64 = digits.parse().map_err(|_| SizeError::BadNumber)?;
    n.checked_mul(1 << shift).ok_or(SizeError::TooBig)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn units() {
        assert_eq!(parse_size("512"), Ok(512));
        assert_eq!(parse_size("4K"), Ok(4096));
        assert_eq!(parse_size(" 2m "), Ok(2 << 20));
        assert_eq!(parse_size("3X"), Err(SizeError::BadUnit('X')));
        assert_eq!(parse_size("K"), Err(SizeError::BadNumber));
        assert_eq!(parse_size(""), Err(SizeError::Empty));
        assert_eq!(parse_size("99999999999G"), Err(SizeError::TooBig));
    }
}
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `cargo new --lib units` makes a library: `src/lib.rs`, with no `main.rs`.
- `#![no_std]` is an attribute on the whole crate, so it goes in the crate root, `src/lib.rs`, after the `//!` comment. The reference: "The no_std attribute causes the std crate to not be linked automatically and the standard library prelude to instead use the core prelude." `parse.rs` is part of the same crate, so it doesn't say it again.
- `mod parse;` and `pub use` make the parser a module of its own, with its two names re-exported at the root, so users write `units::parse_size`.
- `parse.rs` imports `core::error::Error` and `core::fmt`. These are the same items as `std::error::Error` and `std::fmt`: `std` re-exports most of `core`, and a `no_std` crate names `core` directly. The `alloc` crate's documentation says the same of itself: "This library, like core, normally doesn’t need to be used directly since its contents are re-exported in the std crate."
- `SizeError` has a variant for each way a size can be wrong. Its `Display` uses `write!`, which is in `core`, and it implements `Error`, which is in `core` too, so a `no_std` error type works with `?` and `Box<dyn Error>` in a program that has them.
- `parse_size` trims the text, and looks at its last character. `chars().last()` is `None` for an empty string, and `ok_or` turns that into `SizeError::Empty`. A digit means bytes. A unit means the number is everything before it: `&s[..s.len() - 1]` is safe to slice, because K, M and G are one byte each in UTF-8.
- `digits.parse()` is `str::parse`, with `FromStr` behind it, both in `core`. `checked_mul` multiplies by the unit, `1 << shift`, and returns `None` when the answer doesn't fit in a `u64`, which `ok_or` turns into `TooBig`.
- `cargo test -q` ran the test and passed. The first `running` is the unit tests, and the second is the documentation tests, of which there are none. Tests are compiled for the host, with a test harness that brings `std` along, so a `no_std` crate is tested like any other.

`core` is everything that needs no help from the system: the primitive types and their methods, `Option` and `Result`, iterators, slices and `str`, `fmt`, `cmp`, `cell`, atomics, and the traits the language uses. Its documentation: "The core library is minimal: it isn’t even aware of heap allocation, nor does it provide concurrency or I/O. These things require platform integration, and this library is platform-agnostic."

## What isn't there

Each of the next commands adds one line to the end of `src/lib.rs`, builds, and takes the line out again: `sed -i '$d'` deletes a file's last line.

```console runnable
$ echo 'pub fn show(n: u64) { println!("{n}"); }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
error: cannot find macro `println` in this scope
 --> src/lib.rs:7:23
  |
7 | pub fn show(n: u64) { println!("{n}"); }
  |                       ^^^^^^^

error: could not compile `units` (lib) due to 1 previous error
$ echo 'pub fn show(n: u64) -> String { n.to_string() }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
error[E0425]: cannot find type `String` in this scope
 --> src/lib.rs:7:24
  |
7 | pub fn show(n: u64) -> String { n.to_string() }
  |                        ^^^^^^ not found in this scope

error[E0599]: no method named `to_string` found for type `u64` in the current scope
 --> src/lib.rs:7:35
  |
7 | pub fn show(n: u64) -> String { n.to_string() }
  |                                   ^^^^^^^^^ method not found in `u64`

Some errors have detailed explanations: E0425, E0599.
For more information about an error, try `rustc --explain E0425`.
error: could not compile `units` (lib) due to 2 previous errors
$ echo 'pub fn sizes() -> Vec<u64> { Vec::new() }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
error[E0425]: cannot find type `Vec` in this scope
 --> src/lib.rs:7:19
  |
7 | pub fn sizes() -> Vec<u64> { Vec::new() }
  |                   ^^^ not found in this scope

error[E0433]: cannot find type `Vec` in this scope
 --> src/lib.rs:7:30
  |
7 | pub fn sizes() -> Vec<u64> { Vec::new() }
  |                              ^^^ use of undeclared type `Vec`

Some errors have detailed explanations: E0425, E0433.
For more information about an error, try `rustc --explain E0425`.
error: could not compile `units` (lib) due to 2 previous errors
$ echo 'pub fn exists(path: &str) -> bool { std::path::Path::new(path).exists() }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
error[E0433]: cannot find module or crate `std` in this scope
 --> src/lib.rs:7:37
  |
7 | pub fn exists(path: &str) -> bool { std::path::Path::new(path).exists() }
  |                                     ^^^ use of unresolved module or unlinked crate `std`
  |
  = help: if you wanted to use a crate named `std`, use `cargo add std` to add it to your `Cargo.toml`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `units` (lib) due to 1 previous error
```

- `println!` isn't in scope. It writes to standard output, which is the operating system's.
- `String` isn't found, and `u64` has no `to_string`. Both allocate memory on the heap, and `core` doesn't know about the heap: `String`, and the `ToString` trait that `to_string` comes from, are in `alloc`.
- `Vec` isn't found either, for the same reason.
- `std::path::Path` fails on the first word: there is no crate named `std` in scope at all. The reference: "The std crate is added as long as the no_std attribute is not specified in the crate root." The help line is the compiler's advice for any name it doesn't know as a crate. There's no `std` crate to `cargo add`.

## alloc: the heap without an operating system

A heap needs memory to hand out and something to hand it out with, a global allocator. Neither has to come from an operating system: a microcontroller can set aside part of its RAM. So the collections that use a heap are in a crate of their own, `alloc`: `Box`, `Vec`, `String`, `Rc`, `Arc`, `BTreeMap`, and `format!`. A `no_std` crate has to ask for it by name. The reference: "Additional crates that ship with rustc, such as alloc, and test, are not automatically included with the --extern flag when using Cargo. They must be brought into scope with an extern crate declaration, even in the 2018 edition." Give `units` a function that writes sizes, with `String`:

```console runnable
$ cat src/lib.rs
//! Sizes like `4K` and `64M`, read and written without the standard library.
#![no_std]

extern crate alloc;

mod format;
mod parse;

pub use format::format_size;
pub use parse::{SizeError, parse_size};
$ cat src/format.rs
//! Writing sizes.

use alloc::format;
use alloc::string::String;

/// Writes a size the way `parse_size` reads it, in the largest unit that divides it
pub fn format_size(n: u64) -> String {
    for (shift, unit) in [(30, 'G'), (20, 'M'), (10, 'K')] {
        if n != 0 && n % (1 << shift) == 0 {
            return format!("{}{unit}", n >> shift);
        }
    }
    format!("{n}")
}

#[cfg(test)]
mod tests {
    extern crate std;

    use super::*;
    use crate::parse_size;

    #[test]
    fn round_trip() {
        for n in [0, 1, 1000, 1024, 3 << 20, 5 << 30, (1 << 30) + 1] {
            std::println!("{n} -> {}", format_size(n));
            assert_eq!(parse_size(&format_size(n)), Ok(n));
        }
    }
}
$ cargo test -q -- --nocapture

running 2 tests
0 -> 0
1 -> 1
1000 -> 1000
1024 -> 1K
3145728 -> 3M
5368709120 -> 5G
1073741825 -> 1073741825
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ echo 'pub fn counts() -> alloc::collections::BTreeMap<u64, usize> { Default::default() }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
$ echo 'pub fn counts() -> alloc::collections::HashMap<u64, usize> { Default::default() }' >> src/lib.rs; cargo build -q; sed -i '$d' src/lib.rs
error[E0425]: cannot find type `HashMap` in module `alloc::collections`
  --> src/lib.rs:11:40
   |
11 | pub fn counts() -> alloc::collections::HashMap<u64, usize> { Default::default() }
   |                                        ^^^^^^^ not found in `alloc::collections`

For more information about this error, try `rustc --explain E0425`.
error: could not compile `units` (lib) due to 1 previous error
```

- `extern crate alloc;` in the crate root adds `alloc` to the crate's extern prelude, so every module can name it, as `parse.rs` names `core`.
- `format.rs` imports `alloc::format` and `alloc::string::String`. The `core` prelude has neither, so each module that uses them imports them.
- `format_size` tries the units from the largest down. `n % (1 << shift) == 0` is true when the unit divides `n`, and `n >> shift` divides by it, since each unit is a power of two. When none divides it, it's bytes. `n != 0` keeps `0` from coming out as `0G`.
- The test module says `extern crate std;`, and calls `std::println!` by its path, since the prelude in scope is still `core`'s. Tests run on the host, where `std` is there, so they can use it even in a `no_std` crate.
- `use crate::parse_size;` brings in the parser from the crate root, for the round trip: every size written by `format_size` reads back as the same number.
- `cargo test -q -- --nocapture` passes the test, and `--nocapture` shows what it printed. `1073741825` is a gigabyte and one byte, which no unit divides.
- `alloc::collections::BTreeMap` builds: the ordered map is in `alloc`.
- `alloc::collections::HashMap` isn't there. The Embedded Rust Book's table of what `no_std` has: "HashMap and HashSet are not available due to a lack of a secure random number generator." `std`'s `HashMap` starts its hasher from random keys that the operating system provides, so that nobody can choose keys that all land in the same bucket and make it slow. Without an operating system there's no source for them. The `hashbrown` crate is the same hash table without that part, for `alloc` alone, with a hasher you choose.

The three layers, and what each one needs underneath it:

```diagram core-alloc-std
core, alloc and std: what each one brings, and the errors that say a layer is missing.
```

## Proving it with a target that has no std

`cargo test` passing on the host doesn't prove the crate needs no `std`. On the host, `std` is always there, and a dependency, or an `extern crate std` left in by mistake, would use it without a word. A build for a target that has no `std` does prove it. Add the Cortex-M target, and build for it:

```console runnable
$ rustup target add thumbv7em-none-eabihf
info: downloading component rust-std
$ cargo build --target thumbv7em-none-eabihf
   Compiling units v0.1.0 (/home/learner/lab/units)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ ls target/thumbv7em-none-eabihf/debug
build
deps
examples
incremental
libunits.d
libunits.rlib
$ ls $(rustc --print sysroot)/lib/rustlib/thumbv7em-none-eabihf/lib
liballoc-44777a5abf385c04.rlib
liballoc-44777a5abf385c04.rmeta
libcompiler_builtins-6caf05e4a7893cd4.rlib
libcompiler_builtins-6caf05e4a7893cd4.rmeta
libcore-810ac0fa6a4ae416.rlib
libcore-810ac0fa6a4ae416.rmeta
$ du -sh $(rustc --print sysroot)/lib/rustlib/thumbv7em-none-eabihf/lib
69M	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/thumbv7em-none-eabihf/lib
$ rustc --print cfg --target thumbv7em-none-eabihf
debug_assertions
panic="abort"
target_abi="eabihf"
target_arch="arm"
target_endian="little"
target_env=""
target_has_atomic="16"
target_has_atomic="32"
target_has_atomic="8"
target_has_atomic="ptr"
target_has_atomic_primitive_alignment="16"
target_has_atomic_primitive_alignment="32"
target_has_atomic_primitive_alignment="8"
target_has_atomic_primitive_alignment="ptr"
target_os="none"
target_pointer_width="32"
target_vendor="unknown"
$ cargo test --target thumbv7em-none-eabihf 2>&1 | head -n 8
   Compiling units v0.1.0 (/home/learner/lab/units)
error[E0463]: can't find crate for `std`
  --> src/format.rs:18:5
   |
18 |     extern crate std;
   |     ^^^^^^^^^^^^^^^^^ can't find crate
   |
   = note: the `thumbv7em-none-eabihf` target may not support the standard library
```

- `rustup target add thumbv7em-none-eabihf` downloaded the target's libraries.
- `cargo build --target thumbv7em-none-eabihf` built `units` for a Cortex-M4F. It's a library, so the result is `libunits.rlib`, which a program for that chip would link.
- The target's libraries are `core`, `alloc` and `compiler_builtins`, and no `std`. `compiler_builtins` has the functions that the compiler calls for what the processor has no instruction for, such as dividing 64-bit numbers on a 32-bit processor, and `memcpy`, which a system's C library usually provides.
- They take 69 MB, less than the targets in the last lesson, which had `std`.
- `rustc --print cfg` for the target: `target_os` is `none`, and `target_env` is empty. `target_arch` is `arm`, and `target_abi` is `eabihf`, the hard-float ABI from the triple. Pointers are 32 bits, and there are atomics up to 32 bits, so there's no `AtomicU64` on this chip. `panic` is `abort`, and there's no `unix` and no `target_family`.
- `cargo test --target thumbv7em-none-eabihf` fails, on the test module's `extern crate std`: the target may not support the standard library. A test harness needs `std` and something to run on, so tests stay on the host, and the build for the target checks the rest.

## Dependencies have to be no_std too

A `no_std` crate's dependencies are part of the same program, so they need to be `no_std` as well:

```console runnable
$ cargo add walkdir
    Updating crates.io index
      Adding walkdir v2.5.0 to dependencies
    Updating crates.io index
     Locking 5 packages to highest Rust 1.99.0 compatible versions
      Adding same-file v1.0.6
      Adding walkdir v2.5.0
      Adding winapi-util v0.1.11
      Adding windows-link v0.2.1
      Adding windows-sys v0.61.2
$ cargo build --target thumbv7em-none-eabihf 2>&1 | head -n 8
   Compiling same-file v1.0.6
error[E0463]: can't find crate for `std`
  |
  = note: the `thumbv7em-none-eabihf` target may not support the standard library
  = note: `std` is required by `same_file` because it does not declare `#![no_std]`

error: cannot resolve a prelude import

$ cargo remove walkdir
    Removing walkdir from dependencies
$ cargo add serde --no-default-features --features derive
    Updating crates.io index
      Adding serde v1.0.229 to dependencies
             Features:
             + derive
             + serde_derive
             - alloc
             - rc
             - std
             - unstable
    Updating crates.io index
     Locking 7 packages to highest Rust 1.99.0 compatible versions
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding serde v1.0.229
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
      Adding syn v3.0.9
      Adding unicode-ident v1.0.27
$ cargo build -q --target thumbv7em-none-eabihf && echo built
built
$ cargo remove serde
    Removing serde from dependencies
```

- `cargo add walkdir` adds the crate that [[cli-and-io]] walked directories with, and `same-file`, which it uses. The lock shows `windows-sys` and its neighbours too, which are only built on Windows.
- The build for the Cortex-M target fails in `same-file`, and the note names the reason: `std` is required by `same_file`, because it doesn't declare `#![no_std]`. `| head -n 8` keeps the first lines: the dozen errors after them come from the same missing `std`.
- `cargo remove walkdir` takes it out again. A crate that walks directories needs a file system, and there's no way around that.
- `serde` is `no_std` with its default features off. `cargo add` lists them: `- std` is off now, and `+ derive` is on.
- It builds for the target. The derive macro runs on the host when the crate is compiled, so `serde_derive` and its dependencies, `syn` and `quote`, can use `std`: only what ends up in the program has to do without.

`serde` does what most `no_std` crates do: a feature named `std`, on by default, for the parts that need `std`. Users on an operating system get everything without asking, and a `no_std` user turns the default features off.

## A std feature

Give `units` one more function, which reads a size from an environment variable, something only an operating system has. It goes behind a `std` feature:

```console runnable
$ cat Cargo.toml
[package]
name = "units"
version = "0.1.0"
edition = "2024"

[features]
default = ["std"]
std = []

[dependencies]
$ cat src/lib.rs
//! Sizes like `4K` and `64M`, read and written without the standard library.
#![no_std]

extern crate alloc;
#[cfg(feature = "std")]
extern crate std;

#[cfg(feature = "std")]
mod env;
mod format;
mod parse;

#[cfg(feature = "std")]
pub use env::size_from_env;
pub use format::format_size;
pub use parse::{SizeError, parse_size};
$ cat src/env.rs
//! Reading a size from the environment, which only `std` can do.

use crate::{SizeError, parse_size};

/// Reads the size in the environment variable `name`, or `None` when it isn't set
pub fn size_from_env(name: &str) -> Option<Result<u64, SizeError>> {
    std::env::var(name).ok().map(|v| parse_size(&v))
}
$ cat examples/cache.rs
//! Prints the cache size that CACHE_SIZE asks for, 64M when it's not set.

fn main() {
    let size = match units::size_from_env("CACHE_SIZE") {
        None => 64 << 20,
        Some(Ok(n)) => n,
        Some(Err(e)) => {
            eprintln!("CACHE_SIZE: {e}");
            std::process::exit(2);
        }
    };
    println!("cache: {} ({size} bytes)", units::format_size(size));
}
$ cargo run -q --example cache
cache: 64M (67108864 bytes)
$ CACHE_SIZE=1536k cargo run -q --example cache
cache: 1536K (1572864 bytes)
$ CACHE_SIZE=lots cargo run -q --example cache; echo "exit $?"
CACHE_SIZE: s isn't a unit: use K, M or G
exit 2
$ cargo build --target thumbv7em-none-eabihf 2>&1 | head -n 6
   Compiling units v0.1.0 (/home/learner/lab/units)
error[E0463]: can't find crate for `std`
 --> src/lib.rs:6:1
  |
6 | extern crate std;
  | ^^^^^^^^^^^^^^^^^ can't find crate
$ cargo build --target thumbv7em-none-eabihf --no-default-features
   Compiling units v0.1.0 (/home/learner/lab/units)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cargo test -q --no-default-features
error[E0425]: cannot find function `size_from_env` in crate `units`
  --> examples/cache.rs:4:29
   |
 4 |     let size = match units::size_from_env("CACHE_SIZE") {
   |                             ^^^^^^^^^^^^^ not found in `units`
   |
note: found an item that was configured out
  --> src/lib.rs:14:14
   |
13 | #[cfg(feature = "std")]
   |       --------------- the item is gated behind the `std` feature
14 | pub use env::size_from_env;
   |              ^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `units` (example "cache") due to 1 previous error
$ cat Cargo.toml
[package]
name = "units"
version = "0.1.0"
edition = "2024"

[features]
default = ["std"]
std = []

[dependencies]

[[example]]
name = "cache"
required-features = ["std"]
$ cargo test -q --no-default-features 2>&1 | grep 'test result'
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo run -q --example cache --no-default-features
error: target `cache` in package `units` requires the features: `std`
Consider enabling them by passing, e.g., `--features="std"`
```

- `[features]` declares the crate's features. `std = []` is a feature that turns on nothing else: it only makes `cfg(feature = "std")` true. `default = ["std"]` turns it on unless the user asks for no default features.
- `#[cfg(feature = "std")] extern crate std;` links `std` when the feature is on. The reference has a warning about exactly this: "Using no_std does not prevent the standard library from being linked. It is still valid to write extern crate std in the crate or in one of its dependencies; this will cause the compiler to link the std crate into the program." Here that's the point, and only when the feature asks for it.
- `mod env` and its re-export have the same `#[cfg]`, so with the feature off they don't exist.
- `env.rs` uses `std::env::var`, which returns an error when the variable isn't set. `.ok()` turns that into `None`, and `map` reads the value when there is one.
- `examples/cache.rs` is a program, which has `std` as programs do. It asks for `CACHE_SIZE`, uses 64M when it isn't set, and exits with 2 when it can't read it.
- With no variable, `64M`. With `1536k`, `1536K`: one and a half megabytes isn't a whole number of M, so it stays in K. With `lots`, the last character is `s`, which isn't a unit, so that's what the error says, and the exit status is 2.
- The build for the Cortex-M target fails now, on `extern crate std`, since the default features include `std`.
- `--no-default-features` turns the feature off, and the build works. A crate for a microcontroller would depend on `units` with `default-features = false`.
- `cargo test -q --no-default-features` fails, and not in the library: `examples/cache.rs` calls `size_from_env`, and the compiler's note finds it, configured out, gated behind the `std` feature. Cargo builds the examples when it tests.
- `[[example]]` with `name = "cache"` and `required-features = ["std"]` tells Cargo that the example needs the feature. With it off, Cargo leaves the example out, and both test runs pass.
- `cargo run --example cache --no-default-features` says the target requires the feature `std`, and how to turn it on.

Some crates write `#![cfg_attr(not(feature = "std"), no_std)]` instead: `no_std` only when the feature is off. With the feature on, which is the default, the whole crate then has `std`'s prelude, and a `Vec` used without an import in code meant for `no_std` compiles fine until someone builds without the feature. `#![no_std]` with an `extern crate std` behind the feature keeps every build on `core`'s prelude, so a mistake shows up in the default build.

## A program without std

A library leaves some things to the program that uses it. A program without `std` has to provide them itself, because `std` was providing more than functions. The Embedded Rust Book: "This runtime, among other things, takes care of setting up stack overflow protection, processing command line arguments, and spawning the main thread before a program’s main function is invoked. This runtime also won’t be available in a no_std environment." Make `~/lab/bare`, and start with nothing:

```console runnable
$ cargo new bare
    Creating binary (application) `bare` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
//! A program with no standard library and no operating system.
#![no_std]
#![no_main]
$ cargo build --target thumbv7em-none-eabihf
   Compiling bare v0.1.0 (/home/learner/lab/bare)
error: `#[panic_handler]` function required, but not found

error: could not compile `bare` (bin "bare") due to 1 previous error
$ cat src/main.rs
//! A program with no standard library and no operating system.
#![no_std]
#![no_main]

use core::panic::PanicInfo;

/// What a panic does here: nothing ever again
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}
$ cargo build --target thumbv7em-none-eabihf
   Compiling bare v0.1.0 (/home/learner/lab/bare)
warning: linker stderr: rust-lld: cannot find entry symbol _start; not setting start address
  |
  = note: `#[warn(linker_messages)]` on by default

warning: `bare` (bin "bare") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ file target/thumbv7em-none-eabihf/debug/bare
target/thumbv7em-none-eabihf/debug/bare: ELF 32-bit LSB executable, ARM, EABI5 version 1 (SYSV), statically linked, with debug_info, not stripped
```

- `#![no_main]` says there's no `main` for the compiler to call, since without `std`'s runtime nothing would call it. The Rustonomicon: "Additionally, you need to use the #![no_main] attribute to prevent the compiler from attempting to generate an entry point itself."
- The build fails: a `#[panic_handler]` function is required. `core`'s documentation lists it among the things it expects someone else to provide: "It is up to consumers of this core library to define this panic function; it is only required to never return. You should mark your implementation using #[panic_handler]."
- The handler takes a `&PanicInfo`, with the panic's message and location, and returns `!`, the type of an expression that never finishes: there's nothing to return to. This one loops forever. The Rustonomicon: "The #[panic_handler] attribute must be applied to a function with signature fn(&PanicInfo) -> ! and such function must appear once in the dependency graph of a binary / dylib / cdylib crate." Embedded programs usually take one from a crate such as `panic-halt`, which is this same loop.
- It builds, with a warning from the linker: `rust-lld` can't find the entry symbol, `_start`. Nothing says where the program starts. On a microcontroller, the start is the reset handler, found in a table at a fixed address, which is what lesson 5's `cortex-m-rt` provides.
- `file` says it's an ELF file for 32-bit Arm, `statically linked`, as there's nothing to link it to.

## A heap of its own

The program has no allocator either. Give it a function that uses a `Vec`:

```console runnable
$ cat src/main.rs
//! A program with no standard library and no operating system.
#![no_std]
#![no_main]

extern crate alloc;

use alloc::vec::Vec;
use core::panic::PanicInfo;

/// What a panic does here: nothing ever again
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

/// The sum of 1 to `n`, the long way, through a `Vec`
#[unsafe(no_mangle)]
pub extern "C" fn sum_to(n: u32) -> u32 {
    let numbers: Vec<u32> = (1..=n).collect();
    numbers.iter().sum()
}
$ cargo build --target thumbv7em-none-eabihf
   Compiling bare v0.1.0 (/home/learner/lab/bare)
error: no global memory allocator found but one is required; link to std or add `#[global_allocator]` to a static item that implements the GlobalAlloc trait

error: could not compile `bare` (bin "bare") due to 1 previous error
$ cat src/heap.rs
//! A global allocator that hands out memory from a fixed array, and never takes any back.

use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr;
use core::sync::atomic::{AtomicUsize, Ordering};

/// How many bytes there are to hand out
const SIZE: usize = 4096;

pub struct Bump {
    memory: UnsafeCell<[u8; SIZE]>,
    /// How many bytes of `memory` have been handed out
    used: AtomicUsize,
}

impl Bump {
    pub const fn new() -> Self {
        Bump {
            memory: UnsafeCell::new([0; SIZE]),
            used: AtomicUsize::new(0),
        }
    }
}

// SAFETY: `used` only changes atomically, and each allocation gets a part of `memory` that no other
// allocation gets
unsafe impl Sync for Bump {}

// SAFETY: `alloc` returns null, or a block of `layout.size()` bytes at `layout.align()` that isn't
// handed out again
unsafe impl GlobalAlloc for Bump {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let base = self.memory.get().cast::<u8>();
        let mut start = 0;
        let claimed = self
            .used
            .try_update(Ordering::Relaxed, Ordering::Relaxed, |used| {
                let addr = base as usize + used;
                start = addr.next_multiple_of(layout.align()) - base as usize;
                let end = start.checked_add(layout.size())?;
                (end <= SIZE).then_some(end)
            });
        match claimed {
            // SAFETY: `start` is inside `memory`, since `start + size` is at most SIZE
            Ok(_) => unsafe { base.add(start) },
            Err(_) => ptr::null_mut(),
        }
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}
$ cat src/main.rs
//! A program with no standard library and no operating system.
#![no_std]
#![no_main]

extern crate alloc;

mod heap;

use alloc::vec::Vec;
use core::panic::PanicInfo;

#[global_allocator]
static HEAP: heap::Bump = heap::Bump::new();

/// What a panic does here: nothing ever again
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

/// The sum of 1 to `n`, the long way, through a `Vec`
#[unsafe(no_mangle)]
pub extern "C" fn sum_to(n: u32) -> u32 {
    let numbers: Vec<u32> = (1..=n).collect();
    numbers.iter().sum()
}
$ cargo build --target thumbv7em-none-eabihf
   Compiling bare v0.1.0 (/home/learner/lab/bare)
warning: linker stderr: rust-lld: cannot find entry symbol _start; not setting start address
  |
  = note: `#[warn(linker_messages)]` on by default

warning: `bare` (bin "bare") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ cargo build
   Compiling bare v0.1.0 (/home/learner/lab/bare)
error: unwinding panics are not supported without std
  |
  = help: using nightly cargo, use -Zbuild-std with panic="abort" to avoid unwinding
  = note: since the core library is usually precompiled with panic="unwind", rebuilding your crate with panic="abort" may not be enough to fix the problem

error: could not compile `bare` (bin "bare") due to 1 previous error
```

- `sum_to` adds up 1 to `n` through a `Vec`, the long way, so that it allocates. `#[unsafe(no_mangle)]` keeps its name as `sum_to`, and `extern "C"` gives it C's calling convention, so code in another language, or a debugger, could call it.
- The build fails: no global memory allocator found. The message says what to do, link `std` or add a `#[global_allocator]` static whose type implements `GlobalAlloc`. `GlobalAlloc`'s documentation: "A memory allocator that can be registered as the standard library’s default through the #[global_allocator] attribute."
- `heap.rs` is the smallest allocator that works: a bump allocator, which hands out memory from a fixed array, one piece after the other, and never takes any back.
  - `memory` is 4096 bytes in an `UnsafeCell`, because the allocator hands out pieces of it to be written through a shared reference to a `static`. `used` counts the bytes handed out, as an `AtomicUsize`, so two callers can't get the same piece.
  - `unsafe impl Sync` promises that sharing a `Bump` between threads is sound, which a `static` needs, since `UnsafeCell` isn't `Sync` on its own. The `SAFETY` comment says why it holds.
  - `GlobalAlloc` is an `unsafe` trait: the rest of the program trusts every pointer that `alloc` returns, so implementing it is a promise, which its `SAFETY` comment states.
  - `alloc` works out where the next piece starts. `layout.align()` is the alignment the type needs, and it's the address that has to be a multiple of it, not the offset into the array, so `next_multiple_of` rounds the address up. `try_update` runs the closure on `used` and stores its answer only if `used` hasn't changed in between, trying again if it has. The closure returns `None` when the piece doesn't fit, and then `alloc` returns a null pointer, which tells `Vec` that the allocation failed.
  - `dealloc` does nothing. That's fine for a program that allocates at the start and keeps everything, and wrong for one that allocates in a loop. The `embedded-alloc` crate has allocators that free.
- `main.rs` registers it: `#[global_allocator]` on a `static`, whose `Bump::new` is a `const fn`, so it can run when the program is compiled.
- The build works. The `_start` warning is still there, since nothing says where the program starts yet.
- `cargo build` for the host fails: unwinding panics are not supported without `std`. The host target's panics unwind, which needs `std`'s runtime. The Cortex-M target's panic strategy is `abort`, which is one reason bare-metal programs build for it, and the help line points at nightly's `build-std` for the other cases.

`std` gave every program in this course three things that a `no_std` program provides for itself: a panic handler, a global allocator if it uses the heap, and an entry point, the code that runs first. A `no_std` library needs none of them, which is why most `no_std` code is libraries. To write one: `#![no_std]` in the crate root, `extern crate alloc` if it needs the heap, a `std` feature for what needs an operating system, its tests on the host, and a build for a target without `std` to prove it.

## The hooks underneath

The panic handler is not a special case written into rustc. It is a lang item: one of the "pluggable operations" that the compiler leaves to a library, named by an attribute. The unstable book: the marker tells the compiler that a piece of "functionality that" is not built into the language "but is implemented in libraries, with a special marker to tell the compiler it exists". `#[panic_handler]` is the stable spelling of one of them, and the proof is what happens when a program that already has `std` writes one:

```console runnable
$ cat handler.rs
use core::panic::PanicInfo;

/// A second answer to the question std has already answered
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

fn main() {}
$ rustc --edition 2024 handler.rs
error[E0152]: found duplicate lang item `panic_impl`
 --> handler.rs:5:1
  |
5 | / fn panic(_info: &PanicInfo) -> ! {
6 | |     loop {}
7 | | }
  | |_^
  |
  = note: the lang item is first defined in crate `std` (which `handler` depends on)
  = note: first definition in `std` loaded from /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.so, /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rlib, /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rmeta
  = note: second definition in the local crate (`handler`)

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0152`.
```

E0152 names the item, `panic_impl`, and says where the first one is: in `std`. That is the same slot the `bare` program filled by hand, and `std` had been filling it in every other program in this course.

- "Most lang items are defined by core", which is why a `no_std` crate still has operators, `Sized`, `Copy` and `Sync`: "the traits corresponding to the ==, <, dereferencing (*) and + (etc.) operators are all marked with lang items", and so are "the traits in core::marker used to indicate types of various kinds; e.g. lang items sized, sync and copy".
- "Lang items are loaded lazily by the compiler", so a program pays for one only when it uses the feature behind it, and "rustc will emit an error when an item is needed but not found in the current crate or any that it depends on" — which is the message the first build of `bare` printed.
- Two of them have stable attributes of their own, `#[panic_handler]` and `#[global_allocator]`, and those are the ones a `no_std` program is expected to write. The rest are `core`'s to define, and naming one yourself is nightly work:

```console runnable
$ cat lang.rs
#![no_std]

/// The compiler knows this type by the name in the attribute, not by its own name
#[lang = "owned_box"]
pub struct MyBox<T>(*const T);
$ rustc --edition 2024 --crate-type=rlib lang.rs
error[E0658]: lang items are subject to change
 --> lang.rs:4:3
  |
4 | #[lang = "owned_box"]
  |   ^^^^

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0658`.
```

E0658 is the error for a nightly feature on a stable compiler. Reaching for `#[lang]` almost always means either rebuilding `core`, or writing the handful of items a freestanding program needs with a nightly toolchain; the embedded crates do neither, because `#[panic_handler]` and `#[global_allocator]` cover what a program on `core` actually has to supply.

### A static that nothing refers to

A lang item is a definition the compiler looks for. The opposite problem is a definition nothing looks for, which is the normal fate of a table some other program reads out of the binary. The `used` attribute "forces a static to be kept in the output object file" — object file, not the final binary: "The linker, however, is still free to remove it."

```console runnable
$ cat statics.rs
//! Five statics, and which of them survive into the object file.

/// Kept by the attribute, although nothing refers to it
#[used]
static S1: u8 = 1;

/// Dropped: nothing refers to it
#[allow(dead_code)]
static S2: u8 = 2;

/// Kept: a public item of the crate
pub static S3: u8 = 3;

/// Kept: a public function hands out a reference to it
static S4: u8 = 4;

#[unsafe(no_mangle)]
pub fn s4() -> &'static u8 {
    &S4
}

/// Dropped: only a private, unused function refers to it
static S5: u8 = 5;

#[allow(dead_code)]
fn s5() -> &'static u8 {
    &S5
}
$ rustc --edition 2024 -O --emit=obj --crate-type=rlib statics.rs
$ LC_ALL=C nm -C statics.o
0000000000000000 R statics::S1
0000000000000000 R statics::S3
0000000000000000 r statics::S4
0000000000000000 T s4
```

`nm` lists the symbols in the object file, `-C` demangles their names. Three of the five statics are there:

- `S1` has `#[used]`, and nothing refers to it. It is in the object file because the attribute says so.
- `S2` is private and unreferenced, so it is gone.
- `S3` is public, so another crate could name it, and it stays. Its `R` is an uppercase letter, which `nm` uses for a global symbol in read-only data; `S4`'s lowercase `r` means a local one, kept because `s4` hands out a reference to it and `s4` itself is public — the `T` on the last line is a global symbol in the text, the code.
- `S5` is referred to only by a private function that nobody calls, and both are gone.

"The used attribute may only be applied to static items", and rustc says so plainly:

```console runnable
$ rustc --edition 2024 --crate-type=rlib notstatic.rs
error: the `used` attribute cannot be used on functions
 --> notstatic.rs:1:3
  |
1 | #[used]
  |   ^^^^
  |
  = help: the `used` attribute can only be applied to statics

error: aborting due to 1 previous error
```

Where this matters is a block of bytes placed at a known address for something that is not Rust to read: a bootloader's configuration, an interrupt vector table, a signature a flashing tool looks for. `#[unsafe(link_section = "…")]` puts a static in a section of its own, and the attribute is unsafe for the reason the Reference gives: "This attribute is unsafe as it allows users to place data and code into sections of memory not expecting them, such as mutable data into read-only areas." On its own, though, the section is not enough:

```console runnable
$ cat src/main.rs
//! A program whose first eight bytes are read by something that is not Rust.
#![no_std]
#![no_main]

use core::panic::PanicInfo;

/// The bootloader reads this block at a fixed address; no Rust code ever touches it
#[unsafe(link_section = ".boot_config")]
static CONFIG: [u8; 8] = *b"baud9600";

/// What a panic does here: nothing ever again
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}
$ cargo build --target thumbv7em-none-eabihf
   Compiling config v0.1.0 (/home/learner/lab/config)
warning: static `CONFIG` is never used
 --> src/main.rs:9:8
  |
9 | static CONFIG: [u8; 8] = *b"baud9600";
  |        ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: linker stderr: rust-lld: cannot find entry symbol _start; not setting start address
  |
  = note: `#[warn(linker_messages)]` on by default

warning: `config` (bin "config") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
$ readelf -S -W target/thumbv7em-none-eabihf/debug/config | grep -c boot_config
0
$ nm target/thumbv7em-none-eabihf/debug/config | wc -l
0
```

The warning says it: the static is never used. Nothing in the program refers to `CONFIG`, so it never reached the object file, and the section it asked for is not in the binary at all — `grep -c` counts no line, and the binary has no symbols. Add the attribute:

```console runnable
$ sed -n "7,10p" src/main.rs
/// The bootloader reads this block at a fixed address; no Rust code ever touches it
#[used]
#[unsafe(link_section = ".boot_config")]
static CONFIG: [u8; 8] = *b"baud9600";
$ cargo build --target thumbv7em-none-eabihf
   Compiling config v0.1.0 (/home/learner/lab/config)
warning: linker stderr: rust-lld: cannot find entry symbol _start; not setting start address
  |
  = note: `#[warn(linker_messages)]` on by default

warning: `config` (bin "config") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ readelf -S -W target/thumbv7em-none-eabihf/debug/config | grep boot_config
  [ 1] .boot_config      PROGBITS        00010094 000094 000008 00  AR  0   0  1
$ objdump -s -j .boot_config target/thumbv7em-none-eabihf/debug/config

target/thumbv7em-none-eabihf/debug/config:     file format elf32-littlearm

Contents of section .boot_config:
 10094 62617564 39363030                    baud9600        
$ nm target/thumbv7em-none-eabihf/debug/config
00010094 r _RNvCsbyYvqV4PHC0_6config6CONFIG
```

- The dead-code warning is gone too: `#[used]` is a use.
- `readelf -S` now lists `.boot_config`, eight bytes at address `0x10094`, with the flags `A` for allocated and `R` for read-only.
- `objdump -s -j` dumps the section's contents: `62617564 39363030`, which is `baud9600`, exactly the bytes the static holds.
- `nm` finds one symbol, the mangled name of `CONFIG`, at that address.

`#[unsafe(no_mangle)]`, which the `sum_to` function above uses, keeps a symbol for the same reason from the other side: "In addition to disabling name mangling, the no_mangle attribute causes the symbol to be publicly exported from the produced library or object file, similar to the used attribute."

## Check yourself

```quiz
id: kept-static
question: "An embedded binary needs eight bytes at a fixed address for a bootloader to read. The static has `#[unsafe(link_section = \".boot_config\")]` and nothing in Rust refers to it. What else does it need?"
options:
  - text: "`#[used]`, so the static reaches the object file at all"
    correct: true
  - text: "`pub`, so the section is exported"
    why: "A private static with `#[used]` is kept; a `pub` one in a binary crate still has no other crate to refer to it."
  - text: Nothing — `link_section` is enough on its own
    why: "The build warns that the static is never used, and `readelf` finds no such section in the output."
explain: "`#[used]` forces the static into the object file and counts as a use, so the dead-code warning goes too. The linker is still allowed to drop it, which is what a linker script's KEEP is for."
```

```quiz
id: panic-lang-item
question: "What does the compiler mean by a lang item, and which ones does a `no_std` program have to supply?"
options:
  - text: A definition the compiler looks up by name in a library; the panic handler and, if it allocates, the global allocator
    correct: true
  - text: "A function with `#[unsafe(no_mangle)]`; a `no_std` program has to export `_start`"
    why: "An entry point is a linker matter, not a lang item, and `no_mangle` only fixes the symbol's name."
  - text: "An item from `core`; a `no_std` program supplies none of them, since `core` is always there"
    why: "`core` defines most of them, and the panic handler is one it deliberately leaves out."
explain: "Writing `#[lang]` yourself is nightly-only. The two stable doors are `#[panic_handler]` and `#[global_allocator]`, and a program with `std` uses neither, because `std` fills both."
```

```quiz
id: host-test-proves
question: "`cargo test` passes for a crate with `#![no_std]` at the top. Does that show it works on a target without `std`?"
options:
  - text: "No: on the host `std` is always there, so a dependency or an `extern crate std` could use it unnoticed. A build for a target without `std`, such as `thumbv7em-none-eabihf`, shows it"
    correct: true
  - text: "Yes: `#![no_std]` makes the compiler refuse anything from `std`, in the crate and its dependencies"
    why: "It only changes this crate's prelude and stops `std` being linked automatically. `walkdir` added `std` through `same-file`, and that only failed in the build for the Cortex-M target."
  - text: "Yes, as long as the tests don't use `std` themselves"
    why: "Tests can use `std`, as `format.rs`'s did with `extern crate std`, and that's fine. What they can't show is what the library pulls in for a target that has no `std`."
explain: "Tests run on the host, and the build for the target checks the library. `cargo test --target thumbv7em-none-eabihf` failed, since a test harness needs `std` too."
```

```quiz
id: hashmap-alloc
question: "`alloc::collections` has `BTreeMap`, but not `HashMap`. Why?"
options:
  - text: "`std`'s `HashMap` starts its hasher from random keys that the operating system provides, and `alloc` has no operating system to ask"
    correct: true
  - text: "A hash table needs more memory than a microcontroller has"
    why: "It needs no more than a `BTreeMap`. The `hashbrown` crate is the same table on `alloc` alone, with a hasher you choose."
  - text: "Hashing needs floating point, which `core` doesn't have"
    why: "Hashing is integer arithmetic, and `core` has floating point anyway. The missing part is the random seed."
explain: "The Embedded Rust Book: HashMap and HashSet are not available due to a lack of a secure random number generator. The random keys keep anyone from choosing keys that all land in one bucket."
```

```quiz
id: std-feature-shape
question: "`units` writes `#![no_std]` and `#[cfg(feature = \"std\")] extern crate std;` rather than `#![cfg_attr(not(feature = \"std\"), no_std)]`. What does that buy?"
options:
  - text: "Every build uses `core`'s prelude, so code that uses `Vec` or `String` without importing them fails in the default build, not only without the feature"
    correct: true
  - text: "It makes the crate smaller, since `std` is never linked"
    why: "With the feature on, `extern crate std` links `std`, as it does with `cfg_attr`. Both link `std` exactly when the feature is on."
  - text: "`cfg_attr` can't be used on `no_std`"
    why: "It can, and many crates use it. With it, the default build has the `std` prelude, which is what lets a `no_std` mistake hide."
explain: "With `cfg_attr`, `std`'s prelude is in scope whenever the feature is on, which is the default. A mistake shows only in a build with `--no-default-features`."
```

```quiz
id: proc-macro-std
question: "With its default features off, `serde` builds for the Cortex-M target, though `serde_derive` and `syn` use `std`. Why is that fine?"
options:
  - text: "The derive macro runs on the host while the crate is compiled, so it's built for the host, and only what ends up in the program has to be `no_std`"
    correct: true
  - text: "`--no-default-features` turns `std` off in `serde_derive` and `syn` too"
    why: "Features apply to the crate they're named for. The macro crates are built for the host, where `std` is there, whatever `serde`'s features are."
  - text: "Proc macros are only type-checked for the target, not built"
    why: "They're built, as programs that `rustc` loads and runs during the compilation. That's why they're built for the host, as the `serde` derive was in the last lesson's `crt-static` build."
explain: "A proc macro is part of the compiler's run, not of the program. Build scripts are the same: they run on the host and can use `std`."
```

```quiz
id: bare-binary-needs
question: "`~/lab/bare` has `#![no_std]` and `#![no_main]`, and uses a `Vec`. What does it have to provide that `std` provided before?"
options:
  - text: "A `#[panic_handler]`, a `#[global_allocator]` for the `Vec`, and an entry point, which is still missing, as the linker's `_start` warning says"
    correct: true
  - text: "Only a `main` function, since `#![no_main]` means the compiler expects one with a different name"
    why: "`#![no_main]` means the compiler doesn't make an entry point at all. The panic handler and the allocator were errors before the program linked."
  - text: "A panic handler only: `alloc` brings an allocator along"
    why: "`alloc` has the collections, and asks for an allocator: the build failed with no global memory allocator found, until `HEAP` was registered."
explain: "A library needs none of these, and the program that uses it provides each one once. On a microcontroller, lesson 5's `cortex-m-rt` provides the entry point, and a crate such as `panic-halt` the handler."
```

```quiz
id: bump-align
question: "The bump allocator rounds the address up to `layout.align()`, not the offset into `memory`. Why?"
options:
  - text: "Alignment is a property of the address, and the `u8` array can start at any address, so an offset that's a multiple of 8 isn't always an address that is"
    correct: true
  - text: "It's the same either way, since `memory` starts at address 0"
    why: "`memory` is somewhere in the program's static memory, wherever the linker put it. Only the address tells whether a `u64` there is aligned."
  - text: "Rounding the offset would waste memory"
    why: "Both waste a few bytes at most. Rounding the offset can give a misaligned pointer, which is undefined behavior for the type that gets it."
explain: "`GlobalAlloc::alloc` promises a block at the alignment the layout asks for. A `[u8; N]` only promises alignment 1."
```

## Practice

```task
id: no-std-port
title: Port a library to no_std
goal: |
  `~/lab/tally` counts the words in a text and finds the most common ones, with `std`. Make it a `no_std` library that a microcontroller could use, keeping what needs `std` for those who have it:

  - With `--no-default-features`, it builds for `thumbv7em-none-eabihf`.
  - `count` and `top` work without `std`, and give the same answers: words are lowercased, the most common come first, and ties are in alphabetical order.
  - `print_top`, which reads a file and prints, is there with the default features, behind a feature named `std`.
  - `cargo test` passes with the default features and with `--no-default-features`.
hints:
  - "`HashMap` needs `std`. `alloc::collections::BTreeMap` has the same `entry` and indexing, and it keeps its keys in order, which doesn't change what `top` returns."
  - "`String`, `Vec`, `Box` and `ToString` are in `alloc`, after `extern crate alloc;` in the crate root. `to_lowercase` and slices' `sort_by` come with `alloc` too, since they need the heap. `Error` and `fmt` are in `core`."
  - "`[features]` with `default = [\"std\"]` and `std = []`, then `#[cfg(feature = \"std\")]` on `extern crate std;` and on `print_top`, which names `std::fs`, `std::println!` and `std::boxed::Box` by their paths."
  - "The test module still uses `to_string`, whose trait isn't in the `core` prelude: import it, or add `extern crate std;` to the tests."
folder: /home/learner/lab/tally
setup: |
  rustup target list --installed | grep -q '^thumbv7em-none-eabihf$' || rustup target add thumbv7em-none-eabihf > /dev/null 2>&1
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tally/src
    cd /home/learner/lab/tally
    printf '[package]\nname = "tally"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Counting the words in a text, and finding the most common ones.

  use std::collections::HashMap;
  use std::error::Error;
  use std::fmt;

  /// What can go wrong when finding the most common words
  #[derive(Debug, PartialEq, Eq)]
  pub enum TallyError {
      /// The text has no words in it
      NoWords,
  }

  impl fmt::Display for TallyError {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          match self {
              TallyError::NoWords => write!(f, "the text has no words in it"),
          }
      }
  }

  impl Error for TallyError {}

  /// How many times each word is in `text`, with words lowercased
  pub fn count(text: &str) -> HashMap<String, usize> {
      let mut counts = HashMap::new();
      for word in text.split_whitespace() {
          *counts.entry(word.to_lowercase()).or_insert(0) += 1;
      }
      counts
  }

  /// The `n` most common words, most common first, and alphabetical when counts tie
  pub fn top(text: &str, n: usize) -> Result<Vec<(String, usize)>, TallyError> {
      let mut words: Vec<(String, usize)> = count(text).into_iter().collect();
      if words.is_empty() {
          return Err(TallyError::NoWords);
      }
      words.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
      words.truncate(n);
      Ok(words)
  }

  /// Prints the `n` most common words in the file at `path`, a `COUNT WORD` line for each
  pub fn print_top(path: &str, n: usize) -> Result<(), Box<dyn Error>> {
      let text = std::fs::read_to_string(path)?;
      for (word, times) in top(&text, n)? {
          println!("{times} {word}");
      }
      Ok(())
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn counts_ignore_case() {
          let counts = count("The cat saw the dog");
          assert_eq!(counts["the"], 2);
          assert_eq!(counts["cat"], 1);
      }

      #[test]
      fn top_breaks_ties_alphabetically() {
          let words = top("b a c b a b", 2).unwrap();
          assert_eq!(words, [("b".to_string(), 3), ("a".to_string(), 2)]);
      }

      #[test]
      fn no_words() {
          assert_eq!(top("  \n ", 3), Err(TallyError::NoWords));
      }
  }
  RS
  fi
checks:
  - name: "With `--no-default-features`, it builds for `thumbv7em-none-eabihf`"
    run: |
      cd /home/learner/lab/tally || exit 0
      cargo build -q --offline --target thumbv7em-none-eabihf --no-default-features 2>/var/tmp/tally.err && echo built || echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/tally.err)"
    expect: "built"
    timeout: 180
  - name: "`count` and `top` give the same answers without `std`"
    run: |
      rm -rf /var/tmp/tally-probe && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/tally/ /var/tmp/tally-probe/
      cd /var/tmp/tally-probe && mkdir -p examples
      cat > examples/check_top.rs <<'RS'
      fn main() {
          for (word, times) in tally::top("B a c b A b", 2).unwrap() {
              println!("{times} {word}");
          }
          println!("{}", tally::count("The cat saw the dog")["the"]);
          println!("{}", tally::top(" \n ", 3).unwrap_err());
      }
      RS
      cargo run -q --offline --no-default-features --example check_top --target-dir /var/tmp/tally-target 2>/var/tmp/tally.err || echo "it fails: $(grep -m 1 -E '^error|panicked' /var/tmp/tally.err)"
    expect: "3 b\n2 a\n2\nthe text has no words in it"
    timeout: 180
  - name: "`print_top` is there with the default features"
    run: |
      rm -rf /var/tmp/tally-probe && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/tally/ /var/tmp/tally-probe/
      cd /var/tmp/tally-probe && mkdir -p examples
      printf 'one Two two\nthree THREE three\n' > /var/tmp/tally-words.txt
      cat > examples/check_print.rs <<'RS'
      fn main() {
          tally::print_top("/var/tmp/tally-words.txt", 2).unwrap();
          println!("{}", tally::print_top("/var/tmp/tally-none.txt", 2).is_err());
      }
      RS
      cargo run -q --offline --example check_print --target-dir /var/tmp/tally-target 2>/var/tmp/tally.err || echo "it fails: $(grep -m 1 -E '^error|panicked' /var/tmp/tally.err)"
    expect: "3 three\n2 two\ntrue"
    timeout: 180
  - name: "`cargo test` passes with the default features and without them"
    run: |
      cd /home/learner/lab/tally || exit 0
      d=fails; cargo test -q --offline > /dev/null 2>&1 && d=passes
      n=fails; cargo test -q --offline --no-default-features > /dev/null 2>&1 && n=passes
      echo "default: $d; --no-default-features: $n"
    expect: "default: passes; --no-default-features: passes"
    timeout: 240
solution: |
  cd /home/learner/lab/tally
  cat > Cargo.toml <<'TOML'
  [package]
  name = "tally"
  version = "0.1.0"
  edition = "2024"

  [features]
  default = ["std"]
  std = []

  [dependencies]
  TOML
  cat > src/lib.rs <<'RS'
  //! Counting the words in a text, and finding the most common ones.
  #![no_std]

  extern crate alloc;
  #[cfg(feature = "std")]
  extern crate std;

  use alloc::collections::BTreeMap;
  use alloc::string::String;
  use alloc::vec::Vec;
  use core::error::Error;
  use core::fmt;

  /// What can go wrong when finding the most common words
  #[derive(Debug, PartialEq, Eq)]
  pub enum TallyError {
      /// The text has no words in it
      NoWords,
  }

  impl fmt::Display for TallyError {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          match self {
              TallyError::NoWords => write!(f, "the text has no words in it"),
          }
      }
  }

  impl Error for TallyError {}

  /// How many times each word is in `text`, with words lowercased
  pub fn count(text: &str) -> BTreeMap<String, usize> {
      let mut counts = BTreeMap::new();
      for word in text.split_whitespace() {
          *counts.entry(word.to_lowercase()).or_insert(0) += 1;
      }
      counts
  }

  /// The `n` most common words, most common first, and alphabetical when counts tie
  pub fn top(text: &str, n: usize) -> Result<Vec<(String, usize)>, TallyError> {
      let mut words: Vec<(String, usize)> = count(text).into_iter().collect();
      if words.is_empty() {
          return Err(TallyError::NoWords);
      }
      words.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
      words.truncate(n);
      Ok(words)
  }

  /// Prints the `n` most common words in the file at `path`, a `COUNT WORD` line for each
  #[cfg(feature = "std")]
  pub fn print_top(path: &str, n: usize) -> Result<(), std::boxed::Box<dyn Error>> {
      let text = std::fs::read_to_string(path)?;
      for (word, times) in top(&text, n)? {
          std::println!("{times} {word}");
      }
      Ok(())
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use alloc::string::ToString;

      #[test]
      fn counts_ignore_case() {
          let counts = count("The cat saw the dog");
          assert_eq!(counts["the"], 2);
          assert_eq!(counts["cat"], 1);
      }

      #[test]
      fn top_breaks_ties_alphabetically() {
          let words = top("b a c b a b", 2).unwrap();
          assert_eq!(words, [("b".to_string(), 3), ("a".to_string(), 2)]);
      }

      #[test]
      fn no_words() {
          assert_eq!(top("  \n ", 3), Err(TallyError::NoWords));
      }
  }
  RS
  cargo test -q
  cargo test -q --no-default-features
  cargo build --target thumbv7em-none-eabihf --no-default-features
```

```task
id: stack-str
title: Text without a heap
goal: |
  A `no_std` program without an allocator has no `String`, but `core::fmt::Write` works with anything that can take a `&str`. In `~/lab/fixed`, finish `StackStr<N>`, which keeps up to `N` bytes of text inline, and `format_size`, which uses it:

  - `write_str` appends the text when it fits in the `N` bytes. When it doesn't, it writes none of it, and returns `Err(fmt::Error)`. So `write!` works on a `StackStr`, and fails when the text is too long.
  - `as_str` returns the text written so far.
  - `format_size(n)` writes a size the way `units` does, `4K`, `3M`, `5G`, or the bytes when no unit divides it, into a `StackStr<24>`.
  - The crate uses neither `std` nor `alloc`: a `no_std` program for `thumbv7em-none-eabihf` with no global allocator can use it.
hints:
  - "`N` is in bytes, and `s.len()` is the length of a `&str` in bytes. Counting characters instead lets a write overflow the array when the text isn't ASCII."
  - "`self.buf[self.len..end].copy_from_slice(s.as_bytes())` copies the bytes in. Check that `end` is at most `N` first."
  - "Only whole `&str`s are ever copied in, so the bytes are always UTF-8, and `core::str::from_utf8` on `&self.buf[..self.len]` always succeeds."
  - "`format_size` can use `write!(s, \"{}{unit}\", n >> shift)` once it has `use core::fmt::Write;`. A `u64` has at most 20 digits, so a size always fits in 24 bytes."
folder: /home/learner/lab/fixed
setup: |
  rustup target list --installed | grep -q '^thumbv7em-none-eabihf$' || rustup target add thumbv7em-none-eabihf > /dev/null 2>&1
  if [ ! -e /home/learner/lab/fixed/Cargo.toml ]; then
    mkdir -p /home/learner/lab/fixed/src
    cd /home/learner/lab/fixed
    printf '[package]\nname = "fixed"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Text built inline, with no heap: for `no_std` code without an allocator.
  #![no_std]

  use core::fmt;

  /// Up to `N` bytes of text, kept inline
  pub struct StackStr<const N: usize> {
      buf: [u8; N],
      len: usize,
  }

  impl<const N: usize> StackStr<N> {
      /// An empty one
      pub const fn new() -> Self {
          StackStr { buf: [0; N], len: 0 }
      }

      /// The text written so far
      pub fn as_str(&self) -> &str {
          todo!()
      }
  }

  impl<const N: usize> fmt::Write for StackStr<N> {
      /// Appends `s` if it fits, and otherwise writes none of it and returns an error
      fn write_str(&mut self, s: &str) -> fmt::Result {
          let _ = s;
          todo!()
      }
  }

  /// Writes a size the way `units` does, in the largest unit that divides it
  pub fn format_size(n: u64) -> StackStr<24> {
      let _ = n;
      todo!()
  }
  RS
  fi
checks:
  - name: "`write!` appends while the text fits, and a write that doesn't fit writes nothing"
    run: |
      rm -rf /var/tmp/fixed-probe && mkdir -p /var/tmp/fixed-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/fixed/ /var/tmp/fixed-probe/
      cd /var/tmp/fixed-probe && mkdir -p examples
      cat > examples/check_write.rs <<'RS'
      use std::fmt::Write;

      fn main() {
          let mut s = fixed::StackStr::<8>::new();
          println!("{:?}", write!(s, "{}-{}", 12, "ab"));
          println!("{}", s.as_str());
          println!("{:?}", s.write_str("wxyz"));
          println!("{}", s.as_str());
          println!("{:?}", s.write_str("xyz"));
          println!("{}", s.as_str());
          println!("{:?}", s.write_str(""));
      }
      RS
      cargo run -q --offline --example check_write --target-dir /var/tmp/fixed-target 2>/var/tmp/fixed.err || echo "it fails: $(grep -m 1 -E '^error|panicked' /var/tmp/fixed.err)"
    expect: "Ok(())\n12-ab\nErr(Error)\n12-ab\nOk(())\n12-abxyz\nOk(())"
    timeout: 180
  - name: "The capacity is in bytes, for text that isn't ASCII too"
    run: |
      rm -rf /var/tmp/fixed-probe && mkdir -p /var/tmp/fixed-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/fixed/ /var/tmp/fixed-probe/
      cd /var/tmp/fixed-probe && mkdir -p examples
      cat > examples/check_bytes.rs <<'RS'
      use std::fmt::Write;

      fn main() {
          let mut s = fixed::StackStr::<5>::new();
          println!("{:?}", s.write_str("é"));
          println!("{:?}", s.write_str("éé"));
          println!("{:?}", s.write_str("abc"));
          println!("{}", s.as_str());
      }
      RS
      cargo run -q --offline --example check_bytes --target-dir /var/tmp/fixed-target 2>/var/tmp/fixed.err || echo "it fails: $(grep -m 1 -E '^error|panicked' /var/tmp/fixed.err)"
    expect: "Ok(())\nErr(Error)\nOk(())\néabc"
    timeout: 180
  - name: "`format_size` writes sizes the way `units` does"
    run: |
      rm -rf /var/tmp/fixed-probe && mkdir -p /var/tmp/fixed-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/fixed/ /var/tmp/fixed-probe/
      cd /var/tmp/fixed-probe && mkdir -p examples
      cat > examples/check_sizes.rs <<'RS'
      fn main() {
          for n in [0, 1000, 4096, 3 << 20, 5 << 30, (1 << 30) + 1, u64::MAX] {
              print!("{} ", fixed::format_size(n).as_str());
          }
          println!();
      }
      RS
      cargo run -q --offline --example check_sizes --target-dir /var/tmp/fixed-target 2>/var/tmp/fixed.err || echo "it fails: $(grep -m 1 -E '^error|panicked' /var/tmp/fixed.err)"
    expect: "0 1000 4K 3M 5G 1073741825 18446744073709551615"
    timeout: 180
  - name: "A `no_std` program with no global allocator can use it"
    run: |
      rm -rf /var/tmp/fixed-probe /var/tmp/fixed-bare && mkdir -p /var/tmp/fixed-probe /var/tmp/fixed-bare/src
      rsync -a --exclude target --exclude .git /home/learner/lab/fixed/ /var/tmp/fixed-probe/
      cd /var/tmp/fixed-bare
      printf '[package]\nname = "fixed-bare"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nfixed = { path = "/var/tmp/fixed-probe" }\n' > Cargo.toml
      cat > src/main.rs <<'RS'
      #![no_std]
      #![no_main]

      use core::fmt::Write;
      use core::panic::PanicInfo;

      #[panic_handler]
      fn panic(_info: &PanicInfo) -> ! {
          loop {}
      }

      #[unsafe(no_mangle)]
      pub extern "C" fn size_len(n: u64) -> usize {
          let mut s = fixed::StackStr::<32>::new();
          let _ = write!(s, "[{}]", fixed::format_size(n).as_str());
          s.as_str().len()
      }
      RS
      cargo build -q --offline --target thumbv7em-none-eabihf --target-dir /var/tmp/fixed-target 2>/var/tmp/fixed.err && echo builds || echo "the program doesn't build: $(grep -m 1 -E '^error' /var/tmp/fixed.err)"
    expect: "builds"
    timeout: 180
solution: |
  cd /home/learner/lab/fixed
  cat > src/lib.rs <<'RS'
  //! Text built inline, with no heap: for `no_std` code without an allocator.
  #![no_std]

  use core::fmt::{self, Write};

  /// Up to `N` bytes of text, kept inline
  pub struct StackStr<const N: usize> {
      buf: [u8; N],
      len: usize,
  }

  impl<const N: usize> StackStr<N> {
      /// An empty one
      pub const fn new() -> Self {
          StackStr { buf: [0; N], len: 0 }
      }

      /// The text written so far
      pub fn as_str(&self) -> &str {
          // Only whole `&str`s are ever copied in, so the bytes are always UTF-8
          core::str::from_utf8(&self.buf[..self.len]).expect("only whole strings are written")
      }
  }

  impl<const N: usize> fmt::Write for StackStr<N> {
      /// Appends `s` if it fits, and otherwise writes none of it and returns an error
      fn write_str(&mut self, s: &str) -> fmt::Result {
          let end = self.len + s.len();
          if end > N {
              return Err(fmt::Error);
          }
          self.buf[self.len..end].copy_from_slice(s.as_bytes());
          self.len = end;
          Ok(())
      }
  }

  /// Writes a size the way `units` does, in the largest unit that divides it
  pub fn format_size(n: u64) -> StackStr<24> {
      let mut s = StackStr::new();
      let unit = [(30, 'G'), (20, 'M'), (10, 'K')]
          .into_iter()
          .find(|&(shift, _)| n != 0 && n % (1 << shift) == 0);
      // A u64 has at most 20 digits, so the text always fits, and the result can't be an error
      let _ = match unit {
          Some((shift, unit)) => write!(s, "{}{unit}", n >> shift),
          None => write!(s, "{n}"),
      };
      s
  }
  RS
  cargo build --target thumbv7em-none-eabihf
```
