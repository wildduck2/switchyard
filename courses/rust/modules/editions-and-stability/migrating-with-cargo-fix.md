---
id: migrating-with-cargo-fix
title: "Migrating with cargo fix"
summary: "`cargo fix --edition` rewrites a crate's code so that it compiles in its edition and the next one, and leaves the edition itself to you. This lesson moves a Rust 2018 library in git to 2021 and then to 2024, reads each diff, and finishes by hand what `cargo fix` can't do: code behind features, a `static mut`, doctests, a macro it never saw expanded, and the formatting."
minutes: 50
objectives:
  - "Run `cargo fix --edition` on a committed crate, and change the edition in `Cargo.toml` after it"
  - "Read the diff, and say what each fix keeps from the old edition"
  - "Migrate code behind Cargo features with `--all-features`"
  - "Fix by hand what `cargo fix` leaves: references to `static mut`, doctests, and macros never expanded in their crate"
  - "Move a crate one edition at a time, with a commit for each, and its formatting last"
sources:
  - title: "The Rust Edition Guide: Transitioning an existing project to a new edition"
    url: https://doc.rust-lang.org/edition-guide/editions/transitioning-an-existing-project-to-a-new-edition.html
  - title: "The Rust Edition Guide: Advanced migration strategies"
    url: https://doc.rust-lang.org/edition-guide/editions/advanced-migrations.html
  - title: "The Cargo Book: cargo fix"
    url: https://doc.rust-lang.org/cargo/commands/cargo-fix.html
  - title: "The Rust Edition Guide: if let temporary scope"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-if-let-scope.html
  - title: "The Rust Edition Guide: Cargo: Table and key name consistency"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/cargo-table-key-names.html
resources:
  - title: "The rustc book: Lint Groups"
    url: https://doc.rust-lang.org/rustc/lints/groups.html
    kind: reference
    note: "Each edition's compatibility group, and the lints in it, which `cargo fix --edition` turns on."
  - title: "The rustdoc book: Documentation tests"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html
    kind: reference
    note: "The attributes a doctest can take, `edition2021` among them."
  - title: "The Rust Standard Library: std::env::set_var"
    url: https://doc.rust-lang.org/std/env/fn.set_var.html
    kind: reference
    note: "The safety section that `cargo fix`'s `FIXME` asks you to check against."
---
## Five steps

The last two lessons changed editions by hand, one program at a time. A real crate has hundreds of lines, and most of what an edition changes, rustc can already find, and fix. The guide's steps for a crate:

1. `cargo update`, so dependencies are at their newest versions, some of which may have fixed their own edition problems.
2. `cargo fix --edition`, which changes the code.
3. Set the next edition in `Cargo.toml`, by hand.
4. `cargo build` and `cargo test`, and fix what's left.
5. `cargo fmt`, for the new edition's style.

`~/lab/stock` is a library with no dependencies, so step 1 has nothing to do. The rest of this lesson is steps 2 to 5, twice: from 2018 to 2021, and from 2021 to 2024.

## A crate in Rust 2018

```console runnable
$ cargo new -q --lib --edition 2018 stock && cd stock && cat Cargo.toml
[package]
name = "stock"
version = "0.1.0"
edition = "2018"

[dependencies]
$ cat src/lib.rs
//! Parts in stock, written for Rust 2018.

use std::cell::RefCell;
use std::fmt::Display;

/// A label for each item, in brackets.
pub fn labels(items: &[&Display]) -> Vec<String> {
    items.iter().map(|i| format!("[{}]", i)).collect()
}

/// How big a box count parts need.
pub fn size(count: u32) -> &'static str {
    match count {
        0...9 => "small",
        10...99 => "medium",
        _ => "large",
    }
}

/// Each count, doubled.
pub fn doubled(counts: [u32; 3]) -> Vec<u32> {
    counts.into_iter().map(|c| c * 2).collect()
}

/// Stops with msg.
pub fn fail(msg: &'static str) -> ! {
    panic!(msg)
}

extern "C" {
    fn abs(x: i32) -> i32;
}

/// How far count is from target.
pub fn distance(count: i32, target: i32) -> i32 {
    unsafe { abs(count - target) }
}

/// The library's version, for C.
#[no_mangle]
pub extern "C" fn stock_version() -> u32 {
    3
}

/// Sets STOCK_MODE for the programs this one starts.
pub fn set_mode(mode: &str) {
    std::env::set_var("STOCK_MODE", mode);
}

/// A count from seed that looks random, for tests.
///
/// ```
/// assert!(stock::gen(7) < 100);
/// ```
pub fn gen(seed: u32) -> u32 {
    seed.wrapping_mul(2654435761) % 100
}

/// The cached count, or 1, which it caches.
pub fn cached(cache: &RefCell<Option<u32>>) -> u32 {
    if let Some(n) = *cache.borrow() {
        n
    } else {
        *cache.borrow_mut() = Some(1);
        1
    }
}

static mut LOOKUPS: u32 = 0;

/// How many lookups there have been, this one included.
pub fn lookups() -> &'static u32 {
    unsafe {
        LOOKUPS += 1;
        &LOOKUPS
    }
}

/// Clears STOCK_MODE, for the programs this one starts.
#[cfg(feature = "extra")]
pub fn clear_mode() {
    std::env::remove_var("STOCK_MODE");
}

/// A count that looks random, from gen, for a crate that has none.
///
/// ```
/// assert!(stock::sample!(7) < 100);
/// ```
#[macro_export]
macro_rules! sample {
    ($seed:expr) => {
        $crate::gen($seed)
    };
}

/// Exports a function for C, named `$name`, that returns `$value`.
///
/// ```
/// stock::export!(stock_answer, 42);
/// assert_eq!(stock_answer(), 42);
/// ```
#[macro_export]
macro_rules! export {
    ($name:ident, $value:expr) => {
        #[no_mangle]
        pub extern "C" fn $name() -> u32 {
            $value
        }
    };
}
$ cat Cargo.toml
[package]
name = "stock"
version = "0.1.0"
edition = "2018"

[features]
extra = []

[dev_dependencies]
$ cargo build 2>&1 | grep -E '^(warning|error)' | sort | uniq -c
      1 warning: Cargo.toml: `dev_dependencies` is deprecated in favor of `dev-dependencies` and will not work in the 2024 edition
      2 warning: `...` range patterns are deprecated
      1 warning: `stock` (lib) generated 6 warnings (run `cargo fix --lib -p stock` to apply 5 suggestions)
      1 warning: `stock` (manifest) generated 1 warning
      1 warning: creating a shared reference to mutable static
      1 warning: panic message is not a string literal
      1 warning: this method call resolves to `<&[T; N] as IntoIterator>::into_iter` (due to backwards compatibility), but will resolve to `<[T; N] as IntoIterator>::into_iter` in Rust 2021
      1 warning: trait objects without an explicit `dyn` are deprecated
$ cargo test -q --all-features 2>&1 | grep -E '^(running|test result)'
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 3 tests
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.15s
$ git status --short && git log --oneline
d4a7d1e stock, in Rust 2018
```

- `cargo new --edition 2018` writes an `edition = "2018"` package. Its library has a function for most of the last two lessons' changes, a `[features]` table with a feature, `extra`, that turns on `clear_mode`, and a `[dev_dependencies]` table with the old spelling.
- In 2018, `cargo build` gives 6 warnings for the library, and one for the manifest. Each is a change on its way: `dyn`, `...` ranges, `into_iter` on an array, `panic!` with a non-literal message, a reference to a `static mut`, and `dev_dependencies`.
- `run cargo fix --lib -p stock to apply 5 suggestions`: `cargo fix` without `--edition` applies the fixes for the current edition's warnings, and 5 of the 6 have one it can apply.
- `cargo test --all-features` runs the unit tests, none, and the doctests: 3 passed, one each for `gen`, `sample!` and `export!`.
- The crate is in git, in one commit, and `git status --short` prints nothing: no changes since.

## A clean working tree first

```console runnable
$ cargo fix --edition
error: the working directory of this package has uncommitted changes, and `cargo fix` can potentially perform destructive changes; if you'd like to suppress this error pass `--allow-dirty`, or commit the changes to these files:

  * src/lib.rs (dirty)
```

- A comment added to `src/lib.rs`, and not committed, and `cargo fix` refuses: it `can potentially perform destructive changes`. It edits files in place, so it wants them committed, where `git diff` shows what it did and `git checkout` undoes it.
- `--allow-dirty` would run it anyway, and `--allow-no-vcs` in a folder with no git at all. The comment is removed with `git checkout`, and the tree is clean again.

## To 2021

```console runnable
$ cargo fix --edition
   Migrating Cargo.toml from 2018 edition to 2021
warning: Cargo.toml: `dev_dependencies` is deprecated in favor of `dev-dependencies` and will not work in the 2024 edition
(in the `stock` package)
warning: `stock` (manifest) generated 1 warning
    Checking stock v0.1.0 (/home/learner/lab/stock)
   Migrating src/lib.rs from 2018 edition to 2021
       Fixed src/lib.rs (5 fixes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
$ git diff --stat && grep edition Cargo.toml
 src/lib.rs | 10 +++++-----
 1 file changed, 5 insertions(+), 5 deletions(-)
edition = "2018"
$ git diff
diff --git a/src/lib.rs b/src/lib.rs
index b4dd10a..6e97016 100644
--- a/src/lib.rs
+++ b/src/lib.rs
@@ -4,27 +4,27 @@ use std::cell::RefCell;
 use std::fmt::Display;
 
 /// A label for each item, in brackets.
-pub fn labels(items: &[&Display]) -> Vec<String> {
+pub fn labels(items: &[&dyn Display]) -> Vec<String> {
     items.iter().map(|i| format!("[{}]", i)).collect()
 }
 
 /// How big a box count parts need.
 pub fn size(count: u32) -> &'static str {
     match count {
-        0...9 => "small",
-        10...99 => "medium",
+        0..=9 => "small",
+        10..=99 => "medium",
         _ => "large",
     }
 }
 
 /// Each count, doubled.
 pub fn doubled(counts: [u32; 3]) -> Vec<u32> {
-    counts.into_iter().map(|c| c * 2).collect()
+    counts.iter().map(|c| c * 2).collect()
 }
 
 /// Stops with msg.
 pub fn fail(msg: &'static str) -> ! {
-    panic!(msg)
+    panic!("{}", msg)
 }
 
 extern "C" {
$ git diff Cargo.toml && cargo build 2>&1 | grep -E '^(warning|error)' | sort | uniq -c
diff --git a/Cargo.toml b/Cargo.toml
index f962308..3760171 100644
--- a/Cargo.toml
+++ b/Cargo.toml
@@ -1,7 +1,7 @@
 [package]
 name = "stock"
 version = "0.1.0"
-edition = "2018"
+edition = "2021"
 
 [features]
 extra = []
      1 warning: Cargo.toml: `dev_dependencies` is deprecated in favor of `dev-dependencies` and will not work in the 2024 edition
      1 warning: `stock` (lib) generated 1 warning
      1 warning: `stock` (manifest) generated 1 warning
      1 warning: creating a shared reference to mutable static
```

- `Migrating Cargo.toml from 2018 edition to 2021`: nothing in the manifest needed changing for 2021. `Migrating src/lib.rs from 2018 edition to 2021` and `Fixed src/lib.rs (5 fixes)`.
- `git diff --stat` has `src/lib.rs` and no `Cargo.toml`, which still says `2018`. The Cargo book on `--edition`: "This will not update the edition in the Cargo.toml manifest, which must be updated manually after cargo fix --edition has finished."
- What `cargo fix` does, from the guide: it runs `cargo check` "with special lints enabled which will detect code that may not compile in the next edition", the `rust_2021_compatibility` group, and applies their suggestions, which make the code "compatible on both the current and the next edition". Then it checks again, and backs a fix out if it broke the build.
- The five fixes: `&dyn Display`; `0..=9` and `10..=99`; `counts.iter()` for `counts.into_iter()`, which keeps the 2018 meaning, items of type `&u32`, where `c * 2` still works; and `panic!("{}", msg)`.
- Then the edition, by hand: `sed` changes the line, and `git diff Cargo.toml` shows it. The build, in 2021, has two warnings left: `dev_dependencies`, and the `static mut` reference, which aren't 2021 changes. The two files are committed, `stock, in Rust 2021`, before the next step.

## To 2024

```console runnable
$ cargo fix --edition
   Migrating Cargo.toml from 2021 edition to 2024
       Fixed Cargo.toml (1 fix)
    Checking stock v0.1.0 (/home/learner/lab/stock)
   Migrating src/lib.rs from 2021 edition to 2024
       Fixed src/lib.rs (8 fixes)
warning: creating a shared reference to mutable static
  --> src/lib.rs:76:9
   |
76 |         &LOOKUPS
   |         ^^^^^^^^ shared reference to mutable static
   |
   = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
   = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
   = note: `--force-warn static-mut-refs` implied by `--force-warn rust-2024-compatibility`
help: use `&raw const` instead to create a raw pointer
   |
76 |         &raw const LOOKUPS
   |          +++++++++

warning: `stock` (lib) generated 1 warning
warning: `stock` (lib test) generated 1 warning (1 duplicate)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ git diff
diff --git a/Cargo.toml b/Cargo.toml
index 3760171..e2520b4 100644
--- a/Cargo.toml
+++ b/Cargo.toml
@@ -6,4 +6,4 @@ edition = "2021"
 [features]
 extra = []
 
-[dev_dependencies]
+[dev-dependencies]
diff --git a/src/lib.rs b/src/lib.rs
index 6e97016..5164849 100644
--- a/src/lib.rs
+++ b/src/lib.rs
@@ -27,7 +27,7 @@ pub fn fail(msg: &'static str) -> ! {
     panic!("{}", msg)
 }
 
-extern "C" {
+unsafe extern "C" {
     fn abs(x: i32) -> i32;
 }
 
@@ -37,14 +37,15 @@ pub fn distance(count: i32, target: i32) -> i32 {
 }
 
 /// The library's version, for C.
-#[no_mangle]
+#[unsafe(no_mangle)]
 pub extern "C" fn stock_version() -> u32 {
     3
 }
 
 /// Sets STOCK_MODE for the programs this one starts.
 pub fn set_mode(mode: &str) {
-    std::env::set_var("STOCK_MODE", mode);
+    // FIXME: Audit that the environment access only happens in single-threaded code.
+    unsafe { std::env::set_var("STOCK_MODE", mode) };
 }
 
 /// A count from seed that looks random, for tests.
@@ -52,18 +53,18 @@ pub fn set_mode(mode: &str) {
 /// ```
 /// assert!(stock::gen(7) < 100);
 /// ```
-pub fn gen(seed: u32) -> u32 {
+pub fn r#gen(seed: u32) -> u32 {
     seed.wrapping_mul(2654435761) % 100
 }
 
 /// The cached count, or 1, which it caches.
 pub fn cached(cache: &RefCell<Option<u32>>) -> u32 {
-    if let Some(n) = *cache.borrow() {
+    match *cache.borrow() { Some(n) => {
         n
-    } else {
+    } _ => {
         *cache.borrow_mut() = Some(1);
         1
-    }
+    }}
 }
 
 static mut LOOKUPS: u32 = 0;
@@ -89,8 +90,8 @@ pub fn clear_mode() {
 /// ```
 #[macro_export]
 macro_rules! sample {
-    ($seed:expr) => {
-        $crate::gen($seed)
+    ($seed:expr_2021) => {
+        $crate::r#gen($seed)
     };
 }
 
@@ -102,7 +103,7 @@ macro_rules! sample {
 /// ```
 #[macro_export]
 macro_rules! export {
-    ($name:ident, $value:expr) => {
+    ($name:ident, $value:expr_2021) => {
         #[no_mangle]
         pub extern "C" fn $name() -> u32 {
             $value
```

- This time `Fixed Cargo.toml (1 fix)`: `[dev_dependencies]` became `[dev-dependencies]`. And `Fixed src/lib.rs (8 fixes)`.
- One warning is left, the `static mut` reference, with a new note: `--force-warn static-mut-refs implied by --force-warn rust-2024-compatibility`. `cargo fix` turns on the `rust_2024_compatibility` group with `--force-warn`, which nothing in the code can turn off.
- Its `help` has a suggestion, `&raw const LOOKUPS`, which `cargo fix` didn't apply. It only applies the suggestions rustc marks as safe to apply, and this one isn't: `&raw const LOOKUPS` is a `*const u32`, and `lookups` returns a `&'static u32`.

The 8 fixes:

- `unsafe extern "C"`, `#[unsafe(no_mangle)]`, and an `unsafe` block around `set_var`, with a comment: `FIXME: Audit that the environment access only happens in single-threaded code.` `cargo fix` can add the `unsafe`, but not the reason it's sound. That part is yours: check the callers, and write the `SAFETY` comment, or change the design.
- `pub fn r#gen`, the definition. The doctest above it, `stock::gen(7)`, is unchanged.
- `cached`'s `if let … else` became a `match`, oddly formatted. The lint `if_let_rescope` keeps 2021's drop order: in a `match`, the `Ref` from `cache.borrow()` lives to the end of the whole `match`, as it did in 2021's `if let`.
- In `sample!`, `$seed:expr` became `$seed:expr_2021`, and `$crate::gen` became `$crate::r#gen`. In `export!`, `$value:expr` became `$value:expr_2021`. The macros' `gen` and fragments were fixed even though `stock` never calls either macro: those lints read the tokens of a macro's definition.

The `cached` fix is worth a second look. It keeps 2021's meaning exactly, and 2021's meaning was a bug: with an empty cache, the `else` branch calls `borrow_mut` while the `Ref` is alive, and panics, like `iflet.rs` in the last lesson. 2024's `if let` would have fixed it. `cargo fix` keeps what code did, not what it was meant to do, so the diff is for reading: here, the right change is to put the `if let` back.

## What's left

```console runnable
$ sed -i 's/^edition = "2021"$/edition = "2024"/' Cargo.toml && grep edition Cargo.toml && cargo build
edition = "2024"
   Compiling stock v0.1.0 (/home/learner/lab/stock)
error: creating a shared reference to mutable static
  --> src/lib.rs:76:9
   |
76 |         &LOOKUPS
   |         ^^^^^^^^ shared reference to mutable static
   |
   = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
   = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
   = note: `#[deny(static_mut_refs)]` (part of `#[deny(rust_2024_compatibility)]`) on by default
help: use `&raw const` instead to create a raw pointer
   |
76 |         &raw const LOOKUPS
   |          +++++++++

error: could not compile `stock` (lib) due to 1 previous error
$ cargo build --features extra
   Compiling stock v0.1.0 (/home/learner/lab/stock)
error[E0133]: call to unsafe function `remove_var` is unsafe and requires unsafe block
  --> src/lib.rs:83:5
   |
83 |     std::env::remove_var("STOCK_MODE");
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ call to unsafe function
   |
   = note: consult the function's documentation for information on how to avoid undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `stock` (lib) due to 1 previous error
```

- With `edition = "2024"`, `cargo build` fails: the `static mut` reference is now an error, `deny(static_mut_refs)`.
- `cargo build --features extra` fails earlier, with `E0133`: `call to unsafe function remove_var`. `clear_mode` is behind `#[cfg(feature = "extra")]`, and `cargo fix` built the crate with its default features, so it never compiled `clear_mode`, and never fixed it. rustc stopped at this error, before it got to the `&LOOKUPS` lint.

## Every feature: `--all-features`

```console runnable
$ git status --short && grep edition Cargo.toml
edition = "2021"
$ cargo fix --edition --all-features
   Migrating Cargo.toml from 2021 edition to 2024
       Fixed Cargo.toml (1 fix)
    Checking stock v0.1.0 (/home/learner/lab/stock)
   Migrating src/lib.rs from 2021 edition to 2024
       Fixed src/lib.rs (9 fixes)
warning: creating a shared reference to mutable static
  --> src/lib.rs:76:9
   |
76 |         &LOOKUPS
   |         ^^^^^^^^ shared reference to mutable static
   |
   = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
   = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
   = note: `--force-warn static-mut-refs` implied by `--force-warn rust-2024-compatibility`
help: use `&raw const` instead to create a raw pointer
   |
76 |         &raw const LOOKUPS
   |          +++++++++

warning: `stock` (lib) generated 1 warning
warning: `stock` (lib test) generated 1 warning (1 duplicate)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ git diff --stat && git diff -U1 | grep -B3 -A4 'remove_var'
 Cargo.toml |  2 +-
 src/lib.rs | 24 +++++++++++++-----------
 2 files changed, 14 insertions(+), 12 deletions(-)
 }
@@ -81,3 +82,4 @@ pub fn lookups() -> &'static u32 {
 pub fn clear_mode() {
-    std::env::remove_var("STOCK_MODE");
+    // FIXME: Audit that the environment access only happens in single-threaded code.
+    unsafe { std::env::remove_var("STOCK_MODE") };
 }
@@ -91,4 +93,4 @@ pub fn clear_mode() {
 macro_rules! sample {
-    ($seed:expr) => {
$ sed -i 's/^edition = "2021"$/edition = "2024"/' Cargo.toml && grep edition Cargo.toml
edition = "2024"
```

- `git checkout .` puts back the 2021 commit, edition and all, and `git status --short` is empty.
- `cargo fix --edition --all-features` builds with every feature on, and makes `9 fixes`. The ninth is `clear_mode`'s `remove_var`, wrapped in `unsafe`, with the same `FIXME`.
- The Cargo book: "cargo fix cannot update code for inactive features or cfg expressions." Code behind `#[cfg(target_os = "…")]` is the same: a `--target` for each platform the crate supports, one run each. A crate with features that can't be on together takes a run per set, with `--features`.
- `sed` sets `edition = "2024"` again.

## By hand: the `static mut`

```console runnable
$ git diff -U1 | sed -n '/LOOKUPS/,/^@@/p' | head -30
-static mut LOOKUPS: u32 = 0;
+static LOOKUPS: AtomicU32 = AtomicU32::new(0);
 
 /// How many lookups there have been, this one included.
-pub fn lookups() -> &'static u32 {
-    unsafe {
-        LOOKUPS += 1;
-        &LOOKUPS
-    }
+pub fn lookups() -> u32 {
+    LOOKUPS.fetch_add(1, Ordering::Relaxed) + 1
 }
@@ -81,3 +80,4 @@ pub fn lookups() -> &'static u32 {
$ cargo build --all-features
   Compiling stock v0.1.0 (/home/learner/lab/stock)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
```

- A reference to a `static mut` has no automatic fix, because there's no safe reference to give back. `LOOKUPS` becomes an `AtomicU32`, a plain `static` with interior mutability, and `lookups` returns the count by value: `fetch_add(1, Ordering::Relaxed)` adds one, and returns what was there before, so `+ 1` counts this lookup. `Relaxed` is enough for a counter that orders nothing else.
- The return type changed from `&'static u32` to `u32`, which breaks a caller that used the reference. An edition change can force a change to a library's API, and then the library's version has to say so.
- `cargo build --all-features` builds.

## By hand: doctests and macros

```console runnable
$ cargo test -q --all-features 2>&1 | grep -v -E '^\s*$'
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 3 tests
src/lib.rs - r#gen (line 54) --- FAILED
src/lib.rs - export (line 99) --- FAILED
.
failures:
---- src/lib.rs - r#gen (line 54) stdout ----
error: expected identifier, found reserved keyword `gen`
  --> src/lib.rs:56:16
   |
56 | assert!(stock::gen(7) < 100);
   |                ^^^ expected identifier, found reserved keyword
   |
help: escape `gen` to use it as an identifier
   |
56 | assert!(stock::r#gen(7) < 100);
   |                ++
error: aborting due to 1 previous error
Couldn't compile the test.
---- src/lib.rs - export (line 99) stdout ----
error: unsafe attribute used without unsafe
   --> src/lib.rs:101:1
    |
101 | stock::export!(stock_answer, 42);
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ usage of unsafe attribute
    |
    = note: this error originates in the macro `stock::export` (in Nightly builds, run with -Z macro-backtrace for more info)
help: wrap the attribute in `unsafe(...)`
    |
106 |         #[unsafe(no_mangle)]
    |           +++++++         +
error: aborting due to 1 previous error
Couldn't compile the test.
failures:
    src/lib.rs - export (line 99)
    src/lib.rs - r#gen (line 54)
test result: FAILED. 1 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.08s
all doctests ran in 0.09s; merged doctests compilation took 0.01s
error: doctest failed, to rerun pass `--doc`
$ grep -n -E 'stock::r#gen|no_mangle' src/lib.rs && cargo test -q --all-features 2>&1 | grep -v -E '^\s*$'
41:#[unsafe(no_mangle)]
55:/// assert!(stock::r#gen(7) < 100);
106:        #[unsafe(no_mangle)]
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.13s; merged doctests compilation took 0.13s
```

- Two doctests fail. The first, `src/lib.rs - r#gen (line 54)`, is `stock::gen(7)`, which no longer parses in 2024. The guide: "At this time, cargo fix is not able to update documentation tests."
- The second, `src/lib.rs - export (line 99)`, is the doctest that calls `export!`: `unsafe attribute used without unsafe`, and `this error originates in the macro stock::export`. `stock` never calls `export!`, so `cargo fix` never saw the code it expands to, and an attribute is only checked once it's expanded.
- And the macro is `stock`'s, so its tokens are 2024 tokens now, wherever it's called. The guide: "Macros use a system called “edition hygiene” where the tokens within a macro are marked with which edition they come from." So `export!` expands to 2024 code wherever it's called, from a crate in any edition.
- `sed` makes the doctest `stock::r#gen(7)`, and the macro's attribute `#[unsafe(no_mangle)]`, as the `help` shows, and the 3 doctests pass, merged into one program, as 2024 does.
- A doctest can also keep an older edition with a tag on its fence, like `edition2021`, which rustdoc compiles as Rust 2021, and on its own, not merged. The guide calls that for "rare cases": a doctest is an example for the crate's users, who'll write the new edition.

## Last: the formatting

```console runnable
$ cargo fmt --check
Diff in /home/learner/lab/stock/src/lib.rs:60:
 
 /// The cached count, or 1, which it caches.
 pub fn cached(cache: &RefCell<Option<u32>>) -> u32 {
-    match *cache.borrow() { Some(n) => {
-        n
-    } _ => {
-        *cache.borrow_mut() = Some(1);
-        1
-    }}
+    match *cache.borrow() {
+        Some(n) => n,
+        _ => {
+            *cache.borrow_mut() = Some(1);
+            1
+        }
+    }
 }
 
 static LOOKUPS: AtomicU32 = AtomicU32::new(0);
$ cargo fmt && git diff --stat
 Cargo.toml |  4 ++--
 src/lib.rs | 43 ++++++++++++++++++++++---------------------
 2 files changed, 24 insertions(+), 23 deletions(-)
```

- `cargo fmt --check` prints what `cargo fmt` would change, and changes nothing. There's one diff: the `match` that `cargo fix` wrote in one line, formatted the 2024 way. `cargo fix` doesn't format its fixes.
- `cargo fmt` formats the crate in the style edition of its edition, 2024 now. The guide suggests a commit of its own for this step: "It can be useful to put formatting changes in a separate commit, because then you can see which changes are just formatting versus other code changes, and also possibly ignore the formatting changes in git blame."

## Idioms, and other options

`cargo fix --edition-idioms` applies a third kind of fix, the edition's *idiom lints*, which update code that compiles to the way the edition prefers it written. 2018 has two, `unused-extern-crates` and `explicit-outlives-requirements`, and the guide warns that they "may make incorrect suggestions which may fail to compile". "Edition 2021 does not have any idiom lints."

Two more options, from the guide's advanced chapter. `--broken-code` keeps a fix that broke the build, instead of backing it out, so it can be finished by hand. And a single lint can be applied on its own, with `#![warn(lint_name)]` at the crate root and a plain `cargo fix`, to move a large crate one kind of change at a time.

## Check yourself

```quiz
id: edition-key
question: "`cargo fix --edition` on a Rust 2021 package finishes with `Fixed src/lib.rs (4 fixes)`. What edition does `Cargo.toml` say now?"
options:
  - text: "Still 2021: the edition is yours to change, after the fixes"
    correct: true
  - text: "2024: migrating the package includes the manifest"
    why: "\"This will not update the edition in the Cargo.toml manifest, which must be updated manually after cargo fix --edition has finished.\""
  - text: "None: Cargo removes the key until the build passes"
    why: "Cargo leaves the key alone. The fixed code compiles as 2021 and as 2024, so the package still builds."
explain: "For 2024, `cargo fix --edition` did change the manifest's old key names, like `dev_dependencies`, but not `edition`."
```

```quiz
id: dirty-tree
question: "`cargo fix --edition` says `the working directory of this package has uncommitted changes`. Why does it refuse?"
options:
  - text: "It edits files in place, and wants them committed first, so the diff shows its changes and they can be undone"
    correct: true
  - text: "It needs git to know which edition the files were written for"
    why: "The edition comes from `Cargo.toml`. git is only there to keep a copy of the files before the fixes."
  - text: "Uncommitted files can't be compiled"
    why: "Cargo compiles what's on disk, committed or not. `--allow-dirty` would go ahead."
explain: "\"`cargo fix` can potentially perform destructive changes\". Commit, run it, and read `git diff`."
```

```quiz
id: array-fix
question: "Moving to 2021, `cargo fix` rewrote `counts.into_iter().map(|c| c * 2)`, on a `[u32; 3]`, as `counts.iter().map(|c| c * 2)`. Why `.iter()`?"
options:
  - text: "It keeps the 2018 meaning: items of type `&u32`, in both editions"
    correct: true
  - text: "`into_iter` doesn't exist for arrays in 2021"
    why: "It does, and in 2021 it yields the array's values. That's the change, and why `cargo fix` avoids it here."
  - text: "`.iter()` is faster than `into_iter`"
    why: "Speed has nothing to do with it. The fix has to compile, and mean the same, in 2018 and 2021."
explain: "Each fix makes the code mean in the next edition what it meant in the current one. Using the new meaning, `counts.into_iter()` or `for c in counts`, is a change you make after."
```

```quiz
id: all-features
question: "After `cargo fix --edition` and `edition = \"2024\"`, `cargo build` works, and `cargo build --features extra` fails in a function behind `#[cfg(feature = \"extra\")]`. What would have fixed it?"
options:
  - text: "`cargo fix --edition --all-features`, so the gated code is compiled, and fixed"
    correct: true
  - text: "Running `cargo fix --edition` a second time"
    why: "A second run checks the same configuration, with the same features off. The gated code is never compiled, so it's never fixed."
  - text: "Nothing: `cargo fix` can't fix code behind a `cfg`"
    why: "It can, once the code is compiled: \"cargo fix cannot update code for inactive features or cfg expressions.\""
explain: "Platform-specific code is the same, with `--target` for each platform the crate supports."
```

```quiz
id: doctests
question: "After a move to 2024, `cargo test` fails in a doctest: `assert!(stock::gen(7) < 100);`. `cargo fix` changed the function to `pub fn r#gen`. Why not the doctest?"
options:
  - text: "`cargo fix` doesn't update documentation tests"
    correct: true
  - text: "Doctests are always compiled as Rust 2015"
    why: "They're compiled in the crate's edition, 2024 here, which is why `gen` fails to parse."
  - text: "The doctest calls the function from outside the crate, which `cargo fix` can't change"
    why: "A test in `tests/` calls it from outside too, and `cargo fix` does fix those: `--all-targets` is its default."
explain: "\"At this time, cargo fix is not able to update documentation tests.\" `stock::r#gen(7)` fixes it."
```

```quiz
id: macro-hygiene
question: "A crate's `export!` macro puts `#[no_mangle]` on the function it makes. The crate never calls `export!`. After the move to 2024, what happens when another crate calls it?"
options:
  - text: "`unsafe attribute used without unsafe`: the macro's tokens are 2024 tokens now, and `cargo fix` never saw them expanded"
    correct: true
  - text: "It works, if the calling crate is still in 2021"
    why: "Edition hygiene: the tokens keep the edition of the crate that defined them, not the one that calls the macro."
  - text: "`cargo fix` added `unsafe(…)` in the macro, as it did for the `#[no_mangle]` outside it"
    why: "It only fixes the code it compiles. A macro nobody calls expands to nothing, so its attribute was never checked."
explain: "The doctest found it. The guide's advice: tests that call each macro, ideally from crates of several editions."
```

```quiz
id: rescope
question: "`cargo fix` turned `if let Some(n) = *cache.borrow() { … } else { … }` into a `match`. In 2024, how does the `match` behave?"
options:
  - text: "Like the 2021 `if let`: the `Ref` lives to the end of the `match`, `else` branch included"
    correct: true
  - text: "Like the 2024 `if let`: the `Ref` is dropped before the second branch"
    why: "That's what `if let` does in 2024. A `match` keeps its scrutinee's temporaries to its end, in every edition, which is why the lint uses one."
  - text: "It doesn't compile in 2024"
    why: "It does: the fix compiles in both editions, and keeps the old drop order."
explain: "Here the old order was a bug, a `borrow_mut` that panics, and 2024's `if let` is the fix. Reading the diff is how you'd find that."
```

```quiz
id: static-mut-fix
question: "`cargo fix --edition` left a warning on `&LOOKUPS`, a reference to a `static mut`, with a `help` that suggests `&raw const LOOKUPS`. Why didn't it apply it?"
options:
  - text: "It only applies suggestions rustc marks as safe to apply, and this one changes the type, from a reference to a raw pointer"
    correct: true
  - text: "`&raw const` only exists in nightly"
    why: "It's stable, in every edition, since Rust 1.82."
  - text: "It only applies fixes to warnings, and this one was an error"
    why: "In 2021, where `cargo fix` runs, it's a warning. It becomes an error in 2024."
explain: "There's no automatic fix: a `static mut` needs a plain `static` with interior mutability, like an atomic, or raw pointers and `unsafe` code written by hand."
```

```command
id: fix-all-features
question: "In `~/lab/stock`, a committed Rust 2021 package, apply the fixes for the next edition, with every Cargo feature turned on."
accept: [cargo fix --edition --all-features]
pattern: '^cargo fix(?=.* --edition( |$))(?=.* --all-features( |$))( (--edition|--all-features)){2}$'
placeholder: cargo fix …
```

## Practice

```task
id: ledger
title: What cargo fix leaves
goal: |
  `~/lab/ledger` is a Rust 2021 library in git, with everything committed:

      pub fn gen(seed: u64) -> i64
      pub fn total(amounts: &[i64], cache: &RefCell<Option<i64>>) -> i64
      pub extern "C" fn ledger_cents(dollars: i64) -> i64
      macro_rules! c_fn

  `ledger_cents` is only there with the Cargo feature `export`. The library itself never calls `c_fn!`, and each of `gen` and `c_fn!` has a doctest.

  `total` should add up `amounts` once, keep the sum in `cache`, and return what's in `cache` on the calls after that. In 2021 it panics the first time it's called, with an empty cache.

  Move the library to Rust 2024 with `cargo fix`. When you're done:

  - `total` works, and `gen` gives what it gave before;
  - `cargo build --all-features` builds with no warnings;
  - `cargo test --doc --all-features` runs both doctests, and they pass.
hints:
  - "`cargo fix --edition` only fixes the code it compiles. Which code doesn't get compiled without a feature?"
  - "Read `git diff` after `cargo fix`. What did it do to `total`, and why? In 2024, which way of writing it gives the `Ref` from `cache.borrow()` a shorter life?"
  - "`cargo fix` doesn't change doctests, or a macro it never saw expanded. Run the doctests, and read which edition change each failure is."
  - "`cargo fmt` last."
folder: /home/learner/lab/ledger
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ledger/Cargo.toml ]; then
    pkg /home/learner/lab/ledger 2021
    printf '\n[features]\nexport = []\n' >> /home/learner/lab/ledger/Cargo.toml
    cat > /home/learner/lab/ledger/src/lib.rs <<'RS'
  //! A ledger of amounts, in cents.

  use std::cell::RefCell;

  /// A sample amount, in cents, under 1000: the same `seed` gives the same amount.
  ///
  /// ```
  /// assert_eq!(ledger::gen(7), 327);
  /// ```
  pub fn gen(seed: u64) -> i64 {
      (seed.wrapping_mul(2_654_435_761) % 1000) as i64
  }

  /// The sum of `amounts`, kept in `cache`: worked out on the first call, and read from `cache` after.
  pub fn total(amounts: &[i64], cache: &RefCell<Option<i64>>) -> i64 {
      if let Some(sum) = *cache.borrow() {
          sum
      } else {
          let sum = amounts.iter().sum();
          *cache.borrow_mut() = Some(sum);
          sum
      }
  }

  /// Dollars in cents, for C programs.
  #[cfg(feature = "export")]
  #[no_mangle]
  pub extern "C" fn ledger_cents(dollars: i64) -> i64 {
      dollars * 100
  }

  /// Declares the C function `$name`, which takes a `long` and returns one.
  ///
  /// ```
  /// ledger::c_fn!(labs);
  /// assert_eq!(unsafe { labs(-5) }, 5);
  /// ```
  #[macro_export]
  macro_rules! c_fn {
      ($name:ident) => {
          extern "C" {
              fn $name(x: i64) -> i64;
          }
      };
  }
  RS
    repo /home/learner/lab/ledger "ledger, in Rust 2021"
  fi
checks:
  - name: total keeps its sum, and gen is unchanged
    run: |
      sy-test /home/learner/lab/ledger <<'RS'
      use ledger::{r#gen, total};
      use std::cell::RefCell;

      #[test]
      fn total_is_worked_out_once() {
          let cache = RefCell::new(None);
          assert_eq!(total(&[100, 250, -50], &cache), 300);
          assert_eq!(*cache.borrow(), Some(300));
          assert_eq!(total(&[1, 2], &cache), 300);
          assert_eq!(total(&[], &RefCell::new(Some(9))), 9);
      }

      #[test]
      fn gen_is_unchanged() {
          assert_eq!(r#gen(7), 327);
          assert_eq!(r#gen(0), 0);
      }
      RS
    expect: ok
    timeout: 180
  - name: ledger is in Rust 2024
    run: |
      cd /home/learner/lab/ledger
      cargo metadata -q --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"' | sort -u | tr -d '"'
    expect: "edition:2024"
    timeout: 60
  - name: Every feature builds with no warnings, and both doctests pass
    run: |
      cd /home/learner/lab/ledger
      echo "build=$(cargo build -q --all-features 2>&1 | grep -c -E '^(warning|error)') doctests=$(cargo test -q --doc --all-features 2>&1 | grep -c -E '^test result: ok\. 2 passed')"
    expect: "build=0 doctests=1"
    timeout: 240
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ledger
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/ledger
  cargo fix --edition --all-features
  sed -i 's/^edition = "2021"$/edition = "2024"/' Cargo.toml
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  start = t.index("pub fn total(")
  end = t.index("\n}\n", start) + 3
  t = t[:start] + """pub fn total(amounts: &[i64], cache: &RefCell<Option<i64>>) -> i64 {
      if let Some(sum) = *cache.borrow() {
          sum
      } else {
          let sum = amounts.iter().sum();
          *cache.borrow_mut() = Some(sum);
          sum
      }
  }
  """ + t[end:]
  for old, new in [
      ("ledger::gen(7)", "ledger::r#gen(7)"),
      ('        extern "C" {', '        unsafe extern "C" {'),
  ]:
      assert t.count(old) == 1, old
      t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo build --all-features
```

```task
id: relay
title: One edition at a time
goal: |
  `~/lab/relay` is a Rust 2018 library in git, with everything committed:

      pub fn route(name: &str) -> Result<String, Box<Error>>
      pub fn hops(count: u32) -> &'static str
      pub fn checksum(bytes: [u8; 4]) -> u8
      pub fn measure(name: &str) -> impl Fn() -> usize
      pub extern "C" fn relay_version() -> u32

  Move it to Rust 2024 the way the guide does, one edition at a time: to 2021, and commit, then to 2024, and commit. Each function must keep working as it does in 2018.

  When you're done, `git log` has a commit in Rust 2021 between the first one, in 2018, and the last, in 2024, the working tree has nothing uncommitted, and Clippy and rustfmt are clean.
hints:
  - "`cargo fix --edition` moves the code to the next edition only, and doesn't change `Cargo.toml`'s `edition`: run it, set the edition by hand, build, test, and commit. Then again."
  - "Each `cargo fix` wants a clean working tree: commit before the next one."
  - "`cargo fmt` last, with a commit of its own if you like."
folder: /home/learner/lab/relay
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/relay/Cargo.toml ]; then
    pkg /home/learner/lab/relay 2018
    cat > /home/learner/lab/relay/src/lib.rs <<'RS'
  //! Routes between relays.

  use std::error::Error;
  use std::fmt;

  /// The error from `route`, for a relay with no name.
  #[derive(Debug)]
  pub struct Unnamed;

  impl fmt::Display for Unnamed {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "a relay needs a name")
      }
  }

  impl Error for Unnamed {}

  /// The path to the relay called `name`.
  pub fn route(name: &str) -> Result<String, Box<Error>> {
      if name.is_empty() {
          return Err(Box::new(Unnamed));
      }
      Ok(format!("/relay/{name}"))
  }

  /// How far a route of `count` hops goes.
  pub fn hops(count: u32) -> &'static str {
      match count {
          0 => "here",
          1...3 => "near",
          _ => "far",
      }
  }

  /// The bytes of `bytes`, combined with XOR.
  pub fn checksum(bytes: [u8; 4]) -> u8 {
      bytes.into_iter().fold(0, |sum, b| sum ^ *b)
  }

  /// A closure that returns the length of `name`, in bytes.
  pub fn measure(name: &str) -> impl Fn() -> usize {
      let length = name.len();
      move || length
  }

  /// The version of the relay protocol, for C programs.
  #[no_mangle]
  pub extern "C" fn relay_version() -> u32 {
      2
  }
  RS
    repo /home/learner/lab/relay "relay, in Rust 2018"
  fi
checks:
  - name: The library does what it did in 2018
    run: |
      sy-test /home/learner/lab/relay <<'RS'
      use relay::{checksum, hops, measure, relay_version, route};

      #[test]
      fn routes() {
          assert_eq!(route("north").unwrap(), "/relay/north");
          assert_eq!(route("").unwrap_err().to_string(), "a relay needs a name");
      }

      #[test]
      fn counts_and_sums() {
          assert_eq!([hops(0), hops(1), hops(3), hops(4)], ["here", "near", "near", "far"]);
          assert_eq!(checksum([1, 2, 4, 8]), 15);
          assert_eq!(checksum([7, 7, 0, 0]), 0);
          assert_eq!(relay_version(), 2);
      }

      #[test]
      fn measure_outlives_name() {
          let length = {
              let name = String::from("south");
              measure(&name)
          };
          assert_eq!(length(), 5);
      }
      RS
    expect: ok
    timeout: 180
  - name: The history goes 2018, 2021, 2024, and everything is committed
    run: |
      cd /home/learner/lab/relay || exit 1
      editions=$(git log --reverse --format=%H | while read -r c; do git show "$c:Cargo.toml" | sed -n 's/^edition = "\([0-9]*\)"$/\1/p'; done | uniq | tr '\n' ' ')
      echo "editions: ${editions}clean=$(git status --porcelain | wc -l)"
    expect: "editions: 2018 2021 2024 clean=0"
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/relay
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/relay
  cargo fix --edition
  sed -i 's/^edition = "2018"$/edition = "2021"/' Cargo.toml
  cargo build
  git commit -q -am "relay, in Rust 2021"
  cargo fix --edition
  sed -i 's/^edition = "2021"$/edition = "2024"/' Cargo.toml
  cargo build
  git commit -q -am "relay, in Rust 2024"
  cargo fmt
  git diff --quiet || git commit -q -am "cargo fmt, in the 2024 style"
```
