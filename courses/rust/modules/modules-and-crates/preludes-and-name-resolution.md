---
id: preludes-and-name-resolution
title: Preludes and name resolution
summary: "`Vec`, `Some` and `println!` work without a `use` because of the prelude, a module of names every module can see, and the crate's edition decides which one: `TryFrom` arrived in 2021. Read the prelude's source, see how a module's own items shadow it, and meet namespaces, which let a type and a function share a name and explain why `impl Debug` fails without an import. Then the extern prelude: the crates Cargo passes with `--extern`, `extern crate` for the ones it doesn't, and `::name` for a crate that a local item hides."
minutes: 35
objectives:
  - Know what the standard library prelude brings into every module, read it in the toolchain's source, and know that the edition picks its version, so `TryFrom` and `TryInto` need 2021 or later
  - Know that prelude names are a fallback, not items of the module, so `self::Vec` fails and a module's own `Result` shadows the prelude's
  - Use namespaces to explain why a tuple struct's name is also a function, why a local variable can hide a function, and E0404 for `impl Debug`
  - Know how crates reach the extern prelude through Cargo's `--extern`, when `extern crate` is still needed, and that `::name` always means a crate
sources:
  - title: The Rust Reference, Preludes
    url: https://doc.rust-lang.org/reference/names/preludes.html
  - title: The Rust Reference, Namespaces
    url: https://doc.rust-lang.org/reference/names/namespaces.html
  - title: The Rust Reference, Extern crate declarations
    url: https://doc.rust-lang.org/reference/items/extern-crates.html
  - title: The Rust Edition Guide, Path and module system changes
    url: https://doc.rust-lang.org/edition-guide/rust-2018/path-changes.html
resources:
  - title: The standard library, std::prelude
    url: https://doc.rust-lang.org/std/prelude/index.html
    kind: reference
    note: "The full list of names in the prelude, with a line on why each one is there, and the edition modules."
  - title: The Rust Edition Guide, Additions to the prelude
    url: https://doc.rust-lang.org/edition-guide/rust-2021/prelude.html
    kind: reference
    note: "What the 2021 prelude added, and why adding a trait to the prelude needs a new edition."
---

## Names you never imported

Every program so far has used `Vec`, `String`, `Option` and `println!` without a `use`. In `~/lab/names`, a new binary package:

```console runnable
$ cat src/main.rs
fn main() {
    let mut words: Vec<String> = Vec::new();
    words.push("crate".to_string());
    words.push(String::from("module"));
    let first: Option<&String> = words.first();
    let size = Box::new(words.len());
    println!("{first:?} {size}");
}
$ cargo run -q
Some("crate") 2
```

- `Vec`, `String`, `Option`, `Box`, the method `to_string` and the variant `Some` are all used without a `use`, and the program builds.
- The Reference: "A prelude is a collection of names that are automatically brought into scope of every module in a crate."

Not everything in `std` is in it:

```console runnable
$ cat src/main.rs
fn main() {
    let mut stock = HashMap::new();
    stock.insert("tea", 3);
    println!("{stock:?}");
}
$ cargo build -q
error[E0433]: cannot find type `HashMap` in this scope
 --> src/main.rs:2:21
  |
2 |     let mut stock = HashMap::new();
  |                     ^^^^^^^ use of undeclared type `HashMap`
  |
help: consider importing this struct
  |
1 + use std::collections::HashMap;
  |

For more information about this error, try `rustc --explain E0433`.
error: could not compile `names` (bin "names") due to 1 previous error
```

- [E0433](https://doc.rust-lang.org/error_codes/E0433.html): `cannot find type HashMap in this scope`. `HashMap` is in the standard library, at `std::collections::HashMap`, but not in the prelude.
- The help writes the `use` for you: `1 + use std::collections::HashMap;` means "add this as line 1".

## The prelude is a module

The prelude is not a list built into the compiler: it is an ordinary module of `pub use` declarations in the standard library. rustup installed the library's source with the toolchain (the `rust-src` component, which rust-analyzer reads), so you can look at it:

```console runnable
$ ls "$(rustc --print sysroot)/lib/rustlib/src/rust/library"
Cargo.lock
Cargo.toml
alloc
alloctests
backtrace
compiler-builtins
core
coretests
panic_abort
panic_unwind
portable-simd
proc_macro
profiler_builtins
rtstartup
rustc-std-workspace-alloc
rustc-std-workspace-core
rustc-std-workspace-std
std
std_detect
stdarch
sysroot
test
unwind
vendor
windows-sys
windows_link
$ cd "$(rustc --print sysroot)/lib/rustlib/src/rust/library" && grep -E "^pub use crate::(option|result|boxed|string|vec)" std/src/prelude/v1.rs
pub use crate::option::Option::{self, None, Some};
pub use crate::result::Result::{self, Err, Ok};
pub use crate::boxed::Box;
pub use crate::string::{String, ToString};
pub use crate::vec::Vec;
$ cd "$(rustc --print sysroot)/lib/rustlib/src/rust/library" && sed -n "/^pub mod rust_2024/,/^}/p" std/src/prelude/mod.rs | grep -v -E "^\s*(#|///)"
pub mod rust_2024 {
    pub use super::v1::*;

    pub use core::prelude::rust_2024::*;

    // There are two different panic macros, one in `core` and one in `std`. They are slightly
    // different. For `std` we explicitly want the one defined in `std`.
    pub use super::v1::panic;
}
$ cd "$(rustc --print sysroot)/lib/rustlib/src/rust/library" && sed -n "/^pub mod rust_2024/,/^}/p" core/src/prelude/mod.rs | grep -v -E "^\s*(#|///)"
pub mod rust_2024 {
    pub use super::v1::*;

    pub use crate::iter::FromIterator;

    pub use crate::convert::{TryFrom, TryInto};

    pub use crate::future::{Future, IntoFuture};
}
```

- `rustc --print sysroot` prints the toolchain's folder, and `lib/rustlib/src/rust/library` in it holds the standard library's source, one folder per crate. `core`, `alloc` and `std` are the three that matter here: `core` works without an operating system, `alloc` adds heap types such as `Box` and `Vec`, and `std` re-exports both and adds files, threads and the rest.
- `std/src/prelude/v1.rs` is the base prelude. The `grep` picks five of its lines: `Option` with its variants `None` and `Some`, `Result` with `Err` and `Ok`, `Box`, `String` and `ToString`, and `Vec`. `{self, None, Some}` imports the enum and two of its variants, as in the use lesson.
- The rest of the file brings in traits such as `Clone`, `Copy`, `PartialEq`, `Iterator`, `From`, `Into` and `Drop`, the functions `drop` and `size_of`, and macros such as `println!`, `format!`, `vec!`, `assert!` and the derive macros.
- Each edition has a prelude module of its own. `std::prelude::rust_2024` is everything in `v1`, then `core::prelude::rust_2024`, then std's `panic!`, as the comment explains. And `core::prelude::rust_2024` adds three lines to `v1`: `FromIterator`, `TryFrom` and `TryInto`, which arrived in the 2021 prelude, and `Future` and `IntoFuture`, new in 2024.
- The Reference: "The module used depends on the crate's edition". A 2015 or 2018 crate gets `rust_2015` or `rust_2018`, which are the same as `v1`.

## The edition picks the prelude

The `edition` field in `Cargo.toml`, from the first lesson of this module, picks the prelude. Set it to 2018 and use two of the names 2021 added:

```console runnable
$ sed -i "s/^edition = \"2024\"/edition = \"2018\"/" Cargo.toml
$ grep edition Cargo.toml
edition = "2018"
$ cat src/main.rs
fn main() {
    let byte = u8::try_from(300);
    let small: Result<u16, _> = 200_i64.try_into();
    println!("{byte:?} {small:?}");
}
$ cargo build -q
error[E0599]: no associated function or constant named `try_from` found for type `u8` in the current scope
 --> src/main.rs:2:20
  |
2 |     let byte = u8::try_from(300);
  |                    ^^^^^^^^ associated function or constant not found in `u8`
  |
  = help: items from traits can only be used if the trait is in scope
help: trait `TryFrom` which provides `try_from` is implemented but not in scope; perhaps you want to import it
  |
1 + use std::convert::TryFrom;
  |
help: there is an associated function `from` with a similar name
  |
2 -     let byte = u8::try_from(300);
2 +     let byte = u8::from(300);
  |

error[E0599]: no method named `try_into` found for type `i64` in the current scope
   --> src/main.rs:3:41
    |
  3 |     let small: Result<u16, _> = 200_i64.try_into();
    |                                         ^^^^^^^^
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/convert/mod.rs:625:8
    |
625 |     fn try_into(self) -> Result<T, Self::Error>;
    |        -------- the method is available for `i64` here
    |
    = help: items from traits can only be used if the trait is in scope
    = note: 'std::convert::TryInto' is included in the prelude starting in Edition 2021
help: trait `TryInto` which provides `try_into` is implemented but not in scope; perhaps you want to import it
    |
  1 + use std::convert::TryInto;
    |
help: there is a method `into` with a similar name
    |
  3 -     let small: Result<u16, _> = 200_i64.try_into();
  3 +     let small: Result<u16, _> = 200_i64.into();
    |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `names` (bin "names") due to 2 previous errors
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html), twice. `u8::try_from` is a function of the trait `TryFrom`, and `.try_into()` a method of the trait `TryInto`. The first help says why it matters: `items from traits can only be used if the trait is in scope`.
- The note on the second error: `'std::convert::TryInto' is included in the prelude starting in Edition 2021`. In a 2018 crate, neither trait is in scope until you import it.
- The help suggests `use std::convert::TryFrom;`, which works in every edition. The `::: …/core/src/convert/mod.rs:625:8` lines point at where `try_into` is declared, in the `core` source you just looked at.

Back to 2024, no `use` needed:

```console runnable
$ sed -i "s/^edition = \"2018\"/edition = \"2024\"/" Cargo.toml
$ cargo run -q
Err(TryFromIntError(PosOverflow)) Ok(200)
```

- `u8::try_from(300)` is `Err(TryFromIntError(PosOverflow))`: a `u8` holds 0 to 255, and `PosOverflow` says 300 is too large. `200_i64.try_into()` into a `u16` fits, so `Ok(200)`.
- Traits get a module of their own later in the course. For now, the rule from the help: a trait's methods can be called only where the trait is in scope, and the prelude puts the common ones in scope everywhere.

## A fallback, not part of the module

```console runnable
$ cat src/main.rs
fn main() {
    let names: self::Vec<&str> = vec!["crate"];
    println!("{names:?}");
}
$ cargo build -q
error[E0425]: cannot find type `Vec` in module `self`
 --> src/main.rs:2:22
  |
2 |     let names: self::Vec<&str> = vec!["crate"];
  |                      ^^^ not found in `self`
  |
help: consider importing this struct
  |
1 + use std::vec::Vec;
  |
help: if you import `Vec`, refer to it directly
  |
2 -     let names: self::Vec<&str> = vec!["crate"];
2 +     let names: Vec<&str> = vec!["crate"];
  |

For more information about this error, try `rustc --explain E0425`.
error: could not compile `names` (bin "names") due to 1 previous error
```

- [E0425](https://doc.rust-lang.org/error_codes/E0425.html): `cannot find type Vec in module self`. `Vec` works on its own, but not as `self::Vec`.
- The Reference: "These prelude names are not part of the module itself: they are implicitly queried during name resolution. For example, even though something like Box is in scope in every module, you cannot refer to it as self::Box because it is not a member of the current module."

So the compiler looks for a name among the module's own items and imports first, and turns to the preludes only when that fails. A module's own item with a prelude name wins:

```console runnable
$ cat src/main.rs
type Result<T> = std::result::Result<T, String>;

fn parse_port(text: &str) -> Result<u16> {
    text.parse().map_err(|e| format!("bad port {text:?}: {e}"))
}

fn main() {
    println!("{:?}", parse_port("8080"));
    println!("{:?}", parse_port("eighty"));
}
$ cargo run -q
Ok(8080)
Err("bad port \"eighty\": invalid digit found in string")
```

- `type Result<T> = std::result::Result<T, String>;` is a type alias: a new name for a type that already exists. It takes one parameter, so `Result<u16>` means `std::result::Result<u16, String>`.
- Inside this module, `Result` is the alias, and the prelude's two-parameter `Result` is still there by its full path, `std::result::Result`. The standard library does the same: `std::io::Result<T>` is `Result<T, std::io::Error>`, and `std::fmt::Result`, from the use lesson, is `Result<(), std::fmt::Error>`.
- `text.parse()` parses into a `u16`, the type the return type asks for, and `map_err` turns its error into a `String`. `{:?}` prints a `String` in quotes, with the quotes inside it escaped, hence `"bad port \"eighty\": …"`.

The attribute `#[no_implicit_prelude]` switches the preludes off for a module and the modules inside it:

```console runnable
$ cat src/main.rs
#[no_implicit_prelude]
mod bare {
    pub fn count() -> usize {
        let items: Vec<u8> = Vec::new();
        items.len()
    }
}

fn main() {
    println!("{}", bare::count());
}
$ cargo build -q
error[E0425]: cannot find type `Vec` in this scope
 --> src/main.rs:4:20
  |
4 |         let items: Vec<u8> = Vec::new();
  |                    ^^^ not found in this scope
  |
help: consider importing this struct
  |
3 +     use std::vec::Vec;
  |

error[E0433]: cannot find type `Vec` in this scope
 --> src/main.rs:4:30
  |
4 |         let items: Vec<u8> = Vec::new();
  |                              ^^^ use of undeclared type `Vec`
  |
help: consider importing this struct
  |
3 +     use std::vec::Vec;
  |

Some errors have detailed explanations: E0425, E0433.
For more information about an error, try `rustc --explain E0425`.
error: could not compile `names` (bin "names") due to 2 previous errors
```

- `Vec` is not found in `bare`, as a type (E0425) or as the start of the path `Vec::new` (E0433).
- `usize` raised no error. Built-in types come from the language prelude, which the attribute leaves alone. The Reference: "The language prelude includes names of types and attributes that are built-in to the language. The language prelude is always in scope." That is `bool`, `char`, `str` and the integer and floating-point types.

The full path doesn't help either, because the attribute also removes the extern prelude, where the name `std` comes from (more on it below):

```console runnable
$ cat src/main.rs
#[no_implicit_prelude]
mod bare {
    pub fn count() -> usize {
        let items: std::vec::Vec<u8> = std::vec::Vec::new();
        items.len()
    }
}

fn main() {
    println!("{}", bare::count());
}
$ cargo build -q
error[E0433]: cannot find module or crate `std` in this scope
 --> src/main.rs:4:20
  |
4 |         let items: std::vec::Vec<u8> = std::vec::Vec::new();
  |                    ^^^ use of unresolved module or unlinked crate `std`
  |
  = help: if you wanted to use a crate named `std`, use `cargo add std` to add it to your `Cargo.toml`
help: consider importing this module
  |
3 +     use std::vec;
  |
help: if you import `vec`, refer to it directly
  |
4 -         let items: std::vec::Vec<u8> = std::vec::Vec::new();
4 +         let items: vec::Vec<u8> = std::vec::Vec::new();
  |

error[E0433]: cannot find module or crate `std` in this scope
 --> src/main.rs:4:40
  |
4 |         let items: std::vec::Vec<u8> = std::vec::Vec::new();
  |                                        ^^^ use of unresolved module or unlinked crate `std`
  |
  = help: if you wanted to use a crate named `std`, use `cargo add std` to add it to your `Cargo.toml`
help: consider importing this struct
  |
3 +     use std::vec::Vec;
  |
help: if you import `Vec`, refer to it directly
  |
4 -         let items: std::vec::Vec<u8> = std::vec::Vec::new();
4 +         let items: std::vec::Vec<u8> = Vec::new();
  |

For more information about this error, try `rustc --explain E0433`.
error: could not compile `names` (bin "names") due to 2 previous errors
```

A path that starts with `::` names a crate directly, without the extern prelude:

```console runnable
$ cat src/main.rs
#[no_implicit_prelude]
mod bare {
    pub fn count() -> usize {
        let items: ::std::vec::Vec<u8> = ::std::vec::Vec::new();
        items.len()
    }
}

fn main() {
    println!("{}", bare::count());
}
$ cargo run -q
0
```

You will rarely write `#[no_implicit_prelude]`, but it shows the layers: the std prelude and the crate names are a fallback a module can switch off, and the built-in types are always there.

## Namespaces

A name can mean different things in different places. The Reference: "Names are segregated into separate namespaces based on the kind of entity the name refers to." Three matter here:

- the type namespace: modules, crates, structs, enums, traits, type aliases and the built-in types;
- the value namespace: functions, constants and statics, local variables, and the constructors of tuple structs and tuple variants;
- the macro namespace: `println!`, `vec!`, derive macros and the other macros.

A tuple struct's name is in two of them:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Meters(f64);

fn main() {
    let lengths: Vec<Meters> = [1.5, 2.0].into_iter().map(Meters).collect();
    let maybe: Vec<Option<i32>> = [1, 2].into_iter().map(Some).collect();
    let total: f64 = lengths.iter().map(|m| m.0).sum();
    println!("{lengths:?} {maybe:?} {total}");
}
$ cargo run -q
[Meters(1.5), Meters(2.0)] [Some(1), Some(2)] 3.5
```

- `struct Meters(f64);` puts `Meters` in the type namespace, as in `Vec<Meters>`, and in the value namespace as its constructor, a function that takes an `f64` and returns a `Meters`. `.map(Meters)` passes that function to `map`, which does what `.map(|value| Meters(value))` does, without the closure.
- `Some` is the constructor of a tuple variant, a function from `T` to `Option<T>`, so `.map(Some)` wraps each item. `total` reads the field with `m.0` and is `1.5 + 2.0`, `3.5`.

A module is in the type namespace and a function in the value namespace, so they can share a name:

```console runnable
$ cat src/main.rs
mod tax {
    pub fn rate() -> f64 {
        0.2
    }
}

fn tax(amount: f64) -> f64 {
    amount * tax::rate()
}

fn main() {
    println!("{}", tax(50.0));
}
$ cargo run -q
10
```

- `tax(50.0)` calls the function, and `tax::rate()` goes through the module. `50.0 * 0.2` is `10.0`, which `{}` prints as `10`.

Two items in the same namespace can't:

```console runnable
$ cat src/main.rs
struct Order;

enum Order {
    Open,
}

fn main() {}
$ cargo build -q
error[E0428]: the name `Order` is defined multiple times
 --> src/main.rs:3:1
  |
1 | struct Order;
  | ------------- previous definition of the type `Order` here
2 |
3 | enum Order {
  | ^^^^^^^^^^ `Order` redefined here
  |
  = note: `Order` must be defined only once in the type namespace of this module

For more information about this error, try `rustc --explain E0428`.
error: could not compile `names` (bin "names") due to 1 previous error
```

- [E0428](https://doc.rust-lang.org/error_codes/E0428.html), and the note says why: `Order must be defined only once in the type namespace of this module`. A struct and an enum are both types.

Local variables are in the value namespace too, with functions:

```console runnable
$ cat src/main.rs
fn total(prices: &[f64]) -> f64 {
    prices.iter().sum()
}

fn main() {
    let total = total(&[2.5, 4.0]);
    let again = total(&[1.0]);
    println!("{total} {again}");
}
$ cargo build -q
error[E0618]: expected function, found `f64`
 --> src/main.rs:7:17
  |
1 | fn total(prices: &[f64]) -> f64 {
  | ------------------------------- this function of the same name is available here, but it's shadowed by the local binding
...
6 |     let total = total(&[2.5, 4.0]);
  |         ----- `total` has type `f64`
7 |     let again = total(&[1.0]);
  |                 ^^^^^--------
  |                 |
  |                 call expression requires function

For more information about this error, try `rustc --explain E0618`.
error: could not compile `names` (bin "names") due to 1 previous error
```

- [E0618](https://doc.rust-lang.org/error_codes/E0618.html): `expected function, found f64`. In `let total = total(&[2.5, 4.0]);`, the right side still calls the function. From the next line on, the variable `total`, an `f64`, shadows the function for the rest of `main`, so `total(&[1.0])` tries to call a number.
- The labels say it: `this function of the same name is available here, but it's shadowed by the local binding`. Rename the variable, for example `let sum = total(&[2.5, 4.0]);`.

The macro namespace explains an error that looks wrong at first:

```console runnable
$ cat src/main.rs
struct Celsius(f64);

impl Debug for Celsius {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "{:.1} C", self.0)
    }
}

fn main() {
    println!("{:?}", Celsius(21.46));
}
$ cargo build -q
error[E0404]: cannot find trait `Debug` in this scope
 --> src/main.rs:3:6
  |
3 | impl Debug for Celsius {
  |      ^^^^^ not found in this scope
  |
  = note: a derive macro named `Debug` exists in another namespace
help: consider importing this trait instead
  |
1 + use std::fmt::Debug;
  |

For more information about this error, try `rustc --explain E0404`.
error: could not compile `names` (bin "names") due to 1 previous error
```

- [E0404](https://doc.rust-lang.org/error_codes/E0404.html): `cannot find trait Debug in this scope`, though `#[derive(Debug)]` works everywhere.
- The note: `a derive macro named Debug exists in another namespace`. The prelude imports the derive macro `Debug`, in the macro namespace, but not the trait `std::fmt::Debug`, in the type namespace. `impl Debug for` asks for a trait, and there is none by that name.
- `Hash` is the same: the prelude has its derive macro, not its trait. `Clone`, `Copy`, `PartialEq`, `Eq`, `PartialOrd`, `Ord` and `Default` are in the prelude in both namespaces, so `impl Clone for` works without a `use`.

## The extern prelude: crates by name

The binary calls the library by its crate name, with no `use` and no declaration:

```console runnable
$ cat src/lib.rs
pub fn greet() -> &'static str {
    "hello from the library"
}
$ cat src/main.rs
fn main() {
    println!("{}", names::greet());
}
$ cargo run -q
hello from the library
$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E -e "--(crate-name|crate-type|extern) [^ ]+" | tr -d "\140"
--crate-name names
--crate-type bin
--extern names=/home/learner/lab/names/target/debug/deps/libnames-d49c31d44f4911dc.rlib
```

- `cargo build -v` prints the commands Cargo runs, and the `grep -o` keeps three options of the one `rustc` command it runs, since only `src/main.rs` changed. You saw these lines in full for `word-count` in the first lesson of this module.
- `--crate-name names --crate-type bin` is the binary. `--extern names=…/libnames-d49c31d44f4911dc.rlib` hands `rustc` the compiled library as a crate named `names`. The hex in the file name is the hash Cargo uses to tell builds apart.
- The Reference: "External crates imported with extern crate in the root module or provided to the compiler (as with the --extern flag with rustc) are added to the extern prelude." So the package's own library, and later every dependency in `Cargo.toml`, is a name in every module of the crate. `core` and `std` are always in it.

`alloc` ships with the compiler, but Cargo doesn't pass it with `--extern`:

```console runnable
$ cat src/main.rs
use alloc::rc::Rc;

fn main() {
    let shared = Rc::new(5);
    println!("{}", Rc::strong_count(&shared));
}
$ cargo build -q
error[E0433]: cannot find module or crate `alloc` in this scope
 --> src/main.rs:1:5
  |
1 | use alloc::rc::Rc;
  |     ^^^^^ use of unresolved module or unlinked crate `alloc`
  |
  = help: add `extern crate alloc` to use the `alloc` crate

For more information about this error, try `rustc --explain E0433`.
error: could not compile `names` (bin "names") due to 1 previous error
```

The help says what to do. An `extern crate` declaration brings in a crate that isn't passed:

```console runnable
$ cat src/main.rs
extern crate alloc;

use alloc::rc::Rc;

fn main() {
    let shared = Rc::new(5);
    println!("{}", Rc::strong_count(&shared));
}
$ cargo run -q
1
```

- `extern crate alloc;` declares the dependency and binds the name `alloc`. The Reference: "if the extern crate appears in the crate root, then the crate name is also added to the extern prelude, making it automatically in scope in all modules."
- `alloc::rc::Rc` is the same type as `std::rc::Rc`, which `std` re-exports, and the program prints `1`, the number of `Rc` pointers to the 5. Code that has `std` writes `std::rc::Rc`; `alloc` is for crates without `std`, such as firmware.
- Before the 2018 edition, every dependency needed an `extern crate` line. The Edition Guide: "extern crate is no longer needed in 99% of circumstances." `extern crate std as ruststd;` is how you'd rename a crate with it.

## Where a path starts

The first segment of a path is looked up like any name: `crate`, `self` and `super` are keywords, and anything else is an item or import in scope, a crate in the extern prelude, or a prelude name. When an item and a crate share a name:

```console runnable
$ cat src/main.rs
mod names {
    pub fn greet() -> &'static str {
        "hello from the binary's module"
    }
}

fn main() {
    println!("{}", names::greet());
    println!("{}", ::names::greet());
}
$ cargo run -q
hello from the binary's module
hello from the library
```

- `names::greet()` found the binary's own module `names`, not the library. The Edition Guide: "If you have a local module or item with the same name as an external crate, a path beginning with that name will be taken to refer to the local module or item. To explicitly refer to the external crate, use the ::name form."
- `::names::greet()` reached the library. A leading `::`, since the 2018 edition, "unambiguously refers to an external crate".

So a path starts in one of four ways: `crate::` at the crate root, `self::` or `super::` at the current or parent module, `::name` at an external crate, or a bare name, looked up in scope with the preludes as the fallback.

## Check yourself

```quiz
id: prelude-contents
question: "In a 2024 crate with no `use` declarations, which name fails to resolve?"
options:
  - text: "`HashMap`"
    correct: true
  - text: "`Vec`"
    why: "`Vec` is in the prelude, from `std/src/prelude/v1.rs`."
  - text: "`TryFrom`"
    why: "`TryFrom` has been in the prelude since the 2021 edition."
explain: "The prelude is a short list of the most used names; `HashMap` needs `use std::collections::HashMap;`."
```

```quiz
id: edition-prelude
question: "A package with `edition = \"2018\"` calls `300_i64.try_into()` with no `use`. What happens?"
options:
  - text: "E0599: `try_into` is a method of `TryInto`, which isn't in the 2018 prelude"
    correct: true
  - text: "It compiles: the compiler is 1.99, so the newest prelude applies"
    why: "The crate's edition picks the prelude, not the compiler's version."
  - text: "E0433: the crate `std::convert` is missing"
    why: "`std` is always there; the trait just isn't in scope."
explain: "Change the edition to 2021 or later, or import the trait with `use std::convert::TryInto;`."
```

```quiz
id: namespaces
question: "Why does `[1, 2].into_iter().map(Some)` compile?"
options:
  - text: "`Some` is a variant constructor, a function in the value namespace"
    correct: true
  - text: "`map` has special support for `Option`"
    why: "`map` takes any function; `Some` happens to be one, from `T` to `Option<T>`."
  - text: "`Some` is a macro"
    why: "Macros are called with `!`; `Some` is a constructor."
explain: "A tuple struct or tuple variant's name is a type or variant and also a function, so it can be passed wherever a function can."
```

```quiz
id: debug-trait
question: "`impl Debug for Point { … }` fails with E0404 in a file with no `use`. Why?"
options:
  - text: "The prelude has the derive macro `Debug`, in the macro namespace, but not the trait"
    correct: true
  - text: "A type that implements `Debug` by hand must not derive it, and the compiler is warning about that"
    why: "Nothing derives `Debug` here; the trait itself is not in scope."
  - text: "Traits can only be implemented in the module that defines them"
    why: "You can implement a std trait for your own type; you only need its name in scope, or `std::fmt::Debug` in full."
explain: "Write `impl std::fmt::Debug for Point`, or `use std::fmt::Debug;` first."
```

```quiz
id: crate-path
question: "A binary of the package `names` has its own `mod names { pub fn greet() … }`. Which call reaches the library's `greet`?"
options:
  - text: "`::names::greet()`"
    correct: true
  - text: "`names::greet()`"
    why: "A local item with the same name as a crate wins; this calls the binary's own module."
  - text: "`crate::names::greet()`"
    why: "`crate::` is the binary's own crate root, so this is the local module too."
explain: "A path starting with `::` always names an external crate."
```

```quiz
id: prelude-names-are-not-members
question: "`let names: self::Vec<&str> = …` fails with E0425, cannot find type `Vec` in module `self`, though plain `Vec` works everywhere. Why?"
options:
  - text: "A prelude name is not a member of the module: it is queried during name resolution when the module's own items and imports do not have it, so it has no path through `self`"
    correct: true
  - text: "`self::` may only name functions, never types"
    correct: false
  - text: "`Vec` is a macro in the prelude, and `self::` does not reach the macro namespace"
    correct: false
  - text: "The prelude is a member of the crate root rather than of this module, so it is `crate::Vec`"
    correct: false
explain: "The order is what matters: own items and imports first, preludes only as a fallback. That is also why a module's own `Result` alias wins over the prelude's, with the standard library's still reachable by its full path."
```

```command
id: explain-e0404
question: Ask the compiler to explain E0404, the error for a name used as a trait that isn't one.
accept: [rustc --explain E0404]
pattern: '^rustc --explain E0404$'
placeholder: rustc …
```

## Practice

```task
id: use-the-newer-prelude
title: Use the newer prelude
goal: |
  `~/lab/crates/convert` fails with E0599: it calls `u8::try_from` and `.try_into()`, and its `Cargo.toml` says `edition = "2018"`. Fix it without adding any `use` declaration: move the package to the 2024 edition, so the prelude brings the traits in. Don't change `src/main.rs`.
hints:
  - "The note on the second error names the edition where `TryInto` joined the prelude."
  - "The edition is the `edition` field in the `[package]` section of `Cargo.toml`."
  - "Set it to `edition = \"2024\"`; the program then prints four lines."
folder: /home/learner/lab/crates/convert
setup: |
  @include shared/preludes.sh
checks:
  - name: cargo run says which sizes fit
    run: sy-run /home/learner/lab/crates/convert
    expect: |
      12 fits in a byte: 12
      300 does not fit in a byte
      -4 does not fit in a byte
      total 308 as u16: Ok(308)
  - name: the package is on the 2024 edition
    run: grep -c -E '^edition = "2024"' /home/learner/lab/crates/convert/Cargo.toml
    expect: "1"
  - name: src/main.rs has no use declarations
    run: grep -c -E '^\s*use ' /home/learner/lab/crates/convert/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/convert
    expect: ok
solution: |
  cd /home/learner/lab/crates/convert
  sed -i 's/^edition = "2018"/edition = "2024"/' Cargo.toml
  cargo build
```

```task
id: pass-the-constructor
title: Pass the constructor
goal: |
  `~/lab/crates/lengths` runs, but Clippy fails it with `clippy::redundant_closure`: two closures, `|value| Meters(value)` and `|m| Some(m)`, only call a constructor. Pass the constructors to `map` by name instead, since a tuple struct's name and a variant's name are functions in the value namespace. Keep `Meters` a tuple struct; the output must not change.
hints:
  - "`sy-lint` runs Clippy; its message for each closure says what to write instead."
  - "`.map(|value| Meters(value))` becomes `.map(Meters)`."
  - "`.map(|m| Some(m))` becomes `.map(Some)`."
folder: /home/learner/lab/crates/lengths
setup: |
  @include shared/preludes.sh
checks:
  - name: cargo run prints the total and the slots
    run: sy-run /home/learner/lab/crates/lengths
    expect: |
      total 7.5 m
      [Some(Meters(1.5)), None, Some(Meters(4.0))]
  - name: both constructors are passed by name
    run: grep -c -E 'map\((Meters|Some)\)' /home/learner/lab/crates/lengths/src/main.rs
    expect: "2"
  - name: Meters is still a tuple struct
    run: grep -c -E '^struct Meters\(f64\);' /home/learner/lab/crates/lengths/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/lengths
    expect: ok
solution: |
  cd /home/learner/lab/crates/lengths
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  struct Meters(f64);

  fn main() {
      let raw = [1.5, 2.0, 4.0];
      let lengths: Vec<Meters> = raw.into_iter().map(Meters).collect();
      let total: f64 = lengths.iter().map(|m| m.0).sum();
      println!("total {total} m");
      let mut slots: Vec<Option<Meters>> = lengths.into_iter().map(Some).collect();
      slots[1] = None;
      println!("{slots:?}");
  }
  RS
  cargo build
```

```task
id: implement-debug-by-hand
title: Implement Debug by hand
goal: |
  `~/lab/crates/thermo` implements `Debug` for `Celsius` by hand, to print one decimal and a `C`, and fails with E0404: the `Debug` in the prelude is the derive macro, not the trait. Make `impl … for Celsius` name the trait `std::fmt::Debug`, either through the `fmt` module the file already imports or with a `use`. Keep the hand-written impl; don't derive `Debug`. The program must print `[21.5 C, -3.0 C]`.
hints:
  - "The note on the error says a derive macro named `Debug` exists in another namespace."
  - "The file already has `use std::fmt;`, so the trait is `fmt::Debug`."
  - "`impl fmt::Debug for Celsius {`, and the rest stays as it is."
folder: /home/learner/lab/crates/thermo
setup: |
  @include shared/preludes.sh
checks:
  - name: cargo run prints the readings
    run: sy-run /home/learner/lab/crates/thermo
    expect: "[21.5 C, -3.0 C]"
  - name: Debug is implemented by hand
    run: grep -c -E '^impl .*Debug for Celsius' /home/learner/lab/crates/thermo/src/main.rs
    expect: "1"
  - name: nothing is derived
    run: grep -c derive /home/learner/lab/crates/thermo/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/thermo
    expect: ok
solution: |
  cd /home/learner/lab/crates/thermo
  sed -i 's/^impl Debug for Celsius/impl fmt::Debug for Celsius/' src/main.rs
  cargo build
```
