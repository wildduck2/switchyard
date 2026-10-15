---
id: impl-trait-captures
title: "impl Trait captures"
summary: "A function that returns `impl Trait` hides the type it returns, and the hidden type may use only the generic parameters the `impl Trait` captures. This lesson watches the 2021 edition leave out a lifetime that a function needs, and the 2024 edition capture one that a function doesn't need, which keeps an argument borrowed. It narrows the captures with `use<..>`, finds what that bound can't leave out, does the same in a trait, and migrates a package with `cargo fix --edition`."
minutes: 45
objectives:
  - "Say which generic parameters a return-position `impl Trait` captures, in the 2021 and the 2024 editions"
  - "Narrow what it captures with a `use<..>` bound, and know what the bound must still name"
  - "Return an `impl Trait` from a trait method without keeping `self` borrowed"
  - "Migrate with `cargo fix --edition`, and drop the outlives trick that 2021 needed"
sources:
  - title: "The Rust Reference, Impl trait type"
    url: https://doc.rust-lang.org/reference/types/impl-trait.html
  - title: "The Rust Edition Guide, RPIT lifetime capture rules"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rpit-lifetime-capture.html
resources:
  - title: "Changes to `impl Trait` in Rust 2024"
    url: https://blog.rust-lang.org/2024/09/05/impl-trait-capture-rules/
    kind: article
    note: "The Rust blog's explanation of the 2024 rule: the usability problems of the old one, and why capturing every lifetime was chosen."
---

## What impl Trait hides

A function can name a trait as its return type and keep the type itself to itself. The Reference: "Functions can use impl Trait to return an abstract return type. These types stand in for another concrete type where the caller may only use the methods declared by the specified Trait." `~/lab/captures` is a binary for trying it:

```console runnable
$ cargo new captures
    Creating binary (application) `captures` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths(text: &str) -> impl Iterator<Item = usize> {
    text.split_whitespace().map(str::len)
}

fn main() {
    let text = String::from("the quick brown fox");
    let lens: Vec<usize> = lengths(&text).collect();
    println!("{lens:?}");
}
$ cargo run -q
[3, 5, 5, 3]
```

- `lengths` returns `impl Iterator<Item = usize>`. The type it really returns is a `Map` around a `SplitWhitespace`, which the next error names. The caller can only use it as an iterator of `usize`s: `[3, 5, 5, 3]`.
- That hidden type borrows `text`: `SplitWhitespace` reads the string as it goes. So it uses the lifetime of the `&str` argument.

A hidden type can't use every generic parameter in sight: "For this concrete type to use a generic parameter, that generic parameter must be captured by the abstract type." The Reference's rule: "Return-position impl Trait abstract types automatically capture all in-scope generic parameters, including generic type, const, and lifetime parameters". That's the 2024 edition's rule, the one `cargo new` uses.

## In 2021

The 2021 edition captured fewer:

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo build -q
error[E0700]: hidden type for `impl Iterator<Item = usize>` captures lifetime that does not appear in bounds
 --> src/main.rs:3:5
  |
2 | fn lengths(text: &str) -> impl Iterator<Item = usize> {
  |                  ----     --------------------------- opaque type defined here
  |                  |
  |                  hidden type `Map<SplitWhitespace<'_>, _>` captures the anonymous lifetime defined here
3 |     text.split_whitespace().map(str::len)
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
help: add a `use<...>` bound to explicitly capture `'_`
  |
2 | fn lengths(text: &str) -> impl Iterator<Item = usize> + use<'_> {
  |                                                       +++++++++

For more information about this error, try `rustc --explain E0700`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- E0700: "hidden type for `impl Iterator<Item = usize>` captures lifetime that does not appear in bounds". The hidden type is `Map<SplitWhitespace<'_>, _>`, and its `'_` is the lifetime of `text`.
- The Reference's note on the 2024 change: "Before the 2024 edition, on free functions and on associated functions and methods of inherent impls, generic lifetime parameters that do not appear in the bounds of the abstract return type are not automatically captured." `impl Iterator<Item = usize>` mentions no lifetime, so in 2021 it captures none.
- The help names the fix: "add a `use<...>` bound to explicitly capture `'_`".

```console runnable
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths(text: &str) -> impl Iterator<Item = usize> + use<'_> {
    text.split_whitespace().map(str::len)
}

fn main() {
    let text = String::from("the quick brown fox");
    let lens: Vec<usize> = lengths(&text).collect();
    println!("{lens:?}");
}
$ cargo run -q
[3, 5, 5, 3]
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- `+ use<'_>` lists what the `impl Iterator` captures: the elided lifetime of `text`. It compiles in 2021, and in every edition since Rust 1.82, which added the bound.
- Before 1.82, 2021 code wrote `+ '_` or `+ 'a` instead, an "outlives" bound, which captures the lifetime because it names it. The end of this lesson comes back to it.

The rest of the lesson is in 2024 again.

## Captured is borrowed

A captured lifetime means the result may borrow what that lifetime borrows, and the caller is checked as if it does:

```console runnable
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths(text: &str) -> impl Iterator<Item = usize> {
    text.split_whitespace().map(str::len)
}

fn main() {
    let mut text = String::from("the quick brown fox");
    let lens = lengths(&text);
    text.push_str(" jumps");
    println!("{:?}", lens.collect::<Vec<_>>());
}
$ cargo build -q
error[E0502]: cannot borrow `text` as mutable because it is also borrowed as immutable
  --> src/main.rs:9:5
   |
 8 |     let lens = lengths(&text);
   |                        ----- immutable borrow occurs here
 9 |     text.push_str(" jumps");
   |     ^^^^^^^^^^^^^^^^^^^^^^^ mutable borrow occurs here
10 |     println!("{:?}", lens.collect::<Vec<_>>());
   |                      ---- immutable borrow later used here
   |
note: this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules
  --> src/main.rs:8:16
   |
 8 |     let lens = lengths(&text);
   |                ^^^^^^^^^^^^^^
help: use the precise capturing `use<...>` syntax to make the captures explicit
   |
 2 | fn lengths(text: &str) -> impl Iterator<Item = usize> + use<> {
   |                                                       +++++++

For more information about this error, try `rustc --explain E0502`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `lens` holds the iterator, which captures the lifetime of `&text`. So `text` stays borrowed while `lens` is used, and `push_str` is E0502, "cannot borrow `text` as mutable because it is also borrowed as immutable".
- Here that's right: the iterator reads `text`, and changing the string under it would be a bug.
- The note is a guess: "this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules", and the help suggests `+ use<>`, capturing nothing. For `lengths` that's wrong, as a section below shows.

## Capturing too much

2024 captures a lifetime even when the hidden type has no use for it:

```console runnable
$ cat src/main.rs
/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> {
    0..items.len()
}

fn main() {
    let mut data = vec![10, 20, 30];
    let idx = indices(&data);
    data.push(40);
    for i in idx {
        println!("{i}: {}", data[i]);
    }
}
$ cargo build -q
error[E0502]: cannot borrow `data` as mutable because it is also borrowed as immutable
  --> src/main.rs:9:5
   |
 8 |     let idx = indices(&data);
   |                       ----- immutable borrow occurs here
 9 |     data.push(40);
   |     ^^^^^^^^^^^^^ mutable borrow occurs here
10 |     for i in idx {
   |              --- immutable borrow later used here
   |
note: this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules
  --> src/main.rs:8:15
   |
 8 |     let idx = indices(&data);
   |               ^^^^^^^^^^^^^^
help: use the precise capturing `use<...>` syntax to make the captures explicit
   |
 2 | fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> + use<T> {
   |                                                           ++++++++

For more information about this error, try `rustc --explain E0502`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `indices` returns `0..items.len()`, a `Range<usize>`. It borrows nothing: the length is read once, as the function runs.
- But the `impl Iterator` captures the lifetime of `items`, and the caller is checked against the signature, not the body. `data` stays borrowed while `idx` is used: E0502 at `data.push(40)`.
- This time the note's guess is right, and the help writes the bound: `+ use<T>`.

The same program in 2021:

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo run -q
0: 10
1: 20
2: 30
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- 2021 doesn't capture the lifetime, so `data` isn't borrowed after the call, and `push` compiles.
- `idx` is `0..3`, made before the push, so the loop prints 3 of the 4 numbers.

The Edition Guide: "In Rust 2021 and earlier editions, when the use<..> bound is not present, generic lifetime parameters are only captured when they appear syntactically within a bound in RPIT opaque types in the signature of bare functions and associated functions and methods within inherent impls. However, starting in Rust 2024, these in-scope generic lifetime parameters are unconditionally captured." The 2021 rule got `lengths` wrong, and 2024's gets `indices` wrong. The Rust blog post on the change, this lesson's resource, says why 2024 chose its default: "Surveys of major codebases (both the compiler and crates on crates.io) found that the vast majority of return-position impl trait values need to use lifetimes, so the default behavior of not capturing is not helpful." A lifetime that's captured and not used yet also leaves the function room to change: "It means you can modify the definition of indices() later so that it actually does include slice in the result." And `async fn` and `impl Trait` in traits already captured every lifetime, in every edition.

## use<..>

A `use<..>` bound says exactly what's captured. The Reference: "If present, only the generic parameters listed in the use<..> bound will be captured."

```console runnable
$ cat src/main.rs
/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> + use<T> {
    0..items.len()
}

fn main() {
    let mut data = vec![10, 20, 30];
    let idx = indices(&data);
    data.push(40);
    for i in idx {
        println!("{i}: {}", data[i]);
    }
}
$ cargo run -q
0: 10
1: 20
2: 30
```

- `+ use<T>` captures the type parameter `T` and no lifetime. The caller's borrow of `data` ends at the call, and `push` compiles: the same output as in 2021.
- `T` must be in the list, which a later section comes to.

The bound is checked against the hidden type. The help's `use<>` for `lengths`:

```console runnable
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths(text: &str) -> impl Iterator<Item = usize> + use<> {
    text.split_whitespace().map(str::len)
}

fn main() {
    let text = String::from("the quick brown fox");
    let lens: Vec<usize> = lengths(&text).collect();
    println!("{lens:?}");
}
$ cargo build -q
error[E0700]: hidden type for `impl Iterator<Item = usize>` captures lifetime that does not appear in bounds
 --> src/main.rs:3:5
  |
2 | fn lengths(text: &str) -> impl Iterator<Item = usize> + use<> {
  |                  ----     ----------------------------------- opaque type defined here
  |                  |
  |                  hidden type `Map<SplitWhitespace<'_>, _>` captures the anonymous lifetime defined here
3 |     text.split_whitespace().map(str::len)
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
help: add `'_` to the `use<...>` bound to explicitly capture it
  |
2 | fn lengths(text: &str) -> impl Iterator<Item = usize> + use<'_> {
  |                                                             ++

For more information about this error, try `rustc --explain E0700`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- E0700 again: the hidden type uses the lifetime of `text`, and `use<>` didn't capture it. This time the help says to add `'_` to the list.
- So a `use<..>` can only leave out what the function really doesn't use. If the compiler accepts it, callers may count on it.

## Sending it to a thread

A captured lifetime also keeps the result from being `'static`, which `thread::spawn` needs:

```console runnable
$ cat src/main.rs
use std::thread;

/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> {
    0..items.len()
}

fn main() {
    let data = vec![10, 20, 30];
    let idx = indices(&data);
    let total = thread::spawn(move || idx.sum::<usize>());
    println!("{}", total.join().unwrap());
}
$ cargo build -q
error[E0597]: `data` does not live long enough
   --> src/main.rs:10:23
    |
  9 |     let data = vec![10, 20, 30];
    |         ---- binding `data` declared here
 10 |     let idx = indices(&data);
    |                       ^^^^^ borrowed value does not live long enough
 11 |     let total = thread::spawn(move || idx.sum::<usize>());
    |                 ----------------------------------------- argument requires that `data` is borrowed for `'static`
 12 |     println!("{}", total.join().unwrap());
 13 | }
    | - `data` dropped here while still borrowed
    |
note: requirement that the value outlives `'static` introduced here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:15
    |
128 |     F: Send + 'static,
    |               ^^^^^^^
note: this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules
   --> src/main.rs:10:15
    |
 10 |     let idx = indices(&data);
    |               ^^^^^^^^^^^^^^
help: use the precise capturing `use<...>` syntax to make the captures explicit
    |
  4 | fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> + use<T> {
    |                                                           ++++++++

For more information about this error, try `rustc --explain E0597`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `idx` captures the lifetime of `&data`, and the closure that moves it into the thread must be `'static`: E0597, "`data` does not live long enough", and "argument requires that `data` is borrowed for `'static`".
- The note points at where `'static` comes from: `F: Send + 'static`, in the signature of `spawn`.

```console runnable
$ cat src/main.rs
use std::thread;

/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> + use<T> {
    0..items.len()
}

fn main() {
    let data = vec![10, 20, 30];
    let idx = indices(&data);
    let total = thread::spawn(move || idx.sum::<usize>());
    println!("{}", total.join().unwrap());
}
$ cargo run -q
3
```

- With `+ use<T>`, `idx` captures only `T`, here `i32`, which is `'static`, so `idx` is too. The thread sums 0, 1 and 2: 3.

The first task of this lesson is a method like this, whose iterator a caller wants to keep while it changes the struct, and to send to a thread.

## What use<..> must name

A `use<..>` bound can leave out lifetimes, but not type parameters. The Reference: "all in-scope type and const generic parameters must be included". In a method, the `impl`'s parameters are in scope too:

```console runnable
$ cat src/main.rs
struct Grid<T> {
    cells: Vec<T>,
    width: usize,
}

impl<T> Grid<T> {
    /// The index of each row.
    fn rows(&self) -> impl Iterator<Item = usize> + use<> {
        0..self.cells.len() / self.width
    }
}

fn main() {
    let mut grid = Grid {
        cells: vec!['.'; 6],
        width: 3,
    };
    for row in grid.rows() {
        grid.cells[row * grid.width] = '#';
    }
    println!("{}", grid.cells.iter().collect::<String>());
}
$ cargo build -q
error: `impl Trait` must mention all type parameters in scope in `use<...>`
 --> src/main.rs:8:23
  |
6 | impl<T> Grid<T> {
  |      - type parameter is implicitly captured by this `impl Trait`
7 |     /// The index of each row.
8 |     fn rows(&self) -> impl Iterator<Item = usize> + use<> {
  |                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: currently, all type parameters are required to be mentioned in the precise captures list

error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `rows` is a method of `impl<T> Grid<T>`, so `T` is in scope, though `rows` doesn't use it. The Edition Guide: "Generic parameters from an outer impl are considered to be in scope when deciding what is implicitly captured."
- The error: "`impl Trait` must mention all type parameters in scope in `use<...>`", with the note "currently, all type parameters are required to be mentioned in the precise captures list".

```console runnable
$ cat src/main.rs
struct Grid<T> {
    cells: Vec<T>,
    width: usize,
}

impl<T> Grid<T> {
    /// The index of each row.
    fn rows(&self) -> impl Iterator<Item = usize> + use<T> {
        0..self.cells.len() / self.width
    }
}

fn main() {
    let mut grid = Grid {
        cells: vec!['.'; 6],
        width: 3,
    };
    for row in grid.rows() {
        grid.cells[row * grid.width] = '#';
    }
    println!("{}", grid.cells.iter().collect::<String>());
}
$ cargo run -q
#..#..
```

- `+ use<T>` captures `T`, and not the lifetime of `&self`. The loop changes `grid.cells` while it goes through `grid.rows()`, and marks the first cell of each row: `#..#..`.

An `impl Trait` argument is an anonymous type parameter, which can't be named in the list:

```console runnable
$ cat src/main.rs
/// The indices of `items`, in order.
fn indices(items: &[impl Copy]) -> impl Iterator<Item = usize> + use<> {
    0..items.len()
}

fn main() {
    let mut data = vec![10, 20, 30];
    let idx = indices(&data);
    data.push(40);
    println!("{:?}", idx.collect::<Vec<_>>());
}
$ cargo build -q
error: `impl Trait` must mention all type parameters in scope in `use<...>`
 --> src/main.rs:2:36
  |
2 | fn indices(items: &[impl Copy]) -> impl Iterator<Item = usize> + use<> {
  |                     ---------      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |                     |
  |                     type parameter is implicitly captured by this `impl Trait`
  |
  = note: currently, all type parameters are required to be mentioned in the precise captures list

error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `&[impl Copy]` makes a type parameter with no name, and it's in scope for the return type. The same error, pointing at it.
- The Reference: "Because all in-scope type parameters must be included by name, a use<..> bound may not be used in the signature of items that use argument-position impl Trait, as those items have anonymous type parameters in scope." The fix is to name it, `fn indices<T: Copy>(items: &[T]) -> ... + use<T>`, which lets callers write `indices::<u8>` too.

## In traits

An `impl Trait` in a trait method captures every lifetime in scope, in every edition:

```console runnable
$ cat src/main.rs
trait Source {
    /// The ids this source has, from 0.
    fn ids(&self) -> impl Iterator<Item = u32>;
}

struct Counter {
    count: u32,
}

impl Source for Counter {
    fn ids(&self) -> impl Iterator<Item = u32> {
        0..self.count
    }
}

fn main() {
    let mut counter = Counter { count: 3 };
    let ids = counter.ids();
    counter.count = 10;
    println!("{:?}, count now {}", ids.collect::<Vec<_>>(), counter.count);
}
$ cargo build -q
error[E0506]: cannot assign to `counter.count` because it is borrowed
  --> src/main.rs:19:5
   |
18 |     let ids = counter.ids();
   |               ------- `counter.count` is borrowed here
19 |     counter.count = 10;
   |     ^^^^^^^^^^^^^^^^^^ `counter.count` is assigned to here but it was already borrowed
20 |     println!("{:?}, count now {}", ids.collect::<Vec<_>>(), counter.count);
   |                                    --- borrow later used here

For more information about this error, try `rustc --explain E0506`.
error: could not compile `captures` (bin "captures") due to 1 previous error
```

- `Counter`'s `ids` returns `0..self.count`, a range that borrows nothing. But the trait's `impl Iterator` captures the lifetime of `&self`, so `counter` stays borrowed while `ids` is used: E0506, "cannot assign to `counter.count` because it is borrowed".

A `use<..>` in the trait narrows it, for every implementation. It must name the trait's parameters, and a trait always has one: "Any use<..> bound that is present in an associated function in a trait definition must include all generic parameters of the trait, including the implicit Self generic type parameter of the trait."

```console runnable
$ cat src/main.rs
trait Source {
    /// The ids this source has, from 0.
    fn ids(&self) -> impl Iterator<Item = u32> + use<Self>;
}

struct Counter {
    count: u32,
}

impl Source for Counter {
    fn ids(&self) -> impl Iterator<Item = u32> + use<> {
        0..self.count
    }
}

fn main() {
    let mut counter = Counter { count: 3 };
    let ids = counter.ids();
    counter.count = 10;
    println!("{:?}, count now {}", ids.collect::<Vec<_>>(), counter.count);
}
$ cargo run -q
[0, 1, 2], count now 10
```

- The trait says `+ use<Self>`: the result may depend on the implementing type, but not on the borrow of `self`.
- The `impl` says `+ use<>`: there, `Self` is `Counter`, a type and not a parameter. `counter.count` changes while `ids` is held, and the ids were already fixed: `[0, 1, 2], count now 10`.

The implementation can't capture more than the trait:

```console runnable
$ cat src/main.rs
trait Source {
    /// The ids this source has, from 0.
    fn ids(&self) -> impl Iterator<Item = u32> + use<Self>;
}

struct Counter {
    count: u32,
}

impl Source for Counter {
    fn ids(&self) -> impl Iterator<Item = u32> {
        0..self.count
    }
}

fn main() {
    let mut counter = Counter { count: 3 };
    let ids = counter.ids();
    counter.count = 10;
    println!("{:?}, count now {}", ids.collect::<Vec<_>>(), counter.count);
}
$ cargo build -q
error: return type captures more lifetimes than trait definition
  --> src/main.rs:11:22
   |
 3 |     fn ids(&self) -> impl Iterator<Item = u32> + use<Self>;
   |            - this lifetime was captured
...
11 |     fn ids(&self) -> impl Iterator<Item = u32> {
   |                      ^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: hidden type must only reference lifetimes captured by this impl trait
  --> src/main.rs:3:22
   |
 3 |     fn ids(&self) -> impl Iterator<Item = u32> + use<Self>;
   |                      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = note: hidden type inferred to be `impl Iterator<Item = u32>`

error: could not compile `captures` (bin "captures") due to 1 previous error
```

- Without its own `use<>`, the `impl`'s `impl Iterator` captures the lifetime of `&self`: "return type captures more lifetimes than trait definition".
- The trait's bound is a promise to callers, who may only have a `T: Source`, and every implementation must keep it.

## Migrating

`cargo fix --edition` adds the bounds that keep a 2021 package's captures the same in 2024. This package is on 2021, and uses the outlives trick in `lengths`:

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths<'a>(text: &'a str) -> impl Iterator<Item = usize> + 'a {
    text.split_whitespace().map(str::len)
}

/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> {
    0..items.len()
}

fn main() {
    let mut data = vec![10, 20, 30];
    let idx = indices(&data);
    data.push(40);
    println!("{:?}", idx.collect::<Vec<_>>());
    println!("{:?}", lengths("a few words").collect::<Vec<_>>());
}
$ cargo run -q
[0, 1, 2]
[1, 3, 5]
$ cargo fix --edition --allow-dirty -q
$ cat src/main.rs
/// The length of each word of `text`, in bytes.
fn lengths<'a>(text: &'a str) -> impl Iterator<Item = usize> + 'a {
    text.split_whitespace().map(str::len)
}

/// The indices of `items`, in order.
fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> + use<T> {
    0..items.len()
}

fn main() {
    let mut data = vec![10, 20, 30];
    let idx = indices(&data);
    data.push(40);
    println!("{:?}", idx.collect::<Vec<_>>());
    println!("{:?}", lengths("a few words").collect::<Vec<_>>());
}
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
$ cargo run -q
[0, 1, 2]
[1, 3, 5]
```

- The `impl_trait_overcaptures` lint "flags RPIT opaque types that will capture additional lifetimes in Rust 2024", and `cargo fix` gave `indices` the `+ use<T>` it needs to keep the caller's `push` compiling.
- `lengths` is unchanged: `+ 'a` names `'a` in a bound, so it's captured in both editions.
- After the edition is set to 2024, the program runs as it did.

The outlives trick still works in 2024, and nothing removes it for you: "There is no automatic migration for this, and the outlives trick still works in Rust 2024, but you might want to consider migrating code manually away from using this old trick." In 2024, `lengths(text: &str) -> impl Iterator<Item = usize>` captures `'_` without being told. The Edition Guide on the trick: "This trick was less baroque than the Captures trick, but also less correct." With type parameters, it needed a bound such as `T: 'a` that has nothing to do with the result, and that callers then had to meet. The second task of this lesson moves a package with both, a trick and an iterator that must borrow nothing, to 2024.

## Check yourself

```quiz
id: in-2021
question: "Why does the 2021 edition reject `fn lengths(text: &str) -> impl Iterator<Item = usize> { text.split_whitespace().map(str::len) }`?"
options:
  - text: "The hidden type borrows `text`, and 2021 doesn't capture a lifetime that isn't in the bounds"
    correct: true
  - text: "An iterator made by `split_whitespace` can't be returned"
    why: "It can, once the lifetime is captured: `+ use<'_>` compiled in 2021, and 2024 needs nothing."
  - text: "A function that takes a reference can't return `impl Trait`"
    why: "It can. The question is only which lifetimes the hidden type may use."
explain: "E0700, \"hidden type for `impl Iterator<Item = usize>` captures lifetime that does not appear in bounds\"."
```

```quiz
id: overcapture
question: "`fn indices<T>(items: &[T]) -> impl Iterator<Item = usize> { 0..items.len() }` In 2024, why can't a caller push to `data` while it holds `indices(&data)`?"
options:
  - text: "The `impl Iterator` captures the lifetime of `items`, and callers are checked against the signature"
    correct: true
  - text: "The range borrows `data`"
    why: "It's a `Range<usize>`, made from the length once. 2021 compiled the same body and caller."
  - text: "`push` may reallocate, which would leave the range pointing at freed memory"
    why: "A range of numbers points at nothing. The borrow is in the signature, not the value."
explain: "In 2024, in-scope lifetimes \"are unconditionally captured\", whether the hidden type uses them or not."
```

```quiz
id: use-t
question: "Which return type for `indices<T>` lets the caller change `data` while it holds the indices?"
options:
  - text: "`impl Iterator<Item = usize> + use<T>`"
    correct: true
  - text: "`impl Iterator<Item = usize> + use<>`"
    why: "`T` is in scope, and a `use<..>` bound must name every type parameter: \"`impl Trait` must mention all type parameters in scope\"."
  - text: "`impl Iterator<Item = usize> + use<'_, T>`"
    why: "That captures the lifetime of `items`, which is what 2024 does without a bound."
explain: "\"If present, only the generic parameters listed in the use<..> bound will be captured.\""
```

```quiz
id: too-narrow
question: "What happens with `+ use<>` on `lengths`, whose iterator reads `text`?"
options:
  - text: "E0700: the hidden type uses a lifetime the bound leaves out"
    correct: true
  - text: "It compiles, and callers may change `text` while they hold the iterator"
    why: "The bound is checked against the hidden type, so it can't hide a borrow that's really there."
  - text: "It compiles, and the iterator copies the string"
    why: "A bound doesn't change what the body does. The help said to add `'_` to the list."
explain: "So a `use<..>` the compiler accepts is one callers may count on."
```

```quiz
id: thread
question: "Why does `thread::spawn(move || idx.sum::<usize>())` fail when `idx` captures the lifetime of `&data`?"
options:
  - text: "`spawn` needs a `'static` closure, and `idx` may borrow `data`"
    correct: true
  - text: "`idx` isn't `Send`"
    why: "A range is `Send`. The error was E0597: \"argument requires that `data` is borrowed for `'static`\"."
  - text: "`data` is moved into the thread"
    why: "Only `idx` is. `data` stays in `main`, and is dropped at its end while still borrowed."
explain: "With `+ use<T>` and `T = i32`, `idx` captures nothing that isn't `'static`, and the thread summed it: 3."
```

```quiz
id: apit
question: "Why can't `fn indices(items: &[impl Copy]) -> impl Iterator<Item = usize> + use<>` compile?"
options:
  - text: "`impl Copy` is a type parameter with no name, and `use<..>` must name every type parameter"
    correct: true
  - text: "A `use<..>` bound only works on methods"
    why: "It worked on the free function `indices<T>`."
  - text: "`impl Copy` isn't allowed inside a slice type"
    why: "It is. The error was \"`impl Trait` must mention all type parameters in scope in `use<...>`\"."
explain: "Naming it, `fn indices<T: Copy>(items: &[T])`, lets the bound be `use<T>`."
```

```quiz
id: trait
question: "A trait says `fn ids(&self) -> impl Iterator<Item = u32> + use<Self>;`. What must the method say in `impl Source for Counter`?"
options:
  - text: "`fn ids(&self) -> impl Iterator<Item = u32> + use<>`"
    correct: true
  - text: "`fn ids(&self) -> impl Iterator<Item = u32>`, since the trait's bound applies"
    why: "In the `impl`, that captures the lifetime of `&self`: \"return type captures more lifetimes than trait definition\"."
  - text: "`fn ids(&self) -> impl Iterator<Item = u32> + use<'_>`"
    why: "That captures the lifetime the trait left out, the same error."
explain: "In the trait, `Self` is a parameter that must be named. In the `impl`, it's `Counter`, a type, and nothing is left to capture."
```

```quiz
id: cargo-fix
question: "What did `cargo fix --edition` do to `fn lengths<'a>(text: &'a str) -> impl Iterator<Item = usize> + 'a`?"
options:
  - text: "Nothing: `+ 'a` names the lifetime, so it's captured in both editions"
    correct: true
  - text: "It removed `+ 'a`, which 2024 doesn't need"
    why: "\"There is no automatic migration for this, and the outlives trick still works in Rust 2024\"."
  - text: "It added `+ use<>`"
    why: "That would capture nothing, and the iterator reads `text`. It added `+ use<T>` to `indices` only."
explain: "The `impl_trait_overcaptures` lint only flags types \"that will capture additional lifetimes in Rust 2024\"."
```

```command
id: explain
question: "Read the compiler's explanation of the error that `+ use<>` gave `lengths`."
accept: [rustc --explain E0700]
pattern: '^rustc --explain[ =]E0700$'
placeholder: rustc …
```

## Practice

```task
id: batches
title: Batches that borrow nothing
goal: |
  `~/lab/batches` is a library with `Batcher`, which splits work into batches of at most `size` items. `ranges(total)` gives the range of each batch, `0..4`, `4..8` and `8..10` for 10 items in fours, and `record(n)` counts the items sent.

  A caller can't record a batch while it goes through the ranges, `for range in batcher.ranges(10) { batcher.record(range.len()); }`, nor send the ranges to another thread: the iterator keeps the `Batcher` borrowed. Make `ranges` return an iterator that borrows nothing, with a `use<..>` bound, and the same ranges.
hints:
  - "In the 2024 edition, an `impl Trait` in a method's return type captures the lifetime of `&self`, so the caller's borrow lasts as long as the iterator."
  - "`+ use<>` says it captures nothing. The compiler then checks that the hidden type doesn't use that lifetime: the closure mustn't hold `self`."
  - "Copy `self.size` into a variable before the iterator is made, and let the `move` closure take that."
folder: /home/learner/lab/batches
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/batches/Cargo.toml ]; then
    pkg /home/learner/lab/batches
    cat > /home/learner/lab/batches/src/lib.rs <<'RS'
  use std::ops::Range;

  /// Splits work into batches of at most `size` items, and counts the items sent.
  pub struct Batcher {
      size: usize,
      sent: usize,
  }

  impl Batcher {
      pub fn new(size: usize) -> Batcher {
          Batcher { size, sent: 0 }
      }

      /// The ranges of the batches for `total` items, in order: `0..size`, `size..2 * size`, and
      /// so on, with the last one cut at `total`.
      pub fn ranges(&self, total: usize) -> impl Iterator<Item = Range<usize>> {
          (0..total)
              .step_by(self.size)
              .map(move |start| start..(start + self.size).min(total))
      }

      /// Records that a batch of `n` items was sent.
      pub fn record(&mut self, n: usize) {
          self.sent += n;
      }

      /// How many items were sent.
      pub fn sent(&self) -> usize {
          self.sent
      }
  }
  RS
  fi
checks:
  - name: The ranges are right, and borrow nothing
    run: |
      sy-test /home/learner/lab/batches <<'RS'
      use batches::Batcher;
      use std::thread;

      #[test]
      fn ranges() {
          let batcher = Batcher::new(4);
          assert_eq!(batcher.ranges(10).collect::<Vec<_>>(), [0..4, 4..8, 8..10]);
          assert_eq!(batcher.ranges(8).collect::<Vec<_>>(), [0..4, 4..8]);
          assert_eq!(batcher.ranges(3).collect::<Vec<_>>(), [0..3]);
          assert_eq!(batcher.ranges(0).count(), 0);
      }

      #[test]
      fn record_while_going_through() {
          let mut batcher = Batcher::new(3);
          for range in batcher.ranges(7) {
              batcher.record(range.len());
          }
          assert_eq!(batcher.sent(), 7);
      }

      #[test]
      fn ranges_to_another_thread() {
          let batcher = Batcher::new(5);
          let ranges = batcher.ranges(12);
          drop(batcher);
          let lens = thread::spawn(move || ranges.map(|r| r.len()).collect::<Vec<_>>());
          assert_eq!(lens.join().unwrap(), [5, 5, 2]);
      }
      RS
    expect: ok
    timeout: 120
  - name: ranges has a use<..> bound
    run: grep -c 'use<' /home/learner/lab/batches/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/batches
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/batches
  cat > src/lib.rs <<'RS'
  use std::ops::Range;

  /// Splits work into batches of at most `size` items, and counts the items sent.
  pub struct Batcher {
      size: usize,
      sent: usize,
  }

  impl Batcher {
      pub fn new(size: usize) -> Batcher {
          Batcher { size, sent: 0 }
      }

      /// The ranges of the batches for `total` items, in order: `0..size`, `size..2 * size`, and
      /// so on, with the last one cut at `total`.
      pub fn ranges(&self, total: usize) -> impl Iterator<Item = Range<usize>> + use<> {
          let size = self.size;
          (0..total)
              .step_by(size)
              .map(move |start| start..(start + size).min(total))
      }

      /// Records that a batch of `n` items was sent.
      pub fn record(&mut self, n: usize) {
          self.sent += n;
      }

      /// How many items were sent.
      pub fn sent(&self) -> usize {
          self.sent
      }
  }
  RS
  cargo build
```

```task
id: words
title: Moving to 2024
goal: |
  `~/lab/words` is a library on the 2021 edition, with two functions that return iterators: `lengths(text)` gives the length of each word of `text`, and `long_ones(words, min)` the positions of the words longer than `min` bytes. `long_ones` collects the positions first, so the iterator it returns borrows nothing, and its callers rely on that: they change or drop the words while they hold the positions.

  Move the package to the 2024 edition, with every caller still compiling. And take out the outlives trick, `+ 'a`, that `lengths` needed in 2021: 2024 doesn't need it.
hints:
  - "`cargo fix --edition` adds what 2024 needs to keep each function's meaning. Then `Cargo.toml` needs the new edition."
  - "In 2024, `long_ones`' `impl Iterator` captures the lifetime of `words`, so a caller can't change the words while it holds the positions. `+ use<T>` captures only `T`."
  - "`lengths`' iterator does borrow `text`, and 2024 captures that lifetime without being told: `+ 'a` and the named lifetime can go."
folder: /home/learner/lab/words
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/words/Cargo.toml ]; then
    pkg /home/learner/lab/words
    sed -i 's/^edition = .*/edition = "2021"/' /home/learner/lab/words/Cargo.toml
    cat > /home/learner/lab/words/src/lib.rs <<'RS'
  /// The length of each word of `text`, in bytes.
  pub fn lengths<'a>(text: &'a str) -> impl Iterator<Item = usize> + 'a {
      text.split_whitespace().map(str::len)
  }

  /// The positions of the words in `words` longer than `min` bytes, in order.
  pub fn long_ones<T: AsRef<str>>(words: &[T], min: usize) -> impl Iterator<Item = usize> {
      let long: Vec<usize> = words
          .iter()
          .enumerate()
          .filter(|(_, word)| word.as_ref().len() > min)
          .map(|(i, _)| i)
          .collect();
      long.into_iter()
  }
  RS
  fi
checks:
  - name: The package is on the 2024 edition
    run: grep -c '^edition = "2024"' /home/learner/lab/words/Cargo.toml
    expect: "1"
  - name: Both iterators work, and long_ones borrows nothing
    run: |
      sy-test /home/learner/lab/words <<'RS'
      use words::{lengths, long_ones};

      #[test]
      fn lengths_of_words() {
          let text = String::from("a few  words ");
          assert_eq!(lengths(&text).collect::<Vec<_>>(), [1, 3, 5]);
          assert_eq!(lengths("").count(), 0);
      }

      #[test]
      fn long_ones_borrow_nothing() {
          let mut words: Vec<String> = ["tiny", "enormous", "big", "massive"]
              .map(String::from)
              .to_vec();
          let long = long_ones(&words, 4);
          words.clear();
          assert_eq!(long.collect::<Vec<_>>(), [1, 3]);
          assert_eq!(long_ones(&["a", "bcd"], 0).collect::<Vec<_>>(), [0, 1]);
      }
      RS
    expect: ok
    timeout: 120
  - name: No outlives trick is left
    run: grep -c -E "\+ *'" /home/learner/lab/words/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/words
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/words
  sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
  cat > src/lib.rs <<'RS'
  /// The length of each word of `text`, in bytes.
  pub fn lengths(text: &str) -> impl Iterator<Item = usize> {
      text.split_whitespace().map(str::len)
  }

  /// The positions of the words in `words` longer than `min` bytes, in order.
  pub fn long_ones<T: AsRef<str>>(words: &[T], min: usize) -> impl Iterator<Item = usize> + use<T> {
      let long: Vec<usize> = words
          .iter()
          .enumerate()
          .filter(|(_, word)| word.as_ref().len() > min)
          .map(|(i, _)| i)
          .collect();
      long.into_iter()
  }
  RS
  cargo build
```
