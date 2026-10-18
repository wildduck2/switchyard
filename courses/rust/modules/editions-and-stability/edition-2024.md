---
id: edition-2024
title: "Edition 2024"
summary: "Rust 2024 is the largest edition so far. This lesson compiles a small program for each of its changes with rustc, as 2021 and as 2024, and reads what changes: what `impl Trait` captures, when `if let` and tail expression temporaries drop, let chains, patterns, `unsafe extern` and unsafe attributes, `static mut`, the never type, macro fragments, the `gen` keyword, the prelude, boxed slices and `set_var`. Then Cargo's manifest rules, merged doctests, and rustfmt's style edition."
minutes: 75
objectives:
  - "Predict what a return-position `impl Trait` captures in 2021 and 2024, and narrow it with `use<..>`"
  - "Say when the temporaries of an `if let` scrutinee and of a tail expression drop, in each edition"
  - "Write let chains, and fix the patterns, `extern` blocks, attributes and calls that 2024 rejects"
  - "Explain the never type fallback change, and annotate the code it breaks"
  - "Fix macros, names and literals that 2024's fragment specifiers and reserved syntax read differently"
  - "Fix a manifest for 2024's Cargo, and choose rustfmt's style edition"
sources:
  - title: "The Rust Edition Guide: Rust 2024"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/index.html
  - title: "The Rust Edition Guide: RPIT lifetime capture rules"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rpit-lifetime-capture.html
  - title: "The Rust Edition Guide: if let temporary scope"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-if-let-scope.html
  - title: "The Rust Edition Guide: let chains in if and while"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/let-chains.html
  - title: "The Rust Edition Guide: Tail expression temporary scope"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-tail-expr-scope.html
  - title: "The Rust Edition Guide: Match ergonomics reservations"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/match-ergonomics.html
  - title: "The Rust Edition Guide: Unsafe extern blocks"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-extern.html
  - title: "The Rust Edition Guide: Unsafe attributes"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-attributes.html
  - title: "The Rust Edition Guide: unsafe_op_in_unsafe_fn warning"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-op-in-unsafe-fn.html
  - title: "The Rust Edition Guide: Disallow references to static mut"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html
  - title: "The Rust Edition Guide: Never type fallback change"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/never-type-fallback.html
  - title: "The Rust Edition Guide: Macro Fragment Specifiers"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/macro-fragment-specifiers.html
  - title: "The Rust Edition Guide: gen keyword"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/gen-keyword.html
  - title: "The Rust Edition Guide: Reserved syntax"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/reserved-syntax.html
  - title: "The Rust Edition Guide: Changes to the prelude"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/prelude.html
  - title: "The Rust Edition Guide: Add IntoIterator for Box<[T]>"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/intoiterator-box-slice.html
  - title: "The Rust Edition Guide: Unsafe functions"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/newly-unsafe-functions.html
  - title: "The Rust Edition Guide: Cargo: Table and key name consistency"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/cargo-table-key-names.html
  - title: "The Rust Edition Guide: Cargo: Reject unused inherited default-features"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/cargo-inherited-default-features.html
  - title: "The Rust Edition Guide: Rustdoc combined tests"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rustdoc-doctests.html
  - title: "The Rust Edition Guide: Rustfmt: Style edition"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rustfmt-style-edition.html
resources:
  - title: "The Rust Edition Guide: Missing macro fragment specifiers"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/missing-macro-fragment-specifiers.html
    kind: guide
    note: "Made an error in 2024, and then, from Rust 1.89, in every edition."
  - title: "The Rust Edition Guide: Cargo: Rust-version aware resolver"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/cargo-resolver.html
    kind: guide
    note: "Resolver 3, which `edition = \"2024\"` implies: the subject of the MSRV lesson."
  - title: "The Rust Edition Guide: Rustdoc nested include! change"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rustdoc-nested-includes.html
    kind: guide
    note: "Paths in a doctest that comes from `include_str!` of a Markdown file."
  - title: "The Rust Edition Guide: Rustfmt: Formatting fixes"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rustfmt-formatting-fixes.html
    kind: guide
    note: "Every formatting change in style edition 2024, each with a before and after."
  - title: "The Rust Reference: Binding modes"
    url: https://doc.rust-lang.org/reference/patterns.html#binding-modes
    kind: reference
    note: "The default binding mode, which 2024's pattern rules are about."
---
## The biggest edition yet

Rust 2024 came with Rust 1.85.0. Its chapter in the Edition Guide has 26 changes, in five parts: 14 in the language, 3 in the standard library, 3 in Cargo, 2 in rustdoc and 4 in rustfmt.

As in the last lesson, `~/lab/e2024` has a small program for each change, and rustc compiles each one twice, with `--edition 2021` and with `--edition 2024`. Cargo, rustdoc and rustfmt get small packages of their own at the end.

## What `impl Trait` captures

A function that returns `impl Trait` hides the real type of what it returns. Callers only see the trait, and which of the function's generic parameters the hidden type may use. That list is what the type *captures*, and 2024 changed it:

```console runnable
$ cat lengths.rs
fn lengths(words: &[String]) -> impl Iterator<Item = usize> {
    words.iter().map(|w| w.len())
}

fn main() {
    let words = vec![String::from("one"), String::from("three")];
    println!("{:?}", lengths(&words).collect::<Vec<_>>());
}
$ rustc --edition 2021 lengths.rs
error[E0700]: hidden type for `impl Iterator<Item = usize>` captures lifetime that does not appear in bounds
 --> lengths.rs:2:5
  |
1 | fn lengths(words: &[String]) -> impl Iterator<Item = usize> {
  |                   ---------     --------------------------- opaque type defined here
  |                   |
  |                   hidden type `Map<Iter<'_, String>, {closure@...}>` captures the anonymous lifetime defined here
2 |     words.iter().map(|w| w.len())
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
help: add a `use<...>` bound to explicitly capture `'_`
  |
1 | fn lengths(words: &[String]) -> impl Iterator<Item = usize> + use<'_> {
  |                                                             +++++++++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0700`.
$ rustc --edition 2024 lengths.rs && ./lengths
[3, 5]
```

- `lengths` returns an iterator over `words`, so the hidden type, `Map<Iter<'_, String>, …>`, holds a reference with the anonymous lifetime of `words: &[String]`.
- In 2021 that's an error, `E0700`: the `hidden type … captures lifetime that does not appear in bounds`. In 2021 a returned `impl Trait` captured the function's type parameters, but a lifetime only when the bounds named it, and `impl Iterator<Item = usize>` names none.
- The `help` adds `+ use<'_>`, a *precise capturing* bound: `use<..>` lists exactly what the type captures, here the anonymous lifetime `'_`. It came in Rust 1.82, in every edition. The 2021 workarounds were `+ '_`, the outlives trick, and a `Captures<..>` helper trait. The guide: "Uses of the Captures trick (Captures<..> bounds) and of the outlives trick (e.g. '_ bounds) can be replaced by use<..> bounds (in all editions) or removed entirely (in Rust 2024)."
- In 2024 it builds as it is, and prints `[3, 5]`, the lengths of `one` and `three`. The rule now: "In Rust 2024, all in-scope generic parameters, including lifetime parameters, are implicitly captured when the use<..> bound is not present."

Capturing more is what most functions want, but not all of them:

```console runnable
$ cat counter.rs
fn counter(words: &[String]) -> impl Fn() -> usize {
    let n = words.len();
    move || n
}

fn main() {
    let count = {
        let words = vec![String::from("one"), String::from("two")];
        counter(&words)
    };
    println!("{}", count());
}
$ rustc --edition 2021 counter.rs && ./counter
2
$ rustc --edition 2024 counter.rs
error[E0597]: `words` does not live long enough
  --> counter.rs:9:17
   |
 7 |     let count = {
   |         ----- borrow later stored here
 8 |         let words = vec![String::from("one"), String::from("two")];
   |             ----- binding `words` declared here
 9 |         counter(&words)
   |                 ^^^^^^ borrowed value does not live long enough
10 |     };
   |     - `words` dropped here while still borrowed
   |
note: this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules
  --> counter.rs:9:9
   |
 9 |         counter(&words)
   |         ^^^^^^^^^^^^^^^
help: use the precise capturing `use<...>` syntax to make the captures explicit
   |
 1 | fn counter(words: &[String]) -> impl Fn() -> usize + use<> {
   |                                                    +++++++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0597`.
$ grep -n 'use<>' counter.rs && rustc --edition 2024 counter.rs && ./counter
1:fn counter(words: &[String]) -> impl Fn() -> usize + use<> {
2
```

- `counter` returns a closure over `n`, a `usize` copied out of `words`. The closure borrows nothing, so in 2021, where the type doesn't capture the lifetime of `words`, `count` lives on after `words` is dropped, and prints `2`.
- In 2024 the type captures that lifetime, so the compiler has to assume the closure borrows `words`: `E0597`, `words does not live long enough`. `words` is dropped at the end of the inner block, line 10, and `count` is used after it, at line 11. The `note` names the change, `Rust 2024 has adjusted the impl Trait lifetime capture rules`.
- The `help` writes `+ use<>`: an empty list, which captures nothing. With it, 2024 prints `2` again. A function in 2024 can write any list: `use<'a, T>` captures `'a` and `T`, and nothing else. Type parameters still have to be in the list; only lifetimes can be left out.
- The lint `impl_trait_overcaptures` finds these functions before a move, and the next lesson's `cargo fix --edition` adds the `use<..>` bounds.

## `if let` temporaries

A value that an expression makes and doesn't keep, like the `Ref` from `cache.borrow()`, is a *temporary*, and it's dropped at the end of its *temporary scope*. 2024 moved the end of one:

```console runnable
$ cat iflet.rs
use std::cell::RefCell;

fn main() {
    let cache: RefCell<Option<u32>> = RefCell::new(None);
    if let Some(n) = *cache.borrow() {
        println!("cached {n}");
    } else {
        *cache.borrow_mut() = Some(42);
        println!("filled the cache");
    }
    println!("{:?}", cache.borrow());
}
$ rustc --edition 2021 iflet.rs && ./iflet

thread 'main' (26151) panicked at iflet.rs:8:16:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ rustc --edition 2024 iflet.rs && ./iflet
filled the cache
Some(42)
```

- `*cache.borrow()` borrows the `RefCell`, with a `Ref`, to read the `Option<u32>` in it. It's `None`, so the `else` branch runs, and borrows the cell mutably, to fill it.
- In 2021 the program panics, at line 8, column 16, the `borrow_mut`: `RefCell already borrowed`. The `Ref` from the condition is still alive: a temporary in an `if let` lived until the end of the whole `if let … else`, `else` branch included. (The number in `thread 'main' (26151)` is the thread's ID, different on each run.)
- In 2024 it prints `filled the cache`, and then `Some(42)`. The guide: "the temporary values generated from evaluating $expr will be dropped before the program enters the else branch instead of after." The `Ref` still lives through the `Some` branch, where `n` might borrow from it.
- 2021 compiled it with no warning. The lint `if_let_rescope` is in the group `rust_2024_compatibility`, which `cargo fix --edition` turns on, and it rewrites such an `if let` as a `match`, which keeps the old scope.

## let chains

One addition needs 2024 to compile at all:

```console runnable
$ cat chains.rs
fn first_two(nums: &[u8]) -> Option<u8> {
    let mut iter = nums.iter();
    if let Some(a) = iter.next()
        && let Some(b) = iter.next()
        && a < b
    {
        Some(b - a)
    } else {
        None
    }
}

fn main() {
    println!(
        "{:?} {:?} {:?}",
        first_two(&[3, 10]),
        first_two(&[10, 3]),
        first_two(&[3])
    );
}
$ rustc --edition 2021 chains.rs
error: let chains are only allowed in Rust 2024 or later
 --> chains.rs:3:8
  |
3 |     if let Some(a) = iter.next()
  |        ^^^^^^^^^^^^^^^^^^^^^^^^^

error: let chains are only allowed in Rust 2024 or later
 --> chains.rs:4:12
  |
4 |         && let Some(b) = iter.next()
  |            ^^^^^^^^^^^^^^^^^^^^^^^^^

error: aborting due to 2 previous errors

$ rustc --edition 2024 chains.rs && ./chains
Some(7) None None
```

- `if let Some(a) = iter.next() && let Some(b) = iter.next() && a < b` chains two `let`s and a `bool` with `&&`, and runs the block if all three match.
- In 2021 it's an error for each `let` in the chain: `let chains are only allowed in Rust 2024 or later`. Before them, the same test was two nested `if let`s, or a `match` on a tuple.
- In 2024 it prints `Some(7) None None`: `10 - 3` for `[3, 10]`; `None` for `[10, 3]`, where `a < b` is false; and `None` for `[3]`, where the second `let` doesn't match. The `else` runs for any of the three.
- The guide: "The let expressions still have to appear at the top level, so if (let Some(hi) = foo || let Some(hi) = bar) is not allowed." Only `&&` chains, in `if` and `while`. They came in Rust 1.88, after 1.85.

## Tail expression temporaries

The last expression of a block, its value, is its *tail expression*, and 2024 changed the scope of its temporaries too:

```console runnable
$ cat tail.rs
use std::cell::RefCell;

fn len() -> usize {
    let c = RefCell::new("..");
    c.borrow().len()
}

fn main() {
    println!("{}", len());
}
$ rustc --edition 2021 tail.rs
error[E0597]: `c` does not live long enough
 --> tail.rs:5:5
  |
4 |     let c = RefCell::new("..");
  |         - binding `c` declared here
5 |     c.borrow().len()
  |     ^---------
  |     |
  |     borrowed value does not live long enough
  |     a temporary with access to the borrow is created here ...
6 | }
  | -
  | |
  | `c` dropped here while still borrowed
  | ... and the borrow might be used here, when that temporary is dropped and runs the destructor for type `Ref<'_, &str>`
  |
  = note: the temporary is part of an expression at the end of a block;
          consider forcing this temporary to be dropped sooner, before the block's local variables are dropped
help: for example, you could save the expression's value in a new local variable `x` and then make `x` be the expression at the end of the block
  |
5 |     let x = c.borrow().len(); x
  |     +++++++                 +++

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0597`.
$ rustc --edition 2024 tail.rs && ./tail
2
```

- `c.borrow().len()` is the tail expression of `len`: it makes a `Ref`, a temporary, calls `len` on it and returns the number.
- In 2021, `E0597`, `c does not live long enough`. The temporaries of a tail expression were dropped after the block's local variables, so `c` went first, at line 6, while the `Ref` still borrowed it, and dropping the `Ref` would use `c`. The `help` gives the 2021 way round it: `let x = c.borrow().len(); x`, which ends the `Ref` with the statement.
- In 2024 it prints `2`, the length of `..`. The guide: "The 2024 Edition changes this so that the temporary value c.borrow() is dropped first, followed by dropping the local variable c".
- The guide's summary adds that tail temporaries "are sometimes not extended to the next larger temporary scope". A reference to a tail temporary that used to outlive the block, like `&String::new()` at the end of a block that's then used outside it, can now be an error. The lint is `tail_expr_drop_order`.

## Patterns: `mut`, `ref` and `&`

A pattern can match a reference without writing `&`: `let [x, y] = &[1, 2];` passes the `&`, and binds `x` and `y` as references. That's *match ergonomics*. 2024 keeps it, and reserves some of what could be written with it:

```console runnable
$ cat patterns.rs
fn type_of<T>(_: &T) -> &'static str {
    std::any::type_name::<T>()
}

fn main() {
    let [x, mut y] = &[1, 2];
    y += 10;
    println!("x: {}, y: {} = {}", type_of(&x), type_of(&y), y);
}
$ rustc --edition 2021 patterns.rs && ./patterns
x: &i32, y: i32 = 12
$ rustc --edition 2024 patterns.rs
error: cannot mutably bind by value within an implicitly-borrowing pattern
 --> patterns.rs:6:13
  |
6 |     let [x, mut y] = &[1, 2];
  |             ^^^ `mut` binding modifier not allowed when implicitly borrowing
  |
  = note: for more information, see <https://doc.rust-lang.org/reference/patterns.html#binding-modes>
note: matching on a reference type with a non-reference pattern implicitly borrows the contents
 --> patterns.rs:6:9
  |
6 |     let [x, mut y] = &[1, 2];
  |         ^^^^^^^^^^ this non-reference pattern matches on a reference type `&_`
help: match on the reference with a reference pattern and borrow explicitly using a variable binding mode
  |
6 |     let &[ref x, mut y] = &[1, 2];
  |         + +++

error: aborting due to 1 previous error

$ grep -n 'let &' patterns.rs && rustc --edition 2024 patterns.rs && ./patterns
6:    let &[ref x, mut y] = &[1, 2];
x: &i32, y: i32 = 12
```

- In 2021, `let [x, mut y] = &[1, 2];` binds `x` as `&i32`, by reference, and `y` as `i32`, a copy, and `y += 10` makes it `12`. The guide on the 2021 rule: "writing mut on the binding resets the default binding mode to move." So `mut` changed the type, which "can be surprising as it's not intuitive that mutability should affect the type."
- In 2024 that's an error: `cannot mutably bind by value within an implicitly-borrowing pattern`. The `note` points at `[x, mut y]`: a non-reference pattern matching on `&_`, which "implicitly borrows the contents".
- The `help` writes the pattern out: `let &[ref x, mut y]`. The `&` matches the reference itself, so the array's items are matched by value, and `ref x` asks for a reference. The types are the 2021 ones, `x: &i32, y: i32 = 12`, now on the page.
- The rule, from the guide's summary: "Writing mut, ref, or ref mut on a binding is only allowed within a pattern when the pattern leading up to that binding is fully explicit (i.e. when it does not use match ergonomics)." And "Reference patterns (& or &mut) are only allowed within the fully-explicit prefix of a pattern." The lint is `rust_2024_incompatible_pat`. Reserving these leaves room to give them a clearer meaning in a later edition.

## `unsafe extern` and unsafe attributes

2024 asks for `unsafe` in two places where the compiler trusts the code's author without checking:

```console runnable
$ cat externs.rs
extern "C" {
    fn abs(x: i32) -> i32;
}

#[no_mangle]
pub extern "C" fn twice(x: i32) -> i32 {
    x * 2
}

fn main() {
    println!("{}", unsafe { abs(-3) } + twice(2));
}
$ rustc --edition 2021 externs.rs && ./externs
7
$ rustc --edition 2024 externs.rs
error: extern blocks must be unsafe
 --> externs.rs:1:1
  |
1 | / extern "C" {
2 | |     fn abs(x: i32) -> i32;
3 | | }
  | | ^ help: needs `unsafe` before the extern keyword: `unsafe`
  | |_|
  |

error: unsafe attribute used without unsafe
 --> externs.rs:5:3
  |
5 | #[no_mangle]
  |   ^^^^^^^^^ usage of unsafe attribute
  |
help: wrap the attribute in `unsafe(...)`
  |
5 | #[unsafe(no_mangle)]
  |   +++++++         +

error: aborting due to 2 previous errors

$ grep -n unsafe externs.rs && rustc --edition 2024 externs.rs && ./externs
1:unsafe extern "C" {
5:#[unsafe(no_mangle)]
11:    println!("{}", unsafe { abs(-3) } + twice(2));
7
$ rustc --edition 2021 externs.rs && ./externs
7
```

- `extern "C" { fn abs(x: i32) -> i32; }` declares C's `abs`, which Rust can't check: if the signature is wrong, calling it is undefined behaviour. `#[no_mangle]` exports `twice` under its plain name, where it can clash with another symbol of the same name. In 2021 both build, and the program prints `7`, `abs(-3) + twice(2)`.
- In 2024, `extern blocks must be unsafe`, and `unsafe attribute used without unsafe`. Both have been allowed in every edition since 1.82, and 2024 requires them. The guide's summary for attributes lists the three that need it: `export_name`, `link_section` and `no_mangle`.
- `sed` adds both: `unsafe extern "C" {` and `#[unsafe(no_mangle)]`. The `unsafe` is a promise that the signatures, and the exported names, are right. 2024 prints `7`, and so does 2021 with the same file.
- Inside an `unsafe extern` block, an item can say `safe fn` or `unsafe fn`. A `safe fn` is called with no `unsafe` block: the block's author has promised it's fine to call. Plain `fn` items stay unsafe to call, like `abs` here.

An `unsafe fn`'s body was one big `unsafe` block:

```console runnable
$ cat opinfn.rs
/// The first number in v.
///
/// # Safety
///
/// v must not be empty.
unsafe fn first(v: &[i32]) -> i32 {
    *v.get_unchecked(0)
}

fn main() {
    println!("{}", unsafe { first(&[7, 8]) });
}
$ rustc --edition 2021 opinfn.rs && ./opinfn
7
$ rustc --edition 2024 opinfn.rs && ./opinfn
warning[E0133]: call to unsafe function `core::slice::<impl [T]>::get_unchecked` is unsafe and requires unsafe block
 --> opinfn.rs:7:6
  |
7 |     *v.get_unchecked(0)
  |      ^^^^^^^^^^^^^^^^^^ call to unsafe function
  |
  = note: consult the function's documentation for information on how to avoid undefined behavior
note: an unsafe function restricts its caller, but its body is safe by default
 --> opinfn.rs:6:1
  |
6 | unsafe fn first(v: &[i32]) -> i32 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-op-in-unsafe-fn.html>
  = note: `#[warn(unsafe_op_in_unsafe_fn)]` (part of `#[warn(rust_2024_compatibility)]`) on by default

warning: 1 warning emitted

For more information about this error, try `rustc --explain E0133`.
7
```

- `first` is `unsafe fn`, with a `# Safety` section for its callers, and its body calls `get_unchecked`, which is unsafe too.
- In 2021 that's silent. In 2024 it's a warning, `E0133`: `call to unsafe function … is unsafe and requires unsafe block`, and the `note` says why: `an unsafe function restricts its caller, but its body is safe by default`. An `unsafe fn` says its callers have something to uphold. It doesn't say each operation in it is checked.
- The fix is an `unsafe { … }` block around the call, with its own `SAFETY` comment. The lint, `unsafe_op_in_unsafe_fn`, is a warning, so the program still builds and prints `7`.

## References to `static mut`

```console runnable
$ cat statics.rs
static mut COUNT: u32 = 0;

fn main() {
    unsafe {
        COUNT += 1;
        println!("{}", COUNT);
    }
}
$ rustc --edition 2021 statics.rs && ./statics
warning: creating a shared reference to mutable static
 --> statics.rs:6:24
  |
6 |         println!("{}", COUNT);
  |                        ^^^^^ shared reference to mutable static
  |
  = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
  = help: use a type that relies on "interior mutability" instead; to read more on this, visit <https://doc.rust-lang.org/reference/interior-mutability.html>
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
  = note: `#[warn(static_mut_refs)]` (part of `#[warn(rust_2024_compatibility)]`) on by default

warning: 1 warning emitted

1
$ rustc --edition 2024 statics.rs
error: creating a shared reference to mutable static
 --> statics.rs:6:24
  |
6 |         println!("{}", COUNT);
  |                        ^^^^^ shared reference to mutable static
  |
  = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
  = help: use a type that relies on "interior mutability" instead; to read more on this, visit <https://doc.rust-lang.org/reference/interior-mutability.html>
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
  = note: `#[deny(static_mut_refs)]` (part of `#[deny(rust_2024_compatibility)]`) on by default

error: aborting due to 1 previous error
```

- `println!("{}", COUNT)` takes a reference to `COUNT`: the formatting macros borrow their arguments. With no `&` in sight, it's a `shared reference to mutable static`.
- In 2021 it's a warning, `static_mut_refs`, and the program prints `1`. In 2024, the same message as an error: the lint is `deny` there.
- The guide: "Merely taking such a reference in violation of Rust's mutability XOR aliasing requirement has always been instantaneous undefined behavior, even if the reference is never read from or written to." Any other reference to `COUNT` alive at the time breaks the rule, and nothing checks that.
- The way out, from the guide, is "an immutable static of a type that provides interior mutability": an atomic, a `Mutex` or a `OnceLock`, in a plain `static`. Where that's impossible, raw pointers, from `&raw const COUNT` or `&raw mut COUNT`. `COUNT += 1`, on line 5, takes no reference, and gets no error.

## The never type fallback

`!`, the never type, is the type of an expression that never finishes, like `panic!()` or `return`. It can turn into any type, and when nothing decides which, the compiler picks a *fallback* type. In 2024 that changed from `()` to `!`:

```console runnable
$ cat never.rs
fn parsed<T: Default>() -> Result<T, String> {
    Ok(T::default())
}

fn run() -> Result<(), String> {
    parsed()?;
    Ok(())
}

fn main() {
    println!("{:?}", run());
}
$ rustc --edition 2021 never.rs && ./never
error: this function depends on never type fallback being `()`
 --> never.rs:5:1
  |
5 | fn run() -> Result<(), String> {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = help: specify the types explicitly
note: in edition 2024, the requirement `!: Default` will fail
 --> never.rs:6:5
  |
6 |     parsed()?;
  |     ^^^^^^^^
  = warning: this was previously accepted by the compiler but is being phased out; it will become a hard error in Rust 2024 and in a future release in all editions!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/never-type-fallback.html>
  = note: `#[deny(dependency_on_unit_never_type_fallback)]` (part of `#[deny(rust_2024_compatibility)]`) on by default
help: use `()` annotations to avoid fallback changes
  |
6 |     parsed::<()>()?;
  |           ++++++

error: aborting due to 1 previous error

$ rustc --edition 2024 never.rs
error[E0277]: the trait bound `!: Default` is not satisfied
 --> never.rs:6:5
  |
6 |     parsed()?;
  |     ^^^^^^^^ the trait `Default` is not implemented for `!`
  |
  = note: this error might have been caused by changes to Rust's type-inference algorithm (see issue #148922 <https://github.com/rust-lang/rust/issues/148922> for more information)
  = help: you might have intended to use the type `()` here instead
note: required by a bound in `parsed`
 --> never.rs:1:14
  |
1 | fn parsed<T: Default>() -> Result<T, String> {
  |              ^^^^^^^ required by this bound in `parsed`

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0277`.
$ grep -n 'parsed::' never.rs && rustc --edition 2021 never.rs && ./never
6:    parsed::<()>()?;
Ok(())
$ rustc --edition 2024 never.rs && ./never
Ok(())
```

- `parsed()` is generic in `T`, and `parsed()?;` throws its value away, so nothing says what `T` is, except that the `?` can leave the function with `!`. In 2021 the fallback made `T` `()`, which implements `Default`.
- In 2021, on Rust 1.99, that's already an error: `this function depends on never type fallback being ()`. The lint, `dependency_on_unit_never_type_fallback`, is `deny`, and the warning line says why: `it will become a hard error in Rust 2024 and in a future release in all editions!`
- In 2024, `T` falls back to `!`, and `E0277`, `the trait bound !: Default is not satisfied`.
- The `help` in 2021 has the fix: `parsed::<()>()?;`, which names `T`. With it, both editions print `Ok(())`. The guide on the change: "Historically, the fallback type has been () (unit). This caused ! to spontaneously coerce to () even when the compiler would not infer () without the fallback. That was confusing and has prevented the stabilization of the ! type."

## Macros: the `expr` fragment

```console runnable
$ cat fragments.rs
macro_rules! which {
    ($e:expr) => {
        "an expression"
    };
    (const $e:expr) => {
        "const, then an expression"
    };
}

fn main() {
    println!("{}", which!(const { 1 + 1 }));
}
$ rustc --edition 2021 fragments.rs && ./fragments
const, then an expression
$ rustc --edition 2024 fragments.rs && ./fragments
an expression
```

- `which!` has two rules: `$e:expr`, any expression, and `const $e:expr`, the word `const` and then an expression. `const { 1 + 1 }` is a `const` block, an expression since Rust 1.79.
- In 2021 `$e:expr` doesn't match a `const` block, so the first rule fails, and the second matches: `const, then an expression`.
- In 2024 `$e:expr` matches `const { … }`, and `_` too, so the first rule wins: `an expression`. The guide: "In the 2024 Edition, expr specifiers now also match const and _ expressions. To support the old behavior, the expr_2021 fragment specifier has been added which does not match the new expressions."
- As with `:pat` in the last lesson, the macro's own crate decides. The lint `edition_2024_expr_fragment_specifier` changes each `expr` to `expr_2021`, which keeps a macro's old matches exactly. The guide suggests keeping `expr` in most macros, and reviewing the rules that a `const` or `_` could now reach.

A fragment with no specifier at all:

```console runnable
$ cat nospec.rs
macro_rules! anything {
    ($x) => {};
}

fn main() {
    anything!(1);
}
$ rustc --edition 2021 nospec.rs
error: missing fragment specifier
 --> nospec.rs:2:6
  |
2 |     ($x) => {};
  |      ^^
  |
  = note: fragment specifiers must be provided
  = help: valid fragment specifiers are `ident`, `block`, `stmt`, `expr`, `pat`, `ty`, `lifetime`, `literal`, `path`, `meta`, `tt`, `item` and `vis`, along with `expr_2021` and `pat_param` for edition compatibility
help: try adding a specifier here
  |
2 |     ($x:spec) => {};
  |        +++++

error: aborting due to 1 previous error
```

- `($x)` names a metavariable and no fragment type. It's an error even in 2021: `missing fragment specifier`. 2024 made it one, and Rust 1.89 then made it one in every edition.
- The `help` lists the specifiers: `expr_2021` and `pat_param` are there `for edition compatibility`.

## `gen`, and reserved syntax

```console runnable
$ cat genkw.rs
fn gen() -> u32 {
    4
}

fn main() {
    println!("{}", gen());
}
$ rustc --edition 2021 genkw.rs && ./genkw
4
$ rustc --edition 2024 genkw.rs
error: expected identifier, found reserved keyword `gen`
 --> genkw.rs:1:4
  |
1 | fn gen() -> u32 {
  |    ^^^ expected identifier, found reserved keyword
  |
help: escape `gen` to use it as an identifier
  |
1 | fn r#gen() -> u32 {
  |    ++

error: expected expression, found reserved keyword `gen`
 --> genkw.rs:6:20
  |
6 |     println!("{}", gen());
  |                    ^^^ expected expression

error: aborting due to 2 previous errors
```

- In 2021 a function named `gen` is fine, and prints `4`.
- In 2024 `gen` is a reserved keyword: `expected identifier, found reserved keyword gen`, for the definition, and `expected expression` for the call. The `help` escapes it, `r#gen`, the raw identifier from the first lesson. `gen` is kept for `gen` blocks, a future way to write iterators. The lint `keyword_idents_2024` makes each `gen` an `r#gen`.

```console runnable
$ cat guarded.rs
macro_rules! tokens {
    ($a:tt) => {
        1
    };
    ($a:tt $b:tt $c:tt) => {
        3
    };
}

fn main() {
    println!("{} {}", tokens!(r#"foo"#), tokens!(#"foo"#));
}
$ rustc --edition 2021 guarded.rs && ./guarded
1 3
$ rustc --edition 2024 guarded.rs
error: invalid string literal
  --> guarded.rs:11:50
   |
11 |     println!("{} {}", tokens!(r#"foo"#), tokens!(#"foo"#));
   |                                                  ^^^^^^^
   |
   = note: unprefixed guarded string literals are reserved for future use since Rust 2024
help: consider inserting whitespace here
   |
11 |     println!("{} {}", tokens!(r#"foo"#), tokens!(# "foo"#));
   |                                                   +

error: aborting due to 1 previous error
```

- `tokens!` counts tokens: one for `r#"foo"#`, a raw string, and three for `#"foo"#`, `#` then the string `"foo"` then `#`. 2021 prints `1 3`.
- In 2024, `invalid string literal`, and the note: `unprefixed guarded string literals are reserved for future use since Rust 2024`. A `#` right before a string, and two `#` in a row, are kept for future syntax. 2021 had reserved the prefixed form, like `ident##"foo"##`.
- The `help`, a space, `# "foo"#`, makes it three tokens again. The lint `rust_2024_guarded_string_incompatible_syntax` adds the spaces.

## The prelude: `Future` and `IntoFuture`

The 2024 prelude adds two traits, `Future` and `IntoFuture`:

```console runnable
$ cat poller.rs
trait Poll {
    fn poll(&self) -> &'static str {
        "my poll"
    }
}

impl<T> Poll for T {}

fn main() {
    println!("{}", core::pin::pin!(async {}).poll());
}
$ rustc --edition 2021 poller.rs && ./poller
my poll
$ rustc --edition 2024 poller.rs
error[E0061]: this method takes 1 argument but 0 arguments were supplied
   --> poller.rs:10:46
    |
 10 |     println!("{}", core::pin::pin!(async {}).poll());
    |                                              ^^^^-- argument #1 of type `&mut Context<'_>` is missing
    |
note: method defined here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/future/future.rs:113:8
    |
113 |     fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output>;
    |        ^^^^
help: provide the argument
    |
 10 |     println!("{}", core::pin::pin!(async {}).poll(/* &mut Context<'_> */));
    |                                                   ++++++++++++++++++++++

error[E0277]: `std::task::Poll<()>` doesn't implement `std::fmt::Display`
  --> poller.rs:10:20
   |
10 |     println!("{}", core::pin::pin!(async {}).poll());
   |               --   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `std::task::Poll<()>` cannot be formatted with the default formatter
   |               |
   |               required by this formatting parameter
   |
   = help: the trait `std::fmt::Display` is not implemented for `std::task::Poll<()>`
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

error: aborting due to 2 previous errors

Some errors have detailed explanations: E0061, E0277.
For more information about an error, try `rustc --explain E0061`.
$ grep -n 'as Poll' poller.rs && rustc --edition 2024 poller.rs && ./poller
10:    println!("{}", <_ as Poll>::poll(&core::pin::pin!(async {})));
my poll
```

- `Poll` is a trait with a `poll(&self)` method, implemented for every type. `pin!(async {})` makes a pinned future, a `Pin<&mut …>`, and `.poll()` on it calls `Poll::poll`, in 2021: `my poll`.
- In 2024, `Future` is in scope, and it has a `poll` method too, which takes `self: Pin<&mut Self>`, and a `Context`. Method lookup tries the receiver as it is before it borrows it, and a `Pin<&mut …>` fits `Future::poll` as it is. So the call goes to `Future::poll`: `E0061`, `this method takes 1 argument but 0 arguments were supplied`, and `E0277`, since the `Poll<()>` it returns can't be shown with `{}`.
- The guide expects an ambiguity error in such cases, and the fix is the same: fully qualified syntax, `<_ as Poll>::poll(&…)`, names the trait. With it, 2024 prints `my poll`. The lint `rust_2024_prelude_collisions` writes the calls that way.

## `Box<[T]>` by value

```console runnable
$ cat boxed.rs
fn type_of<T>(_: &T) -> &'static str {
    std::any::type_name::<T>()
}

fn main() {
    let boxed: Box<[u32]> = vec![1, 2].into_boxed_slice();
    for x in boxed.into_iter() {
        println!("{} is {}", x, type_of(&x));
    }
}
$ rustc --edition 2021 boxed.rs && ./boxed
warning: this method call resolves to `<&Box<[T]> as IntoIterator>::into_iter` (due to backwards compatibility), but will resolve to `<Box<[T]> as IntoIterator>::into_iter` in Rust 2024
 --> boxed.rs:7:20
  |
7 |     for x in boxed.into_iter() {
  |                    ^^^^^^^^^
  |
  = warning: this changes meaning in Rust 2024
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/intoiterator-box-slice.html>
  = note: `#[warn(boxed_slice_into_iter)]` (part of `#[warn(rust_2024_compatibility)]`) on by default
help: use `.iter()` instead of `.into_iter()` to avoid ambiguity
  |
7 -     for x in boxed.into_iter() {
7 +     for x in boxed.iter() {
  |
help: or remove `.into_iter()` to iterate by value
  |
7 -     for x in boxed.into_iter() {
7 +     for x in boxed {
  |

warning: 1 warning emitted

1 is &u32
2 is &u32
$ rustc --edition 2024 boxed.rs && ./boxed
1 is u32
2 is u32
```

- `boxed` is a `Box<[u32]>`, a boxed slice. In 2021, `boxed.into_iter()` yields `&u32`, like 2018's arrays in the last lesson, with a warning, `boxed_slice_into_iter`. Boxed slices implement `IntoIterator` by value since Rust 1.80, but the method call keeps its old meaning before 2024: the guide says it "still resolves to (&(*boxed_slice)).into_iter() as it has before."
- In 2024 the items are `u32`, owned. The two `help`s fit both editions: `.iter()` for references, or `for x in boxed` for values.

## Unsafe `set_var`

```console runnable
$ cat setvar.rs
fn main() {
    std::env::set_var("GREETING", "hello");
    println!("{}", std::env::var("GREETING").unwrap());
}
$ rustc --edition 2021 setvar.rs && ./setvar
hello
$ rustc --edition 2024 setvar.rs
error[E0133]: call to unsafe function `set_var` is unsafe and requires unsafe block
 --> setvar.rs:2:5
  |
2 |     std::env::set_var("GREETING", "hello");
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ call to unsafe function
  |
  = note: consult the function's documentation for information on how to avoid undefined behavior

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0133`.
$ sed -n 2,3p setvar.rs && rustc --edition 2024 setvar.rs && ./setvar
    // SAFETY: the program has no other threads yet.
    unsafe { std::env::set_var("GREETING", "hello") };
hello
```

- `std::env::set_var` changes an environment variable of the process. In 2021 it's a safe function, and the program prints `hello`.
- In 2024 it's unsafe: `E0133`, `call to unsafe function set_var is unsafe and requires unsafe block`. The guide: "It can be unsound to call std::env::set_var or std::env::remove_var in a multithreaded program due to safety limitations of the way the process environment is handled on some platforms." On Linux, for one, C library code in another thread can read the environment while it changes.
- 2024's list: `set_var`, `remove_var` and the deprecated `CommandExt::before_exec`. In 2021 they're still safe to call.
- The fix is an `unsafe` block with a `SAFETY` comment that says why no other thread is running, and then it prints `hello`. The lint `deprecated_safe_2024` wraps each call in `unsafe`, and leaves the comment to you.

## Cargo: one name for each key

Cargo accepted some keys with `_` and with `-`. 2024 keeps one spelling:

```console runnable
$ cat Cargo.toml
[package]
name = "keys"
version = "0.1.0"
edition = "2024"

[dependencies]

[dev_dependencies]
$ cargo build
error: failed to parse manifest at `/home/learner/lab/e2024/keys/Cargo.toml`

Caused by:
  `dev_dependencies` is unsupported as of the 2024 edition; instead use `dev-dependencies`
  (in the `keys` package)
$ grep edition Cargo.toml && cargo build
edition = "2021"
warning: Cargo.toml: `dev_dependencies` is deprecated in favor of `dev-dependencies` and will not work in the 2024 edition
(in the `keys` package)
warning: `keys` (manifest) generated 1 warning
   Compiling keys v0.1.0 (/home/learner/lab/e2024/keys)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `keys` is a new 2024 package, with an empty `[dev_dependencies]` table. Cargo refuses the manifest: `dev_dependencies is unsupported as of the 2024 edition; instead use dev-dependencies`.
- The same file as 2021 builds, with a warning that says what's coming: `dev_dependencies is deprecated in favor of dev-dependencies and will not work in the 2024 edition`.
- The guide's list: `[project]` for `[package]`, `default_features`, `crate_type`, `proc_macro`, `dev_dependencies` and `build_dependencies`, each for its spelling with `-`.

## Cargo: inherited `default-features`

A workspace can declare a dependency once, under `[workspace.dependencies]`, and members inherit it with `workspace = true`. `shelf` has `labels`, whose default feature is `color`, and `store`, which asks for `labels` without its default features:

```console runnable
$ cat Cargo.toml && sed -n '/^\[dependencies/,$p' store/Cargo.toml
[workspace]
members = ["labels", "store"]
resolver = "3"

[workspace.dependencies]
labels = { path = "labels" }
[dependencies]
labels = { workspace = true, default-features = false }
$ cargo build
warning: store/Cargo.toml: `default-features` is ignored for labels, since `default-features` was not specified for `workspace.dependencies.labels`; overriding workspace `default-features` to false requires Rust 1.99+ and the 2024 edition
warning: `store` (manifest) generated 1 warning
   Compiling labels v0.1.0 (/home/learner/lab/e2024/shelf/labels)
   Compiling store v0.1.0 (/home/learner/lab/e2024/shelf/store)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ cargo tree -p store -e features
store v0.1.0 (/home/learner/lab/e2024/shelf/store)
└── labels feature "default"
    ├── labels v0.1.0 (/home/learner/lab/e2024/shelf/labels)
    └── labels feature "color"
        └── labels v0.1.0 (/home/learner/lab/e2024/shelf/labels)
$ grep edition store/Cargo.toml && cargo build
edition = "2024"
   Compiling store v0.1.0 (/home/learner/lab/e2024/shelf/store)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cargo tree -p store -e features
store v0.1.0 (/home/learner/lab/e2024/shelf/store)
└── labels v0.1.0 (/home/learner/lab/e2024/shelf/labels)
```

- `store` is 2021. Its `default-features = false` does nothing, and Cargo says so: `default-features is ignored for labels, since default-features was not specified for workspace.dependencies.labels`. The workspace's declaration has the default features on, and a member can only add features to it.
- `cargo tree -e features` shows the features in the graph: `store` gets `labels feature "default"`, and through it `labels feature "color"`.
- With `store` in 2024, it builds with no warning, and the tree has `labels` alone: no default, no `color`. The warning said how this works: `overriding workspace default-features to false requires Rust 1.99+ and the 2024 edition`.
- The guide, written for Rust 1.85, says this override "is no longer allowed" in 2024, and that it was an error, to avoid the confusion of a `default-features = false` with no effect. Cargo has since given it the effect: on Rust 1.99, in 2024, the member's `false` is honoured. So moving a member to 2024 can drop features it used to get. To be sure either way, set `default-features = false` on the workspace's declaration, and let each member turn on the features it needs.

## rustdoc: merged doctests

`sums` has two documentation tests, run as 2024 and as 2021:

```console runnable
$ cat src/lib.rs
/// Adds two numbers.
///
/// ```
/// assert_eq!(sums::add(1, 2), 3);
/// ```
pub fn add(a: u64, b: u64) -> u64 {
    a + b
}

/// Subtracts b from a.
///
/// ```
/// assert_eq!(sums::sub(5, 2), 3);
/// ```
pub fn sub(a: u64, b: u64) -> u64 {
    a - b
}
$ cargo test -q --doc 2>&1 | grep -v -E '^\s*$'
running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.12s; merged doctests compilation took 0.12s
$ cargo test -q --doc 2>&1 | grep -v -E '^\s*$'
running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.07s
```

- Both pass, but 2024 has a line more: `all doctests ran in 0.12s; merged doctests compilation took 0.12s`. In 2024, rustdoc compiles the doctests into one program, each test a function in it, instead of one program each, which is slow when there are hundreds. The guide: "The tests still run in independent processes as they did before, so any global state (like global statics) should still continue to work correctly."
- Some doctests can't be merged. rustdoc keeps one apart when it uses `compile_fail`, an edition tag, a global attribute like `#[global_allocator]`, a crate attribute like `#![feature(...)]`, or a macro with `$crate`. Others, like a test that checks its own line number with `std::panic::Location`, need the `standalone_crate` tag, which rustdoc can't work out by itself.
- One more rustdoc change: a doctest in a Markdown file pulled in with `#[doc = include_str!(…)]`, whose code uses `include!` or `include_str!`, now resolves those paths from the Markdown file, not the Rust file.

## rustfmt: the style edition

rustfmt's output for an edition follows that edition's Style Guide, its *style edition*. Rust 2024's sorts differently:

```console runnable
$ cat sorted.rs
use std::io::{Write, Read, stdout, self};
use std::num::{NonZeroU32, NonZeroU16, NonZeroU8, NonZeroU64};
use crate::words::{zebra, r#type, sort, apple};
$ rustfmt --edition 2021 --emit stdout sorted.rs
/home/learner/lab/e2024/sorted.rs:

use crate::words::{apple, r#type, sort, zebra};
use std::io::{self, stdout, Read, Write};
use std::num::{NonZeroU16, NonZeroU32, NonZeroU64, NonZeroU8};
$ rustfmt --edition 2024 --emit stdout sorted.rs
/home/learner/lab/e2024/sorted.rs:

use crate::words::{apple, sort, r#type, zebra};
use std::io::{self, Read, Write, stdout};
use std::num::{NonZeroU8, NonZeroU16, NonZeroU32, NonZeroU64};
$ rustfmt --edition 2024 --style-edition 2021 --emit stdout sorted.rs
/home/learner/lab/e2024/sorted.rs:

use crate::words::{apple, r#type, sort, zebra};
use std::io::{self, stdout, Read, Write};
use std::num::{NonZeroU16, NonZeroU32, NonZeroU64, NonZeroU8};
```

- `--emit stdout` prints the formatted file, and leaves it alone. `--edition` sets both the edition the code is parsed as and, by default, the style edition.
- 2021 sorts "ASCIIbetical", as the guide calls it, character by character: `NonZeroU16` before `NonZeroU8`, since `1` is before `8`. In a list it puts `self` first, then lowercase names, then capitalized ones: `self, stdout, Read, Write`. rustfmt also sorted the lines, `crate::` before `std::`.
- 2024 uses "a version-sort like algorithm that compares Unicode characters lexicographically and provides better results in ASCII digit comparisons." Numbers in names compare by value, so `NonZeroU8` comes first. Letters compare as characters, and capitals come before lowercase in Unicode: `self, Read, Write, stdout`.
- 2024 also sorts a raw identifier by its name, without the `r#`: `sort` before `r#type`, since `s` is before `t`. 2021 put `r#type` before `sort`, by its `r`.
- `--style-edition 2021` with `--edition 2024` parses as 2024 and formats as 2021. In a project, `style_edition = "2024"` in `rustfmt.toml` says the same. `cargo fmt` takes the edition from `Cargo.toml`, but an editor that runs `rustfmt` directly may not: the guide recommends a `rustfmt.toml` with the project's `style_edition`, for "editor format-on-save".
- The 2024 style has a list of other fixes too, from comment alignment to closures with a `loop` body: the guide's "Rustfmt: Formatting fixes" page shows each.

`edition = "2024"` brings one more Cargo change: resolver 3, which picks dependency versions that fit the package's `rust-version`. That's the subject of the lesson on MSRV, after the next one, which moves a whole crate with `cargo fix --edition`.

## Check yourself

```quiz
id: precise-capture
question: "In Rust 2024, `fn size(text: &str) -> impl Fn() -> usize { let n = text.len(); move || n }`. A caller keeps the closure after `text` is dropped, and gets `E0597`. What fixes it?"
options:
  - text: "`-> impl Fn() -> usize + use<>`: the type captures nothing, so it doesn't hold on to `text`'s lifetime"
    correct: true
  - text: "`-> impl Fn() -> usize + '_`"
    why: "That says the type outlives the anonymous lifetime, and still captures it. 2024 already captures it: the problem is capturing it at all."
  - text: "Moving the crate back to 2021 is the only way"
    why: "`use<..>` bounds work in every edition since Rust 1.82, and say exactly what the type captures."
explain: "In 2024, a returned `impl Trait` captures every generic parameter in scope, lifetimes included, unless a `use<..>` bound lists them. `counter.rs` needed `use<>` the same way."
```

```quiz
id: if-let-scope
question: "`if let Some(n) = *cache.borrow() { … } else { *cache.borrow_mut() = Some(42); }` with an empty `RefCell` cache. What happens in 2021, and in 2024?"
options:
  - text: "2021 panics with `RefCell already borrowed` in the `else` branch. 2024 fills the cache"
    correct: true
  - text: "Both fill the cache: the `else` branch doesn't use the borrow"
    why: "In 2021 the `Ref` from the condition lived until the end of the whole `if let … else`, so it was still alive in `else`."
  - text: "Both refuse to compile it: a `RefCell` can't be borrowed twice"
    why: "`RefCell` checks borrows at run time, not at compile time. 2021 compiles it, and panics when it runs."
explain: "2024 drops the temporaries of an `if let` condition before the `else` branch. The `Ref` still lives through the `Some` branch."
```

```quiz
id: let-chains
question: "Which of these conditions does Rust 2024 accept, and Rust 2021 reject?"
options:
  - text: "`if let Some(a) = x && let Some(b) = y && a < b`"
    correct: true
  - text: "`if let Some(a) = x || let Some(a) = y`"
    why: "No edition allows it: \"The let expressions still have to appear at the top level\", in a chain of `&&`."
  - text: "`if let Some(a) = x { if a < 3 { … } }`"
    why: "Nested `if let`s work in every edition: they're what a let chain replaces."
explain: "2021: `let chains are only allowed in Rust 2024 or later`. The chain runs its block when every `let` matches and every `bool` is true."
```

```quiz
id: mut-binding
question: "`let [x, mut y] = &[1, 2];` builds in 2021, and fails in 2024. What does the 2024 version with the same types look like?"
options:
  - text: "`let &[ref x, mut y] = &[1, 2];`"
    correct: true
  - text: "`let [x, y] = &[1, 2];` and then `let mut y = y;`"
    why: "Here `y` would be `&i32`, a reference. In 2021, `mut y` reset the binding mode, so `y` was an `i32` copy."
  - text: "`let [ref x, mut y] = &[1, 2];`"
    why: "Still a non-reference pattern on a reference, so the default binding mode is `ref`, and 2024 refuses `mut` and `ref` there."
explain: "`&` matches the reference itself, so the rest of the pattern is fully explicit, and `ref` and `mut` are allowed. The types are the same as 2021's: `x: &i32`, `y: i32`."
```

```quiz
id: unsafe-attributes
question: "Moving to 2024, which attribute has to be written `#[unsafe(…)]`?"
options:
  - text: "`#[no_mangle]`, like `#[export_name]` and `#[link_section]`"
    correct: true
  - text: "`#[inline]`"
    why: "`inline` is a hint. It can't break anything, so it isn't on the list."
  - text: "`#[deprecated]`"
    why: "It only adds a warning for the item's users."
explain: "Each of the three can make two symbols clash, or put code where it doesn't belong, which the compiler can't check. The `unsafe` is the author's promise that they don't."
```

```quiz
id: never-fallback
question: "`fn parsed<T: Default>() -> Result<T, String>`, called as `parsed()?;`. Why does 2024 say `the trait bound !: Default is not satisfied`?"
options:
  - text: "Nothing decides `T`, so it falls back, and 2024's fallback is `!`, which isn't `Default`. `parsed::<()>()?` names it"
    correct: true
  - text: "`?` can't be used on a generic function's result in 2024"
    why: "`?` works as it did. The question is only which `T` the call uses."
  - text: "2024 removed `Default` for `()`"
    why: "`()` still implements `Default`. 2021 used it because `()` was the fallback."
explain: "Rust 1.99 already denies the 2021 code, with `dependency_on_unit_never_type_fallback`, and the `help` writes `parsed::<()>()?`."
```

```quiz
id: expr-fragment
question: "A macro has the rules `($e:expr)` and then `(const $e:expr)`. Moved to 2024, `which!(const { 1 + 1 })` takes the first rule instead of the second. What keeps the 2021 behaviour?"
options:
  - text: "`$e:expr_2021` in the first rule"
    correct: true
  - text: "Calling the macro from a 2021 crate"
    why: "The crate that defines the macro decides how its fragments match, not the crate that calls it."
  - text: "Nothing: 2024 matches the rules from the last one up"
    why: "Rules still match in order. What changed is that `expr` now matches `const { … }` and `_`."
explain: "`expr_2021` matches what `expr` matched before 2024. The guide suggests keeping `expr` in most macros, after checking which other rules a `const` or `_` could reach."
```

```quiz
id: cargo-keys
question: "A Rust 2021 package's `Cargo.toml` has a `[dev_dependencies]` table. What happens when it moves to 2024?"
options:
  - text: "Cargo refuses the manifest: `dev_dependencies` is unsupported as of 2024, and `dev-dependencies` is the name"
    correct: true
  - text: "It works, with the same warning as in 2021"
    why: "The 2021 warning says it \"will not work in the 2024 edition\", and 2024 makes it an error."
  - text: "Cargo renames the table itself"
    why: "`cargo build` doesn't edit the manifest. `cargo fix --edition` would."
explain: "2024 kept one spelling for each key: `[package]`, and `default-features`, `crate-type`, `proc-macro`, `dev-dependencies` and `build-dependencies`, with `-`."
```

```command
id: style-2021
question: "In `~/lab/e2024`, print `sorted.rs` formatted in the 2021 style, with the code read as Rust 2024, without changing the file."
accept: [rustfmt --edition 2024 --style-edition 2021 --emit stdout sorted.rs]
pattern: '^rustfmt(?=.* --edition(=| )2024( |$))(?=.* --style-edition(=| )2021( |$))(?=.* --emit(=| )stdout( |$))(?=.* sorted\.rs( |$))( (--edition(=| )2024|--style-edition(=| )2021|--emit(=| )stdout|sorted\.rs)){4}$'
placeholder: rustfmt …
```

## Practice

```task
id: meter
title: A 2021 library in Rust 2024
goal: |
  `~/lab/meter` is a Rust 2021 library for the readings of a meter:

      pub fn gap(a: i32, b: i32) -> i32
      pub extern "C" fn meter_gap(a: i32, b: i32) -> i32
      pub fn record(reading: i32) -> usize
      pub fn spread(pair: &[i32; 2]) -> (i32, i32)
      pub fn counter(readings: &[i32]) -> impl Fn() -> usize
      pub fn text_counter(text: &str) -> impl Fn() -> usize

  Each function's documentation says what it does, and it does it, in 2021. `gap` asks C's `abs` for the distance between two readings, `meter_gap` exports `gap` to C programs under that name, and `record` keeps every reading in a global log. The closures from `counter` and `text_counter` can be kept after the readings or the text they were made from are gone.

  Move the library to Rust 2024, in `Cargo.toml`, and change the code so that it builds, and everything works as it did in 2021. Keep calling C's `abs`, and leave no `static mut` in the library.
hints:
  - "Change the edition first, and `cargo build`: each error is one of the lesson's 2024 changes. Some only show up once the earlier ones are fixed."
  - "`LOG` can't be a `static mut` that's borrowed. A plain `static` with interior mutability can: `std::sync::Mutex::new` is a `const fn`."
  - "`text_counter` returns `counter(&readings)`, and `readings` is its own local. In 2024, what does `counter`'s return type capture?"
  - "A test keeps `text_counter`'s closure after the `String` it was made from is dropped, too."
folder: /home/learner/lab/meter
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/meter/Cargo.toml ]; then
    pkg /home/learner/lab/meter 2021
    cat > /home/learner/lab/meter/src/lib.rs <<'RS'
  //! Readings from a meter.

  extern "C" {
      fn abs(x: i32) -> i32;
  }

  static mut LOG: Vec<i32> = Vec::new();

  /// How far apart two readings are.
  pub fn gap(a: i32, b: i32) -> i32 {
      unsafe { abs(a - b) }
  }

  /// `gap`, for C programs.
  #[no_mangle]
  pub extern "C" fn meter_gap(a: i32, b: i32) -> i32 {
      gap(a, b)
  }

  /// Records a reading. Returns how many readings have been recorded, this one included.
  pub fn record(reading: i32) -> usize {
      unsafe {
          LOG.push(reading);
          LOG.len()
      }
  }

  /// The first reading of a pair, and how far the second one is above it.
  pub fn spread(pair: &[i32; 2]) -> (i32, i32) {
      let [first, mut second] = pair;
      second -= *first;
      (*first, second)
  }

  /// A closure that returns how many readings `readings` has.
  pub fn counter(readings: &[i32]) -> impl Fn() -> usize {
      let n = readings.len();
      move || n
  }

  /// A counter for the readings in `text`: whole numbers, separated by spaces.
  pub fn text_counter(text: &str) -> impl Fn() -> usize {
      let readings: Vec<i32> = text
          .split_whitespace()
          .filter_map(|word| word.parse().ok())
          .collect();
      counter(&readings)
  }
  RS
  fi
checks:
  - name: The library does what it did in 2021
    run: |
      sy-test /home/learner/lab/meter <<'RS'
      use meter::{counter, gap, meter_gap, record, spread, text_counter};

      #[test]
      fn gaps() {
          assert_eq!(gap(3, 10), 7);
          assert_eq!(gap(10, 3), 7);
          assert_eq!(meter_gap(-4, 4), 8);
      }

      #[test]
      fn records() {
          let start = record(1);
          assert_eq!(record(2), start + 1);
          assert_eq!(record(3), start + 2);
      }

      #[test]
      fn spreads() {
          assert_eq!(spread(&[3, 10]), (3, 7));
          assert_eq!(spread(&[5, 5]), (5, 0));
      }

      #[test]
      fn counters_outlive_what_they_count() {
          let count = {
              let readings = vec![4, 8, 15];
              counter(&readings)
          };
          assert_eq!(count(), 3);
          let from_text = {
              let text = String::from("16 23 x 42");
              text_counter(&text)
          };
          assert_eq!(from_text(), 3);
      }
      RS
    expect: ok
    timeout: 180
  - name: meter is in Rust 2024
    run: |
      cd /home/learner/lab/meter
      cargo metadata -q --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"' | sort -u | tr -d '"'
    expect: "edition:2024"
    timeout: 60
  - name: abs comes from C, and there's no static mut
    run: |
      cd /home/learner/lab/meter
      echo "abs=$(grep -c -E 'fn abs\(x: i32\) -> i32;' src/lib.rs) static_mut=$(grep -c -E 'static[[:space:]]+mut[[:space:]]' src/lib.rs)"
    expect: "abs=1 static_mut=0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/meter
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/meter
  sed -i 's/^edition = "2021"$/edition = "2024"/' Cargo.toml
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  for old, new in [
      ("//! Readings from a meter.\n", "//! Readings from a meter.\n\nuse std::sync::Mutex;\n"),
      ('extern "C" {', 'unsafe extern "C" {'),
      ("static mut LOG: Vec<i32> = Vec::new();", "static LOG: Mutex<Vec<i32>> = Mutex::new(Vec::new());"),
      ("#[no_mangle]", "#[unsafe(no_mangle)]"),
      ("    unsafe {\n        LOG.push(reading);\n        LOG.len()\n    }",
       "    let mut log = LOG.lock().unwrap();\n    log.push(reading);\n    log.len()"),
      ("    let [first, mut second] = pair;\n    second -= *first;\n    (*first, second)",
       "    let &[first, mut second] = pair;\n    second -= first;\n    (first, second)"),
      ("pub fn counter(readings: &[i32]) -> impl Fn() -> usize {",
       "pub fn counter(readings: &[i32]) -> impl Fn() -> usize + use<> {"),
      ("pub fn text_counter(text: &str) -> impl Fn() -> usize {",
       "pub fn text_counter(text: &str) -> impl Fn() -> usize + use<> {"),
  ]:
      assert t.count(old) == 1, old
      t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: glean
title: What a returned iterator holds on to
goal: |
  `~/lab/glean` is a Rust 2024 library, with nothing in it yet. Write three functions in `src/lib.rs`:

      pub fn longer<'w>(words: &'w [String], than: &str) -> impl Iterator<Item = &'w str>
      pub fn tally(words: &[String]) -> impl Fn(&str) -> usize
      pub fn cycle<T: Clone>(items: &[T], count: usize) -> impl Iterator<Item = T>

  - `longer` yields the words of `words` that are longer than `than`, in bytes, in order. A caller may keep the iterator after `than` is gone: `longer(&words, &String::from("abc"))` makes a `String` that's dropped at the end of the statement. The iterator still borrows `words`.
  - `tally` returns a closure that counts how many of `words` are equal to its argument. A caller may keep the closure after `words` is gone.
  - `cycle` yields the first `count` items of `items` repeated over and over: `cycle(&[1, 2, 3], 7)` yields `1, 2, 3, 1, 2, 3, 1`, and an empty `items` yields nothing. A caller may keep the iterator after `items` is gone.

  The return types can have more after them, but each must still be an `impl Iterator` or `impl Fn` with these items, and the library must stay in Rust 2024.
hints:
  - "In 2024 each return type captures every generic parameter in scope: the lifetimes of `words` and `than`, and `T`. A `use<..>` bound after the type lists what it captures instead."
  - "`use<'w>` for `longer`, and copy what the iterator needs from `than` into the closure: its length."
  - "A closure that outlives `words` can't borrow them: it needs its own copy, `words.to_vec()`, and `use<>`. `cycle` the same way, but a type parameter has to stay in the list: `use<T>`."
  - "Clippy's `unnecessary_to_owned` may suggest `items.iter().cloned()` for `items.to_vec().into_iter()`. That iterator would borrow `items` again: give the copy a name first, `let items = items.to_vec();`, and Clippy leaves it."
folder: /home/learner/lab/glean
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/glean/Cargo.toml ]; then
    pkg /home/learner/lab/glean 2024
    cat > /home/learner/lab/glean/src/lib.rs <<'RS'
  //! Words, and what they hold on to.
  RS
  fi
checks:
  - name: The iterators and the closure outlive what they were made from
    run: |
      sy-test /home/learner/lab/glean <<'RS'
      use glean::{cycle, longer, tally};

      fn owned(words: &[&str]) -> Vec<String> {
          words.iter().map(|w| w.to_string()).collect()
      }

      #[test]
      fn longer_outlives_than() {
          let words = owned(&["a", "abcd", "xyz", "hello"]);
          let found = longer(&words, &String::from("abc"));
          assert_eq!(found.collect::<Vec<&str>>(), ["abcd", "hello"]);
          assert_eq!(longer(&words, "").count(), 4);
          assert_eq!(longer(&words, "hello").count(), 0);
      }

      #[test]
      fn tally_outlives_words() {
          let count = {
              let words = owned(&["red", "blue", "red"]);
              tally(&words)
          };
          assert_eq!(count("red"), 2);
          assert_eq!(count("blue"), 1);
          assert_eq!(count("green"), 0);
      }

      #[test]
      fn cycle_outlives_items() {
          let numbers = {
              let items = vec![1, 2, 3];
              cycle(&items, 7)
          };
          assert_eq!(numbers.collect::<Vec<i32>>(), [1, 2, 3, 1, 2, 3, 1]);
          let names = {
              let items = owned(&["x"]);
              cycle(&items, 2)
          };
          assert_eq!(names.collect::<Vec<String>>(), ["x", "x"]);
          assert_eq!(cycle::<u8>(&[], 3).count(), 0);
          assert_eq!(cycle(&[9], 0).count(), 0);
      }
      RS
    expect: ok
    timeout: 180
  - name: glean is in Rust 2024
    run: |
      cd /home/learner/lab/glean
      cargo metadata -q --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"' | sort -u | tr -d '"'
    expect: "edition:2024"
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/glean
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/glean
  cat > src/lib.rs <<'RS'
  //! Words, and what they hold on to.

  /// The words of `words` longer than `than`, in bytes, in order.
  pub fn longer<'w>(words: &'w [String], than: &str) -> impl Iterator<Item = &'w str> + use<'w> {
      let min = than.len();
      words
          .iter()
          .map(String::as_str)
          .filter(move |word| word.len() > min)
  }

  /// A closure that counts how many of `words` are equal to its argument.
  pub fn tally(words: &[String]) -> impl Fn(&str) -> usize + use<> {
      let words = words.to_vec();
      move |word: &str| words.iter().filter(|w| w.as_str() == word).count()
  }

  /// The first `count` items of `items`, repeated over and over.
  pub fn cycle<T: Clone>(items: &[T], count: usize) -> impl Iterator<Item = T> + use<T> {
      let items = items.to_vec();
      items.into_iter().cycle().take(count)
  }
  RS
  cargo build
```
