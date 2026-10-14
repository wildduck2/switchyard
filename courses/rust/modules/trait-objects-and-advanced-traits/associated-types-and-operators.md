---
id: associated-types-and-operators
title: "Associated types and operators"
summary: "A trait can name a type that each implementation fills in. This lesson writes the same trait with a type parameter and with an associated type, and reads E0283, E0119 and E0207 to see what each allows. It constrains associated types in bounds and trait objects, then turns to operators: `Add<Rhs = Self>` and its default type parameter, the other `std::ops` traits, why `+` moves its operands and how operators on references avoid it, and indexing with `Index` and `IndexMut`, down to why a panic inside `index` is reported at the caller's line."
minutes: 60
objectives:
  - "Choose between a type parameter and an associated type, and read E0283, E0119 and E0207"
  - "Constrain an associated type in a bound and in a trait object, and read E0271 and E0191"
  - "Read `Add<Rhs = Self>`, and implement `Add` with the default right-hand side and with another"
  - "Overload unary, compound-assignment and index operators, and name the operators that can't be overloaded"
  - "Implement operators on references, so that a type that isn't `Copy` isn't moved by `+`"
sources:
  - title: The Rust Programming Language, 20.2 Advanced Traits
    url: https://doc.rust-lang.org/book/ch20-02-advanced-traits.html
  - title: The Rust Reference, Associated items
    url: https://doc.rust-lang.org/reference/items/associated-items.html
  - title: The Rust Reference, Operator expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html
  - title: The Rust Reference, The track_caller attribute
    url: https://doc.rust-lang.org/reference/attributes/codegen.html#the-track_caller-attribute
  - title: The standard library, std::ops
    url: https://doc.rust-lang.org/std/ops/index.html
  - title: The standard library, Add
    url: https://doc.rust-lang.org/std/ops/trait.Add.html
  - title: The standard library, Index
    url: https://doc.rust-lang.org/std/ops/trait.Index.html
  - title: The standard library, IndexMut
    url: https://doc.rust-lang.org/std/ops/trait.IndexMut.html
  - title: Rust error codes, E0283
    url: https://doc.rust-lang.org/error_codes/E0283.html
  - title: Rust error codes, E0119
    url: https://doc.rust-lang.org/error_codes/E0119.html
  - title: Rust error codes, E0207
    url: https://doc.rust-lang.org/error_codes/E0207.html
  - title: Rust error codes, E0658
    url: https://doc.rust-lang.org/error_codes/E0658.html
  - title: Rust error codes, E0271
    url: https://doc.rust-lang.org/error_codes/E0271.html
  - title: Rust error codes, E0191
    url: https://doc.rust-lang.org/error_codes/E0191.html
  - title: Rust error codes, E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
  - title: Rust error codes, E0368
    url: https://doc.rust-lang.org/error_codes/E0368.html
  - title: Rust error codes, E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
  - title: Rust error codes, E0594
    url: https://doc.rust-lang.org/error_codes/E0594.html
resources:
  - title: Rust by Example, Associated types
    url: https://doc.rust-lang.org/rust-by-example/generics/assoc_items/types.html
    kind: book
    note: "The same choice from the other side, with its page before, \"The Problem\": a trait `Contains<A, B>` makes every function that uses it name `A` and `B`, \"In practice, we want a way to express that A and B are determined by the input C.\" With associated types, `fn difference<C: Contains>(container: &C)` names neither."
  - title: Rust API Guidelines, Predictability
    url: https://rust-lang.github.io/api-guidelines/predictability.html#c-overload
    kind: guide
    note: "C-OVERLOAD, the rule for the operators of this lesson: \"implement Mul only for an operation that bears some resemblance to multiplication (and shares the expected properties, e.g. associativity), and so on for the other traits.\""
---

## Two ways to put a type in a trait

The Book: "Associated types connect a type placeholder with a trait such that the trait method definitions can use these placeholder types in their signatures." A trait can also take a type parameter, as a generic struct or function does in [[generics-and-traits]]. This section writes one trait both ways and shows what each allows. A binary package:

```console runnable
$ cargo new counter
    Creating binary (application) `counter` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `cargo new counter` makes a binary package, `counter`, with `src/main.rs`. Every package in this lesson is in `~/lab`, and each is a binary.
- `Creating binary (application)` says which kind. The `note:` line is printed by every `cargo new`.

### With a type parameter

A `Source<T>` trait, for things that hand out values one at a time, implemented twice for one `Counter`:

```console runnable
$ cat src/main.rs
trait Source<T> {
    fn next_value(&mut self) -> Option<T>;
}

struct Counter {
    count: u32,
}

impl Source<u32> for Counter {
    fn next_value(&mut self) -> Option<u32> {
        if self.count < 5 {
            self.count += 1;
            Some(self.count)
        } else {
            None
        }
    }
}

impl Source<String> for Counter {
    fn next_value(&mut self) -> Option<String> {
        if self.count < 5 {
            self.count += 1;
            Some(format!("#{}", self.count))
        } else {
            None
        }
    }
}

fn main() {
    let mut counter = Counter { count: 0 };
    let first = counter.next_value();
    println!("{first:?}");
}
$ cargo build -q
error[E0283]: type annotations needed for `Option<_>`
  --> src/main.rs:33:9
   |
33 |     let first = counter.next_value();
   |         ^^^^^           ---------- type must be known at this point
   |
note: multiple `impl`s satisfying `Counter: Source<_>` found
  --> src/main.rs:9:1
   |
 9 | impl Source<u32> for Counter {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
20 | impl Source<String> for Counter {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: consider giving `first` an explicit type, where the type for type parameter `T` is specified
   |
33 |     let first: Option<T> = counter.next_value();
   |              +++++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `counter` (bin "counter") due to 1 previous error
```

- `trait Source<T>` takes a type parameter, and `next_value` returns an `Option<T>`.
- `impl Source<u32> for Counter` hands out 1 to 5, then `None`. `impl Source<String> for Counter` hands out `"#1"` to `"#5"`. Each `Source<…>` is a different trait as far as impls go, so `Counter` can have both.
- E0283, "The compiler could not infer a type and asked for a type annotation." `counter.next_value()` could be either impl's method, and nothing on line 33 says which: `type annotations needed for `Option<_>``.
- The `note:` lists the candidates: `multiple `impl`s satisfying `Counter: Source<_>` found`, on lines 9 and 20.
- The `help:` asks for a type on `first`: `Option<T>`, with `T` standing for the one to pick.

The Book: "when a trait has a generic parameter, it can be implemented for a type multiple times, changing the concrete types of the generic type parameters each time." So every call has to say which. Two ways:

```console runnable
$ sed -n '31,37p' src/main.rs
fn main() {
    let mut counter = Counter { count: 0 };
    let first: Option<u32> = counter.next_value();
    let second: Option<String> = counter.next_value();
    let third = Source::<u32>::next_value(&mut counter);
    println!("{first:?} {second:?} {third:?}");
}
$ cargo run -q
Some(1) Some("#2") Some(3)
```

- `let first: Option<u32>` picks `Source<u32>`, and `let second: Option<String>` picks `Source<String>`: rustc chooses the impl whose `next_value` returns the annotated type.
- `Source::<u32>::next_value(&mut counter)` names the trait with its argument, and passes the receiver as the first argument, as a fully qualified call does.
- `Some(1) Some("#2") Some(3)`: the impls share `count`, so each call moves it on, whichever impl it's in. `{:?}` prints a `String` in quotes.

### With an associated type

The same trait with an associated type, `Item`, as the Book's `Iterator` has:

```console runnable
$ cat src/main.rs
trait Source {
    type Item;

    fn next_value(&mut self) -> Option<Self::Item>;
}

struct Counter {
    count: u32,
}

impl Source for Counter {
    type Item = u32;

    fn next_value(&mut self) -> Option<Self::Item> {
        if self.count < 5 {
            self.count += 1;
            Some(self.count)
        } else {
            None
        }
    }
}

fn main() {
    let mut counter = Counter { count: 0 };
    let first = counter.next_value();
    let second = counter.next_value();
    println!("{first:?} {second:?}");
}
$ cargo run -q
Some(1) Some(2)
```

- `type Item;` in the trait declares the associated type. It has no value there: each impl must give one. The Book: "Associated types also become part of the trait’s contract: Implementors of the trait must provide a type to stand in for the associated type placeholder."
- `Option<Self::Item>`: inside the trait and its impls, `Self::Item` is the type the implementing type chose.
- `type Item = u32;` in the impl defines it for `Counter`. The impl could write `Option<u32>` as the return type; `Option<Self::Item>` is the same type.
- `let first = counter.next_value();` needs no annotation: `Some(1) Some(2)`.

The Book: "With associated types, we don’t need to annotate types, because we can’t implement a trait on a type multiple times." What happens on trying, with a second impl whose `Item` is `String`:

```console runnable
$ tail -n 8 src/main.rs
impl Source for Counter {
    type Item = String;

    fn next_value(&mut self) -> Option<Self::Item> {
        self.count += 1;
        Some(format!("#{}", self.count))
    }
}
$ cargo build -q
error[E0119]: conflicting implementations of trait `Source` for type `Counter`
  --> src/main.rs:31:1
   |
11 | impl Source for Counter {
   | ----------------------- first implementation here
...
31 | impl Source for Counter {
   | ^^^^^^^^^^^^^^^^^^^^^^^ conflicting implementation for `Counter`

For more information about this error, try `rustc --explain E0119`.
error: could not compile `counter` (bin "counter") due to 1 previous error
```

- `tail -n 8` prints the file's last eight lines: the new impl, from line 31.
- E0119, "There are conflicting trait implementations for the same type." `Source` without a parameter is one trait, and `Counter` already implements it on line 11. A different `type Item` doesn't make it a different impl.

That's the choice between the two: a type parameter is chosen by the code that uses the trait, and a type can have one impl per choice. An associated type is chosen by the impl, once per type, and the code that uses the trait gets it from the type.

### An impl's parameters must appear in its header

A way to get many `Item`s back would be one generic impl, `impl<T>`, with `type Item = T`:

```console runnable
$ sed -n '11,17p' src/main.rs
impl<T> Source for Counter {
    type Item = T;

    fn next_value(&mut self) -> Option<T> {
        None
    }
}
$ cargo build -q
error[E0207]: the type parameter `T` is not constrained by the impl trait, self type, or predicates
  --> src/main.rs:11:6
   |
11 | impl<T> Source for Counter {
   |      ^ unconstrained type parameter
   |
help: use the type parameter `T` in the `Counter` type and use it in the type definition
   |
 7 ~ struct Counter<T> {
 8 |     count: u32,
 9 | }
10 |
11 ~ impl<T> Source for Counter<T> {
   |

For more information about this error, try `rustc --explain E0207`.
error: could not compile `counter` (bin "counter") due to 1 previous error
```

- E0207, "A type, const or lifetime parameter that is specified for impl is not constrained." `impl<T> Source for Counter` would be an impl of `Source` for `Counter` for every `T`, each with a different `Item`: the conflicting impls of E0119, all at once. A parameter of `impl<…>` has to appear in the type or in the trait's arguments, or be fixed by a bound, as the message lists, so that each type has one impl.
- The `help:` puts `T` in the type: `struct Counter<T>` and `impl<T> Source for Counter<T>`. The `~` lines are the ones it would change. Then `Counter<u32>` and `Counter<String>` are different types, with an impl each. `use it in the type definition` means a field has to mention `T` too, since a struct can't have a parameter it doesn't use.

The legal form, on a type that has the parameter already:

```console runnable
$ sed -n '24,42p' src/main.rs
impl<T> Source for Vec<T> {
    type Item = T;

    fn next_value(&mut self) -> Option<T> {
        if self.is_empty() {
            None
        } else {
            Some(self.remove(0))
        }
    }
}

fn main() {
    let mut counter = Counter { count: 0 };
    let mut words = vec!["one", "two"];
    let first = counter.next_value();
    let word = words.next_value();
    println!("{first:?} {word:?}");
}
$ cargo run -q
Some(1) Some("one")
```

- `impl<T> Source for Vec<T>`: `T` is in `Vec<T>`, so there is one impl per element type, and `Item` is the element type.
- `self.remove(0)` takes out the first element and moves the rest down, which is slow for a long `Vec`, and fine for two words.
- `words` is a `Vec<&str>`, so its `Item` is `&str`, and `word` is `Some("one")`. Neither call needed an annotation.

### No defaults, and none in inherent impls

The Reference: "Associated types cannot be defined in inherent implementations nor can they be given a default implementation in traits." Both, in one file:

```console runnable
$ grep -n 'type Item' src/main.rs
2:    type Item = u32;
12:    type Item = u32;
25:    type Item = T;
45:    type Item = u32;
$ cargo build -q
error[E0658]: associated type defaults are unstable
 --> src/main.rs:2:5
  |
2 |     type Item = u32;
  |     ^^^^^^^^^^^^^^^^
  |
  = note: see issue #29661 <https://github.com/rust-lang/rust/issues/29661> for more information

error[E0658]: inherent associated types are unstable
  --> src/main.rs:45:5
   |
45 |     type Item = u32;
   |     ^^^^^^^^^^^^^^^^
   |
   = note: see issue #8995 <https://github.com/rust-lang/rust/issues/8995> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `counter` (bin "counter") due to 2 previous errors
```

- `grep -n 'type Item'` shows four lines: line 2, the trait's `type Item;` changed to `type Item = u32;`, a default; lines 12 and 25, the two impls; line 45, in a new `impl Counter { type Item = u32; }` at the end of the file, an inherent impl.
- Two E0658s, "An unstable feature was used.": `associated type defaults are unstable` and `inherent associated types are unstable`. Each `note:` gives the issue on GitHub where the feature is tracked. Unstable features need a nightly toolchain and a `#![feature(…)]` line, so on stable Rust 1.99, neither is allowed.

## Associated types in bounds

A function that takes any iterator can require something of its `Item`. A new package, with the Book's `Counter` implementing the standard library's `Iterator`:

```console runnable
$ cargo new bounds
    Creating binary (application) `bounds` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt::Display;

struct Counter {
    count: u32,
}

impl Iterator for Counter {
    type Item = u32;

    fn next(&mut self) -> Option<Self::Item> {
        if self.count < 5 {
            self.count += 1;
            Some(self.count)
        } else {
            None
        }
    }
}

fn total<I: Iterator<Item = u32>>(items: I) -> u32 {
    let mut sum = 0;
    for n in items {
        sum += n;
    }
    sum
}

fn show_all<I>(items: I) -> String
where
    I: Iterator,
    I::Item: Display,
{
    let mut out = String::new();
    for item in items {
        out += &format!("[{item}]");
    }
    out
}

fn main() {
    println!("{}", total(Counter { count: 0 }));
    println!("{}", total(vec![10, 20].into_iter()));
    println!("{}", show_all(Counter { count: 3 }));
    println!("{}", show_all(["a", "b"].into_iter()));
}
$ cargo run -q
15
30
[4][5]
[a][b]
```

- `impl Iterator for Counter` writes `type Item = u32;` and `next`, the trait's one required method, and gets the rest, `sum`, `map` and so on, as in [[closures-and-iterators]].
- `I: Iterator<Item = u32>` is a bound with an equality constraint: `I` must be an iterator, and its `Item` must be `u32`. Then `sum += n` adds `u32`s.
- `show_all` takes any iterator whose items can be printed with `{}`. `I::Item: Display` in the `where` clause bounds the associated type itself, not `I`.
- `for n in items` loops over an iterator directly: every `Iterator` is also an `IntoIterator`.
- `out += &format!(…)` appends a `&str` to a `String`. That `+=` is an operator implemented by a trait, as the second half of this lesson shows.
- `15` is 1 + 2 + 3 + 4 + 5, and `30` is 10 + 20, from `vec![10, 20].into_iter()`, an iterator of the `u32`s the bound asked for.
- `[4][5]`: a `Counter` that starts at 3 has two items left. `[a][b]`: `show_all` takes `&str`s too.

An iterator of `u64`s, given to `total`:

```console runnable
$ grep -n 'total(vec' src/main.rs
42:    println!("{}", total(vec![10, 20].into_iter()));
43:    println!("{}", total(vec![10u64, 20].into_iter()));
$ cargo build -q
error[E0271]: expected `IntoIter<u64>` to be an iterator that yields `u32`, but it yields `u64`
  --> src/main.rs:43:26
   |
43 |     println!("{}", total(vec![10u64, 20].into_iter()));
   |                    ----- ^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `u32`, found `u64`
   |                    |
   |                    required by a bound introduced by this call
   |
note: required by a bound in `total`
  --> src/main.rs:20:22
   |
20 | fn total<I: Iterator<Item = u32>>(items: I) -> u32 {
   |                      ^^^^^^^^^^ required by this bound in `total`

For more information about this error, try `rustc --explain E0271`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- E0271, "A type mismatched an associated type of a trait." `IntoIter<u64>` is the type `into_iter` returns for a `Vec<u64>`: an iterator whose `Item` is `u64`, and the bound says `u32`.
- `required by this bound in `total`` points at `Item = u32`. rustc doesn't convert: an iterator of `u64`s is a different type from an iterator of `u32`s.

Without the bound on `Item`:

```console runnable
$ sed -n '28,32p' src/main.rs
fn show_all<I>(items: I) -> String
where
    I: Iterator,
{
    let mut out = String::new();
$ cargo build -q
warning: unused import: `std::fmt::Display`
 --> src/main.rs:1:5
  |
1 | use std::fmt::Display;
  |     ^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

error[E0277]: `<I as Iterator>::Item` doesn't implement `std::fmt::Display`
  --> src/main.rs:34:27
   |
34 |         out += &format!("[{item}]");
   |                           ^^^^^^ `<I as Iterator>::Item` cannot be formatted with the default formatter
   |
   = help: the trait `std::fmt::Display` is not implemented for `<I as Iterator>::Item`
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
help: consider further restricting the associated type
   |
30 |     I: Iterator, <I as Iterator>::Item: std::fmt::Display
   |                  ++++++++++++++++++++++++++++++++++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error; 1 warning emitted
```

- The warning: the `use` of `Display` now has nothing to use it.
- E0277: ``<I as Iterator>::Item` doesn't implement `std::fmt::Display``. `<I as Iterator>::Item` is the full name of `I::Item`: the `Item` that `I`'s impl of `Iterator` chose. The Reference: "If a type Item has an associated type Assoc from a trait Trait, then <Item as Trait>::Assoc is a type that is an alias of the type specified in the associated type definition."
- A generic function is checked once, for every `I` it might be called with. `I: Iterator` says nothing about what the items are, so `{item}` can't assume they print.
- The `help:` is the deleted line, in the full form: `<I as Iterator>::Item: std::fmt::Display`.

### In a trait object

A trait object of a trait with an associated type names it too:

```console runnable
$ sed -n '40,53p' src/main.rs
fn counters(up: bool) -> Box<dyn Iterator<Item = u32>> {
    if up {
        Box::new(Counter { count: 0 })
    } else {
        Box::new((1..=5).rev())
    }
}

fn main() {
    println!("{}", total(counters(false)));
    println!("{}", show_all(counters(true)));
    println!("{}", show_all(counters(false)));
}
$ cargo run -q
15
[1][2][3][4][5]
[5][4][3][2][1]
```

- `Box<dyn Iterator<Item = u32>>`, as in the first lesson of this module, holds either iterator: a `Counter`, or `(1..=5).rev()`, the numbers 5 down to 1. They're different types, with the same `Item`.
- `total(counters(false))` compiles: the standard library implements `Iterator` for a `Box` of any iterator, so the box goes where an `I: Iterator<Item = u32>` is wanted.
- `15`, then the two directions: `[1][2][3][4][5]` and `[5][4][3][2][1]`.

Without the `Item`:

```console runnable
$ grep -n 'dyn Iterator' src/main.rs
40:fn counters(up: bool) -> Box<dyn Iterator> {
$ cargo build -q
error[E0191]: the value of the associated type `Item` in `Iterator` must be specified
  --> src/main.rs:40:34
   |
40 | fn counters(up: bool) -> Box<dyn Iterator> {
   |                                  ^^^^^^^^
   |
help: specify the associated type
   |
40 | fn counters(up: bool) -> Box<dyn Iterator<Item = /* Type */>> {
   |                                          +++++++++++++++++++

For more information about this error, try `rustc --explain E0191`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- E0191, "An associated type wasn’t specified for a trait object." A trait object's vtable holds one `next`, which returns one type, so `dyn Iterator` alone isn't a type: `dyn Iterator<Item = u32>` and `dyn Iterator<Item = String>` are two.
- The `help:` shows where it goes, with `/* Type */` to fill in.

## Default type parameters and `Add`

The Book: "Rust doesn’t allow you to create your own operators or overload arbitrary operators. But you can overload the operations and corresponding traits listed in std::ops by implementing the traits associated with the operator." A new package, with the Book's `Point`, added before it has an `Add`:

```console runnable
$ cargo new points
    Creating binary (application) `points` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug, Copy, Clone, PartialEq)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let a = Point { x: 1, y: 0 };
    let b = Point { x: 2, y: 3 };
    println!("{:?}", a + b);
}
$ cargo build -q
error[E0369]: cannot add `Point` to `Point`
  --> src/main.rs:10:24
   |
10 |     println!("{:?}", a + b);
   |                      - ^ - Point
   |                      |
   |                      Point
   |
note: an implementation of `Add` might be missing for `Point`
  --> src/main.rs:2:1
   |
 2 | struct Point {
   | ^^^^^^^^^^^^ must implement `Add`
note: the trait `Add` must be implemented
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/arith.rs:76:1
   |
76 | pub const trait Add<Rhs = Self> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0369`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- E0369, "A binary operation was attempted on a type which doesn’t support it." The labels under `a + b` give each operand's type, `Point`.
- The first `note:` points at the struct: `must implement `Add``. The second at the trait, in the standard library's source: `pub const trait Add<Rhs = Self> {`. The `const` is the standard library's own use of an unstable feature, which the trait's docs page marks `(const: unstable)`. The Book shows the trait without it.
- `Rhs = Self` is the part this section is about.

The Book's `Add` for `Point`, its Listing 20-15, printing the sum:

```console runnable
$ cat src/main.rs
use std::ops::Add;

#[derive(Debug, Copy, Clone, PartialEq)]
struct Point {
    x: i32,
    y: i32,
}

impl Add for Point {
    type Output = Point;

    fn add(self, other: Point) -> Point {
        Point {
            x: self.x + other.x,
            y: self.y + other.y,
        }
    }
}

fn main() {
    let a = Point { x: 1, y: 0 };
    let b = Point { x: 2, y: 3 };
    println!("{:?}", a + b);
}
$ cargo run -q
Point { x: 3, y: 3 }
```

- `use std::ops::Add;` brings the trait into scope. The prelude doesn't include it.
- `impl Add for Point` doesn't say what a `Point` is added to: `Rhs` takes its default.
- `type Output = Point;` is `Add`'s associated type: the type of the sum.
- `fn add(self, other: Point) -> Point` adds the fields. `Point { x: 3, y: 3 }` is (1, 0) + (2, 3).

The trait, as the Book prints it:

```rust
trait Add<Rhs=Self> {
    type Output;

    fn add(self, rhs: Rhs) -> Self::Output;
}
```

"The new part is Rhs=Self: This syntax is called default type parameters." And: "If we don’t specify a concrete type for Rhs when we implement the Add trait, the type of Rhs will default to Self, which will be the type we’re implementing Add on." So `impl Add for Point` is `impl Add<Point> for Point`. `Add` has both kinds of type: `Rhs`, a parameter, so a type can be added to several types; and `Output`, an associated type, so each of those additions has one result type.

`+` is a call to `add`:

```console runnable
$ sed -n '20,27p' src/main.rs
fn main() {
    let a = Point { x: 1, y: 0 };
    let b = Point { x: 2, y: 3 };
    println!("{:?}", a + b);
    println!("{:?}", Add::add(a, b));
    println!("{:?}", a.add(b));
    println!("{a:?} {}", a + b == Point { x: 3, y: 3 });
}
$ cargo run -q
Point { x: 3, y: 3 }
Point { x: 3, y: 3 }
Point { x: 3, y: 3 }
Point { x: 1, y: 0 } true
```

- `Add::add(a, b)` and `a.add(b)` are the same call as `a + b`, and print the same `Point`. `a.add(b)` needs the trait in scope, as any trait method does.
- `a` is still usable after three additions that took it by value: `Point` derives `Copy`, so each passed a copy.
- `a + b == Point { x: 3, y: 3 }` is `(a + b) == …`, since `+` binds tighter than `==`. `==` is `PartialEq`, derived: `true`.

### `Output` in a bound

A generic function that doubles anything that can be added:

```console runnable
$ sed -n '20,27p' src/main.rs
fn double<T: Add + Copy>(x: T) -> T {
    x + x
}

fn main() {
    println!("{:?}", double(Point { x: 1, y: 2 }));
    println!("{}", double(2.5));
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:21:5
   |
20 | fn double<T: Add + Copy>(x: T) -> T {
   |           -                       - expected `T` because of return type
   |           |
   |           expected this type parameter
21 |     x + x
   |     ^^^^^ expected type parameter `T`, found associated type
   |
   = note: expected type parameter `T`
             found associated type `<T as Add>::Output`
help: consider further restricting this bound
   |
20 | fn double<T: Add<Output = T> + Copy>(x: T) -> T {
   |                 ++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- E0308: `x + x` has the type `<T as Add>::Output`, and the function returns `T`. `T: Add` says a `T` can be added to a `T`, and nothing about the sum's type, which an impl could set to anything.
- The `help:` constrains it: `T: Add<Output = T>`.

```console runnable
$ grep -n 'fn double' src/main.rs
20:fn double<T: Add<Output = T> + Copy>(x: T) -> T {
$ cargo run -q
Point { x: 2, y: 4 }
5
```

- `Point { x: 2, y: 4 }` is (1, 2) doubled. `5` is 2.5 + 2.5: `f64` implements `Add<Output = f64>`, and `{}` prints `5.0` as `5`.

### Another right-hand side

The Book's Listing 20-16 adds meters to millimeters. "This thin wrapping of an existing type in another struct is known as the newtype pattern", which comes back in the next lesson. A new package:

```console runnable
$ cargo new units
    Creating binary (application) `units` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::ops::Add;

#[derive(Debug)]
struct Millimeters(u32);

#[derive(Debug)]
struct Meters(u32);

impl Add<Meters> for Millimeters {
    type Output = Millimeters;

    fn add(self, other: Meters) -> Millimeters {
        Millimeters(self.0 + (other.0 * 1000))
    }
}

fn main() {
    println!("{:?}", Millimeters(500) + Meters(2));
}
$ cargo run -q
Millimeters(2500)
```

- `impl Add<Meters> for Millimeters` sets `Rhs` to `Meters`. The left operand is always `self`, the type the impl is for.
- `Output = Millimeters`, and `add` converts: 500 + 2 × 1000 = `Millimeters(2500)`.

The two other sums someone might write:

```console runnable
$ sed -n '17,21p' src/main.rs
fn main() {
    println!("{:?}", Millimeters(500) + Meters(2));
    println!("{:?}", Meters(2) + Millimeters(500));
    println!("{:?}", Millimeters(500) + Millimeters(5));
}
$ cargo build -q
error[E0369]: cannot add `Millimeters` to `Meters`
  --> src/main.rs:19:32
   |
19 |     println!("{:?}", Meters(2) + Millimeters(500));
   |                      --------- ^ ---------------- Millimeters
   |                      |
   |                      Meters
   |
note: an implementation of `Add<Millimeters>` might be missing for `Meters`
  --> src/main.rs:7:1
   |
 7 | struct Meters(u32);
   | ^^^^^^^^^^^^^ must implement `Add<Millimeters>`
note: the trait `Add` must be implemented
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/arith.rs:76:1
   |
76 | pub const trait Add<Rhs = Self> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error[E0308]: mismatched types
  --> src/main.rs:20:41
   |
20 |     println!("{:?}", Millimeters(500) + Millimeters(5));
   |                                         ^^^^^^^^^^^^^^ expected `Meters`, found `Millimeters`

Some errors have detailed explanations: E0308, E0369.
For more information about an error, try `rustc --explain E0308`.
error: could not compile `units` (bin "units") due to 2 previous errors
```

- `Meters(2) + Millimeters(500)` is E0369: `Add<Millimeters>` for `Meters` is a different impl, and nobody wrote it. `+` isn't commutative unless both orders are implemented.
- `Millimeters(500) + Millimeters(5)` is E0308, `expected `Meters`, found `Millimeters``. `Millimeters` has one `Add` impl, whose `Rhs` is `Meters`, so rustc expects a `Meters` on the right. Adding two `Millimeters` takes a separate `impl Add for Millimeters`.

The Book gives two uses for a default type parameter: "To extend a type without breaking existing code" and "To allow customization in specific cases most users won’t need". `Add`'s `Rhs = Self` is the second kind: most additions are of two values of one type, and the impls for those don't have to say so.

The standard library has impls of this second kind too. The one that makes `s1 + &s2` work for strings, from [[collections]]:

```console runnable
$ grep -n -A4 '^impl Add<&str> for String' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/string.rs"
2808:impl Add<&str> for String {
2809-    type Output = String;
2810-
2811-    #[inline]
2812-    fn add(mut self, other: &str) -> String {
```

- `rustc --print sysroot` prints the toolchain's directory, and `$(…)` puts it into the path. The toolchain has the standard library's source under `lib/rustlib/src`.
- `impl Add<&str> for String`: a `String` on the left, a `&str` on the right, and `type Output = String`. `fn add(mut self, other: &str)` takes the `String` by value, so it can append to its buffer and return it: the left operand is moved, and the right one only borrowed.

## The other operators

The Reference's tables give each operator's trait. The ones in `std::ops`:

| Operator | Trait | Compound assignment | Its trait |
| --- | --- | --- | --- |
| `-x` | `Neg` | | |
| `!x` | `Not` | | |
| `a + b` | `Add` | `a += b` | `AddAssign` |
| `a - b` | `Sub` | `a -= b` | `SubAssign` |
| `a * b` | `Mul` | `a *= b` | `MulAssign` |
| `a / b` | `Div` | `a /= b` | `DivAssign` |
| `a % b` | `Rem` | `a %= b` | `RemAssign` |
| `a & b`, `a \| b`, `a ^ b` | `BitAnd`, `BitOr`, `BitXor` | `&=`, `\|=`, `^=` | `BitAndAssign`, … |
| `a << b`, `a >> b` | `Shl`, `Shr` | `<<=`, `>>=` | `ShlAssign`, `ShrAssign` |
| `*x` | `Deref`, `DerefMut` | | |
| `a[i]` | `Index`, `IndexMut` | | |

Comparisons use `PartialEq` and `PartialOrd`, from `std::cmp`. `Deref` was [[smart-pointers]]; `Index` is the last section of this lesson. What can't be overloaded, from `std::ops`: "Only operators backed by traits can be overloaded." Assignment is one: "since the assignment operator (=) has no backing trait, there is no way of overloading its semantics." So is `&&`: "Note that the && and || operators are currently not supported for overloading." And "this module does not provide any mechanism to create new operators."

Back in `points`, with `Neg` for unary minus, and a `+=`:

```console runnable
$ sed -n '20,39p' src/main.rs
impl Neg for Point {
    type Output = Point;

    fn neg(self) -> Point {
        Point {
            x: -self.x,
            y: -self.y,
        }
    }
}

fn main() {
    let a = Point { x: 1, y: 0 };
    let b = Point { x: 2, y: 3 };
    println!("{:?}", -b);
    let mut p = a;
    p += b;
    println!("{p:?}");
}
$ cargo build -q
error[E0368]: binary assignment operation `+=` cannot be applied to type `Point`
   --> src/main.rs:36:5
    |
 36 |     p += b;
    |     -^^^^^
    |     |
    |     cannot use `+=` on type `Point`
    |
note: an implementation of `AddAssign` might be missing for `Point`
   --> src/main.rs:4:1
    |
  4 | struct Point {
    | ^^^^^^^^^^^^ must implement `AddAssign`
note: the trait `AddAssign` must be implemented
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/arith.rs:768:1
    |
768 | pub const trait AddAssign<Rhs = Self> {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0368`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- `impl Neg for Point`: `neg(self)` takes one operand, and `Output` is its result.
- E0368, "A binary assignment operator like += or ^= was applied to a type that doesn’t support it." `Point` has `Add`, and `+=` doesn't use it: `must implement `AddAssign``, a trait of its own, with its own default `Rhs = Self`.

```console runnable
$ grep -n '^use' src/main.rs
1:use std::ops::{Add, AddAssign, Neg};
$ sed -n '31,46p' src/main.rs
impl AddAssign for Point {
    fn add_assign(&mut self, other: Point) {
        self.x += other.x;
        self.y += other.y;
    }
}

fn main() {
    let a = Point { x: 1, y: 0 };
    let b = Point { x: 2, y: 3 };
    println!("{:?}", -b);
    let mut p = a;
    p += b;
    p += b;
    println!("{p:?}");
}
$ cargo run -q
Point { x: -2, y: -3 }
Point { x: 5, y: 6 }
```

- `grep -n '^use'`: the `use` line names the three traits now.
- `add_assign(&mut self, other: Point)` changes the left operand in place. It has no `Output` and returns nothing: `p += b` is an assignment, and its value is `()`.
- `self.x += other.x` is `i32`'s `+=`, inside `Point`'s.
- `Point { x: -2, y: -3 }` is `-b`. `Point { x: 5, y: 6 }` is (1, 0) plus (2, 3) twice.

### A scalar on either side

`a * 3` and `3 * a`:

```console runnable
$ sed -n '38,60p' src/main.rs
impl Mul<i32> for Point {
    type Output = Point;

    fn mul(self, k: i32) -> Point {
        Point {
            x: self.x * k,
            y: self.y * k,
        }
    }
}

impl Mul<Point> for i32 {
    type Output = Point;

    fn mul(self, p: Point) -> Point {
        p * self
    }
}

fn main() {
    let a = Point { x: 1, y: 2 };
    println!("{:?} {:?}", a * 3, 3 * a);
}
$ cargo run -q
Point { x: 3, y: 6 } Point { x: 3, y: 6 }
```

- `impl Mul<i32> for Point`: a `Point` on the left, an `i32` on the right.
- `impl Mul<Point> for i32`: an `i32` on the left. `Mul` and `i32` are both from the standard library, which the orphan rule of [[generics-and-traits]] would normally refuse, but a local type among the trait's type arguments, `Point` in `Mul<Point>`, is enough to allow it. Its `mul` swaps the operands and calls the first impl.
- Both print `Point { x: 3, y: 6 }`.

## Operators move their operands

The Reference: "The operands of all of these operators are evaluated in value expression context so are moved or copied." `Point` is `Copy`, so that went unnoticed. A type that isn't, a signal as a list of samples, in a new package:

```console runnable
$ cargo new signal
    Creating binary (application) `signal` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::ops::Add;

#[derive(Debug, Clone, PartialEq)]
struct Signal(Vec<f64>);

impl Add for Signal {
    type Output = Signal;

    fn add(self, other: Signal) -> Signal {
        Signal(self.0.iter().zip(&other.0).map(|(a, b)| a + b).collect())
    }
}

fn main() {
    let a = Signal(vec![1.0, 2.0, 3.0]);
    let b = Signal(vec![0.5, 0.5, 0.5]);
    let sum = a + b;
    println!("{sum:?}");
    println!("{a:?}");
}
$ cargo build -q
error[E0382]: borrow of moved value: `a`
  --> src/main.rs:19:16
   |
15 |     let a = Signal(vec![1.0, 2.0, 3.0]);
   |         - move occurs because `a` has type `Signal`, which does not implement the `Copy` trait
16 |     let b = Signal(vec![0.5, 0.5, 0.5]);
17 |     let sum = a + b;
   |               ----- `a` moved due to usage in operator
18 |     println!("{sum:?}");
19 |     println!("{a:?}");
   |                ^ value borrowed here after move
   |
note: calling this operator moves the left-hand side
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/arith.rs:91:12
   |
91 |     fn add(self, rhs: Rhs) -> Self::Output;
   |            ^^^^
help: consider cloning the value if the performance cost is acceptable
   |
17 |     let sum = a.clone() + b;
   |                ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `signal` (bin "signal") due to 1 previous error
```

- `Signal(Vec<f64>)` holds a `Vec`, so it can't be `Copy`. `derive(Clone)` gives it `clone`.
- `add` pairs the samples with `zip`, adds each pair, and `collect`s the sums into a new `Vec`. `a + b` on two `&f64`s works: the standard library implements the arithmetic operators on references to numbers.
- E0382, "A variable was used after its contents have been moved elsewhere." `a + b` moved `a` into `add`, and line 19 prints it.
- The `note:` says it outright, `calling this operator moves the left-hand side`, at `fn add(self, rhs: Rhs)` in the standard library. `b` was moved too, as `rhs`, and isn't used again, so there is no error for it.
- The `help:` would clone `a`, copying its samples to add them.

`std::ops` suggests the other way: "it is probably a good idea to have both T and &T implement the traits Add<T> and Add<&T> so that generic code can be written without unnecessary cloning." Here, `Add` on references:

```console runnable
$ cat src/main.rs
use std::ops::Add;

#[derive(Debug, Clone, PartialEq)]
struct Signal(Vec<f64>);

impl Add<&Signal> for &Signal {
    type Output = Signal;

    fn add(self, other: &Signal) -> Signal {
        Signal(self.0.iter().zip(&other.0).map(|(a, b)| a + b).collect())
    }
}

impl Add for Signal {
    type Output = Signal;

    fn add(self, other: Signal) -> Signal {
        &self + &other
    }
}

fn main() {
    let a = Signal(vec![1.0, 2.0, 3.0]);
    let b = Signal(vec![0.5, 0.5, 0.5]);
    let sum = &a + &b;
    println!("{sum:?}");
    println!("{a:?} {b:?}");
    let total = sum + a;
    println!("{total:?}");
}
$ cargo run -q
Signal([1.5, 2.5, 3.5])
Signal([1.0, 2.0, 3.0]) Signal([0.5, 0.5, 0.5])
Signal([2.5, 4.5, 6.5])
```

- `impl Add<&Signal> for &Signal`: both operands are references, and `Output` is an owned `Signal`. `&a + &b` borrows both and makes a new signal.
- `impl Add for Signal` keeps `sum + a` working, by value, and calls the reference impl with `&self + &other`, so the addition is written once.
- `Signal([1.5, 2.5, 3.5])` is the sum. The second line prints `a` and `b`, still there.
- `sum + a` takes both, by value, and neither is used again: `Signal([2.5, 4.5, 6.5])`.

```console runnable
$ cargo clippy -q
```

- Clippy prints nothing: no warnings.

Comparisons are different. The Reference: "these operators implicitly take shared borrows of their operands", so `a == b` never moves either side, and `PartialEq::eq` takes `&self`.

## Indexing

`Index` makes `container[index]` work, with an index of any type the impl chooses. A grid of numbers, in a new package:

```console runnable
$ cargo new grid
    Creating binary (application) `grid` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::ops::Index;

struct Grid {
    cols: usize,
    cells: Vec<f64>,
}

impl Grid {
    fn new(rows: usize, cols: usize) -> Grid {
        Grid {
            cols,
            cells: vec![0.0; rows * cols],
        }
    }
}

impl Index<(usize, usize)> for Grid {
    type Output = f64;

    fn index(&self, (row, col): (usize, usize)) -> &f64 {
        &self.cells[row * self.cols + col]
    }
}

fn main() {
    let mut grid = Grid::new(2, 3);
    grid[(1, 2)] = 5.0;
    println!("{}", grid[(1, 2)]);
}
$ cargo build -q
warning: variable does not need to be mutable
  --> src/main.rs:26:9
   |
26 |     let mut grid = Grid::new(2, 3);
   |         ----^^^^
   |         |
   |         help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

error[E0594]: cannot assign to data in an index of `Grid`
  --> src/main.rs:27:5
   |
27 |     grid[(1, 2)] = 5.0;
   |     ^^^^^^^^^^^^^^^^^^ cannot assign
   |
   = help: trait `IndexMut` is required to modify indexed content, but it is not implemented for `Grid`

For more information about this error, try `rustc --explain E0594`.
error: could not compile `grid` (bin "grid") due to 1 previous error; 1 warning emitted
```

- `Grid` keeps its cells in one `Vec`, row after row: cell `(row, col)` is at `row * cols + col`.
- `impl Index<(usize, usize)> for Grid`: the index is a pair, a row and a column. `Idx` is a type parameter of `Index`, so a type can be indexed by several kinds of key.
- `type Output = f64;` is what one index gives. `index` returns a reference to it, `&f64`, into the grid.
- `(row, col): (usize, usize)` is a pattern in the parameter list, which takes the pair apart.
- E0594, "A non-mutable value was assigned a value." `grid[(1, 2)] = 5.0` writes through an index, and the `help:` says what that takes: `trait `IndexMut` is required to modify indexed content`.
- The warning comes from the same cause: without `IndexMut`, nothing in `main` can change `grid`, so its `mut` is unused.

The `Index` docs: "container[index] is actually syntactic sugar for *container.index(index), but only when used as an immutable value. If a mutable value is requested, IndexMut is used instead." `IndexMut`'s add: "This allows nice things such as v[index] = value."

```console runnable
$ sed -n '25,39p' src/main.rs
impl IndexMut<(usize, usize)> for Grid {
    fn index_mut(&mut self, (row, col): (usize, usize)) -> &mut f64 {
        &mut self.cells[row * self.cols + col]
    }
}

fn main() {
    let mut grid = Grid::new(2, 3);
    grid[(1, 2)] = 5.0;
    grid[(1, 2)] += 0.5;
    let cell = grid[(1, 2)];
    println!("{cell}");
}
$ cargo run -q
5.5
```

- `impl IndexMut<(usize, usize)> for Grid` has no `Output`: `IndexMut` has `Index` as a supertrait, and uses `Index`'s `Output`. Its `index_mut` returns `&mut f64`.
- `grid[(1, 2)] = 5.0` is `*grid.index_mut((1, 2)) = 5.0`, and `grid[(1, 2)] += 0.5` is `f64`'s `+=` on the same place.
- `let cell = grid[(1, 2)];` is `*grid.index((1, 2))`, which copies the `f64` out: `5.5`.

### A row as a slice

A second `Index` impl, for a `usize`, that returns a whole row:

```console runnable
$ sed -n '31,45p' src/main.rs
impl Index<usize> for Grid {
    type Output = [f64];

    fn index(&self, row: usize) -> &[f64] {
        &self.cells[row * self.cols..(row + 1) * self.cols]
    }
}

fn main() {
    let mut grid = Grid::new(2, 3);
    grid[(1, 2)] = 5.0;
    println!("{:?}", &grid[1]);
    println!("{}", grid[1][2]);
    println!("{}", grid[1].len());
}
$ cargo run -q
[0.0, 0.0, 5.0]
5
3
```

- `type Output = [f64];`, a slice, a type without a size known at compile time. `Index` declares `type Output: ?Sized;`, and the Reference says why that's needed: "There is an implicit Sized bound on associated types that can be relaxed using the special ?Sized bound."
- `&self.cells[a..b]` is a `&[f64]` into the `Vec`, which `index` returns.
- `&grid[1]` is a reference to row 1: `[0.0, 0.0, 5.0]`.
- `grid[1][2]` indexes the grid, then the slice it returned: `5`. `grid[1].len()` calls a slice method on the row: `3`.

Without the `&`:

```console runnable
$ sed -n '44,45p' src/main.rs
    let row = grid[1];
    println!("{}", row.len());
$ cargo build -q
error[E0277]: the size for values of type `[f64]` cannot be known at compilation time
  --> src/main.rs:44:9
   |
44 |     let row = grid[1];
   |         ^^^ doesn't have a size known at compile-time
   |
   = help: the trait `Sized` is not implemented for `[f64]`
   = note: all local variables must have a statically known size
help: consider borrowing here
   |
44 |     let row = &grid[1];
   |               +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `grid` (bin "grid") due to 1 previous error
```

- E0277: `grid[1]` is `*grid.index(1)`, a place of type `[f64]`, and `let row` would move it into a variable. A variable needs a size known at compile time: `all local variables must have a statically known size`.
- The `help:` borrows it, `&grid[1]`, as the line before did. An `Output` that is sized but not `Copy`, like a `String`, can't be taken out with `let s = v[i]` either: that would move it out of `v`. Borrowing is the fix there too.

### An index that's out of range

```console runnable
$ sed -n '39,43p' src/main.rs
fn main() {
    let mut grid = Grid::new(2, 3);
    grid[(1, 0)] = 7.0;
    println!("{}", grid[(0, 3)]);
}
$ cargo run -q
7
```

- `grid[(0, 3)]` is cell 0 × 3 + 3 = 3 in the `Vec`, the same cell as `(1, 0)`: `7`. Column 3 doesn't exist in a 3-column grid, and the `Vec`'s own check only catches an index past its whole length, 6.

The `Index` docs, under Panics: "May panic if the index is out of bounds." An `assert!` in `index` and `index_mut`:

```console runnable
$ sed -n '17,27p' src/main.rs
impl Index<(usize, usize)> for Grid {
    type Output = f64;

    fn index(&self, (row, col): (usize, usize)) -> &f64 {
        assert!(
            col < self.cols,
            "column {col} is out of range for {} columns",
            self.cols
        );
        &self.cells[row * self.cols + col]
    }
$ cargo run -q; echo "exit $?"

thread 'main' (37225) panicked at src/main.rs:52:24:
column 3 is out of range for 3 columns
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit 101
```

- The `assert!` is the first line of `index`, and the same one starts `index_mut`.
- `column 3 is out of range for 3 columns`, and exit status 101, a panic, as in [[error-handling]].
- `src/main.rs:52:24` isn't in `index`. Line 52 is `main`'s `println!("{}", grid[(0, 3)]);`, moved down by the ten lines of the two `assert!`s, and column 24 is its `[`. The panic is reported where the bad index was written.

Why there:

```console runnable
$ rustc --print sysroot
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
$ grep -n -B1 '^    fn index' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/ops/index.rs"
72-    #[track_caller]
73:    fn index(&self, index: Idx) -> &Self::Output;
--
178-    #[track_caller]
179:    fn index_mut(&mut self, index: Idx) -> &mut Self::Output;
```

- `rustc --print sysroot` is the toolchain's directory, here Rust 1.99.0's.
- `grep -n -B1` prints each `fn index` line of the trait definitions with the line before it: `#[track_caller]`, on `Index::index` and on `IndexMut::index_mut`.
- The Reference: "When applied to functions and methods in trait declarations, the attribute applies to all implementations." So `Grid`'s `index` has it too, and a panic inside it reports the location of the call that led to it, the indexing in `main`. That's how `v[10]` on a short `Vec` points at the line with `v[10]`, not at the standard library.

## Check yourself

```quiz
id: assoc-two-impls
question: "`Counter` implements `Source<u32>` and `Source<String>`. Why is `let first = counter.next_value();` an error?"
options:
  - text: "Both impls have a `next_value`, and nothing says which one: E0283"
    correct: true
  - text: "A trait with a type parameter can only be implemented once per type"
    why: "It can be implemented once per argument: `Source<u32>` and `Source<String>` are two, and both compiled. Only the call was ambiguous."
  - text: "`Option<_>` can't be printed"
    why: "The error is on the `let`, before any printing: `type annotations needed for `Option<_>``, with both impls listed."
explain: "\"When we use the next method on Counter, we would have to provide type annotations to indicate which implementation of Iterator we want to use.\""
```

```quiz
id: assoc-one-impl
question: "With `trait Source { type Item; … }`, a second `impl Source for Counter` with `type Item = String;` gives which error?"
options:
  - text: "E0119: conflicting implementations of `Source` for `Counter`"
    correct: true
  - text: "None: the different `Item` makes it a different impl"
    why: "The associated type is chosen by the impl, and a type has one impl of the trait. `first implementation here` pointed at line 11."
  - text: "E0283: type annotations needed"
    why: "That's the type-parameter version's error, at the call. Here the second impl itself is refused."
explain: "\"we can’t implement a trait on a type multiple times.\" That's why a call needs no annotation."
```

```quiz
id: assoc-unconstrained
question: "Why is `impl<T> Source for Counter { type Item = T; … }` refused with E0207?"
options:
  - text: "`T` appears neither in `Counter` nor in the trait, so it would be one impl per `T`, each with a different `Item`"
    correct: true
  - text: "An associated type can't be a type parameter"
    why: "`impl<T> Source for Vec<T> { type Item = T; … }` compiled: there, `T` is in the type."
  - text: "`Counter` has no field of type `T`"
    why: "That's what the `help:` would lead to, but the rule is about the impl's header: `the type parameter `T` is not constrained by the impl trait, self type, or predicates`."
explain: "Each type gets one impl of `Source`, so whatever chooses `Item` has to be part of the type."
```

```quiz
id: assoc-default-unstable
question: "On stable Rust 1.99, which of these compiles?"
options:
  - text: "`type Item;` in a trait, and `type Item = u32;` in an impl of it"
    correct: true
  - text: "`type Item = u32;` in the trait, as a default"
    why: "E0658, `associated type defaults are unstable`. \"Associated types cannot be defined in inherent implementations nor can they be given a default implementation in traits.\""
  - text: "`impl Counter { type Item = u32; }`"
    why: "E0658, `inherent associated types are unstable`. An associated type belongs to a trait and its impls."
explain: "Both unstable forms need a nightly toolchain and a `#![feature(…)]` line."
```

```quiz
id: item-mismatch-e0271
question: "`fn total<I: Iterator<Item = u32>>(items: I)` is called with `vec![10u64, 20].into_iter()`. What happens?"
options:
  - text: "E0271: the iterator yields `u64`, and the bound says `u32`"
    correct: true
  - text: "The `u64`s are converted to `u32`"
    why: "Rust doesn't convert numbers implicitly. rustc said `expected `IntoIter<u64>` to be an iterator that yields `u32`, but it yields `u64``."
  - text: "It compiles: any iterator is accepted"
    why: "`Item = u32` is part of the bound, and pointed at as `required by this bound in `total``."
explain: "\"A type mismatched an associated type of a trait.\""
```

```quiz
id: dyn-needs-item
question: "Why is `Box<dyn Iterator>` an error, E0191?"
options:
  - text: "A trait object has to fix the associated types: `dyn Iterator<Item = u32>` and `dyn Iterator<Item = String>` are different types"
    correct: true
  - text: "`Iterator` isn't dyn compatible"
    why: "`Box<dyn Iterator<Item = u32>>` compiled and ran in the same lesson. Only the missing `Item` was the problem."
  - text: "`Box` can't hold an iterator"
    why: "The standard library even implements `Iterator` for a `Box` of an iterator, which is why `total(counters(false))` worked."
explain: "The vtable's `next` returns `Option<Self::Item>`, so `Item` has to be one known type."
```

```quiz
id: rhs-default-self
question: "`impl Add for Point` names no right-hand side. What is `Rhs`?"
options:
  - text: "`Point`: the trait is `Add<Rhs = Self>`, and `Self` is `Point`"
    correct: true
  - text: "Any type: without `Rhs`, a `Point` can be added to anything"
    why: "`Millimeters(500) + Millimeters(5)` showed the opposite: with only `Add<Meters>`, rustc expected `Meters` on the right. A type is added to what its impls say."
  - text: "`Output`"
    why: "`Output` is the result type, an associated type. `Rhs` is a type parameter, the type of `add`'s `rhs`."
explain: "\"If we don’t specify a concrete type for Rhs when we implement the Add trait, the type of Rhs will default to Self, which will be the type we’re implementing Add on.\""
```

```quiz
id: units-same-type
question: "`Millimeters` has `impl Add<Meters>` only. Which of these compiles?"
options:
  - text: "`Millimeters(500) + Meters(2)`"
    correct: true
  - text: "`Meters(2) + Millimeters(500)`"
    why: "E0369: that would be `Add<Millimeters>` for `Meters`, a different impl that nobody wrote. An operator's impl is for its left operand."
  - text: "`Millimeters(500) + Millimeters(5)`"
    why: "E0308, `expected `Meters`, found `Millimeters``: the one impl's `Rhs` is `Meters`. Two `Millimeters` need `impl Add for Millimeters` too."
explain: "Each pair of operand types, in each order, is its own impl."
```

```quiz
id: add-output-bound
question: "`fn double<T: Add + Copy>(x: T) -> T { x + x }` fails with E0308. Why?"
options:
  - text: "`x + x` is a `<T as Add>::Output`, which the bound doesn't say is `T`"
    correct: true
  - text: "`x` is moved by the first `+`"
    why: "`T: Copy` lets `x` be used twice. The error was `expected type parameter `T`, found associated type`."
  - text: "Generic functions can't use operators"
    why: "They can, with the operator's trait as a bound. The fix was a stronger bound: `T: Add<Output = T> + Copy`."
explain: "An impl can set `Output` to any type, so a generic function has to constrain it to rely on it."
```

```quiz
id: add-assign-separate
question: "`Point` implements `Add`. What does `p += b` need?"
options:
  - text: "An impl of `AddAssign`, whose `add_assign` takes `&mut self`"
    correct: true
  - text: "Nothing: `+=` uses `Add` and assigns the result"
    why: "rustc refused it with E0368, `cannot use `+=` on type `Point``, and `must implement `AddAssign``."
  - text: "`Point` to be `Copy`"
    why: "It was already `Copy`, and `+=` still failed. A compound assignment has a trait of its own."
explain: "`add_assign` changes the left operand in place and returns nothing."
```

```quiz
id: operator-moves
question: "`Signal` holds a `Vec<f64>` and implements `Add` by value. After `let sum = a + b;`, what about `a`?"
options:
  - text: "It was moved into `add`; printing it is E0382"
    correct: true
  - text: "It's still usable: operators borrow their operands"
    why: "Arithmetic operators take their operands by value: \"evaluated in value expression context so are moved or copied.\" The note said `calling this operator moves the left-hand side`."
  - text: "It's usable, because `Signal` derives `Clone`"
    why: "`Clone` doesn't make moves copies; only `Copy` does. rustc's help was to call `a.clone()` explicitly."
explain: "`impl Add<&Signal> for &Signal` lets `&a + &b` borrow both, and return an owned `Signal`."
```

```quiz
id: index-assign
question: "`Grid` implements `Index<(usize, usize)>` only. What does `grid[(1, 2)] = 5.0` give?"
options:
  - text: "E0594: assigning through an index needs `IndexMut`"
    correct: true
  - text: "It works: `index` returns a reference into the grid"
    why: "A shared reference, `&f64`, which can't be written through. `trait `IndexMut` is required to modify indexed content`."
  - text: "E0277: `f64` doesn't implement `IndexMut`"
    why: "`IndexMut` is for the container, `Grid`, not for the element."
explain: "\"If a mutable value is requested, IndexMut is used instead.\""
```

```quiz
id: index-track-caller
question: "An `assert!` inside `Grid`'s `index` fails. Where does the panic message say it happened?"
options:
  - text: "At the `grid[…]` expression in the calling code"
    correct: true
  - text: "At the `assert!` inside `index`"
    why: "The run said `src/main.rs:52:24`, `main`'s indexing, not a line of `index`."
  - text: "In the standard library's `index.rs`"
    why: "That's where `#[track_caller]` is written, on the trait's method, and it makes every impl report its caller instead."
explain: "\"When applied to functions and methods in trait declarations, the attribute applies to all implementations.\""
```

```quiz
id: not-overloadable
question: "Which operator can a type overload?"
options:
  - text: "`!`, through `std::ops::Not`"
    correct: true
  - text: "`&&`"
    why: "\"Note that the && and || operators are currently not supported for overloading.\" They short-circuit, which a method call can't do."
  - text: "`=`"
    why: "\"since the assignment operator (=) has no backing trait, there is no way of overloading its semantics.\" Compound assignments like `+=` do have traits."
explain: "\"Only operators backed by traits can be overloaded.\" New operators can't be made either."
```

```command
id: explain-e0207
question: "Print rustc's long explanation of the error an impl gets when its type parameter appears in neither the type nor the trait."
accept: [rustc --explain E0207]
pattern: '^rustc --explain E0207( \| (head|less).*)?$'
placeholder: rustc …
```

## Practice

```task
id: vec2-operators
title: Operators for a vector
goal: |
  `~/lab/crates/vec2` has a `Vec2`, a vector in the plane with `f64` coordinates, and no operators. Give it the ones a reader of geometry code would expect:

  - `a + b`, `a - b` and `-a`, each coordinate on its own
  - `v * k` and `k * v` for an `f64` `k`, which scale both coordinates
  - `p += v` and `p -= v`, which change `p` in place
  - `.sum()` over an iterator of `Vec2`s, which adds them up, and gives `Vec2::new(0.0, 0.0)` for none
hints:
  - "Each operator is a trait in `std::ops`: `Add`, `Sub`, `Neg`, `Mul`, `AddAssign` and `SubAssign`. `Vec2` is `Copy`, so they can all take their operands by value."
  - "`v * k` is `impl Mul<f64> for Vec2`, and `k * v` is `impl Mul<Vec2> for f64`, an impl for the left operand's type. The orphan rule allows it, since `Vec2` is one of the trait's type arguments."
  - "`add_assign` can reuse `+`: `*self = *self + other;`."
  - "`.sum()` needs `std::iter::Sum` for `Vec2`: `fn sum<I: Iterator<Item = Vec2>>(vectors: I) -> Vec2`. `fold` from `Vec2::default()`, which derives to (0, 0), handles the empty iterator."
folder: /home/learner/lab/crates/vec2
setup: |
  @include shared/associated-types-and-operators.sh
checks:
  - name: vec2 passes the tests
    run: |
      sy-test /home/learner/lab/crates/vec2 <<'RS'
      use vec2::Vec2;

      #[test]
      fn add_subtract_and_negate() {
          let a = Vec2::new(1.0, 2.0);
          let b = Vec2::new(0.5, -1.0);
          assert_eq!(a + b, Vec2::new(1.5, 1.0));
          assert_eq!(a - b, Vec2::new(0.5, 3.0));
          assert_eq!(b - a, Vec2::new(-0.5, -3.0));
          assert_eq!(-a, Vec2::new(-1.0, -2.0));
          assert_eq!(-b, Vec2::new(-0.5, 1.0));
      }

      #[test]
      fn scale_from_either_side() {
          let v = Vec2::new(1.5, -2.0);
          assert_eq!(v * 2.0, Vec2::new(3.0, -4.0));
          assert_eq!(2.0 * v, Vec2::new(3.0, -4.0));
          assert_eq!(v * 0.5, Vec2::new(0.75, -1.0));
      }

      #[test]
      fn add_and_subtract_in_place() {
          let mut p = Vec2::new(0.0, 0.0);
          p += Vec2::new(1.0, 1.0);
          p += Vec2::new(2.0, 0.5);
          assert_eq!(p, Vec2::new(3.0, 1.5));
          p -= Vec2::new(3.0, 3.0);
          assert_eq!(p, Vec2::new(0.0, -1.5));
      }

      #[test]
      fn sum_a_path() {
          let path = [Vec2::new(1.0, 0.0), Vec2::new(0.0, 2.0), Vec2::new(-3.0, 1.0)];
          let end: Vec2 = path.iter().copied().sum();
          assert_eq!(end, Vec2::new(-2.0, 3.0));
          let nowhere: Vec2 = Vec::<Vec2>::new().into_iter().sum();
          assert_eq!(nowhere, Vec2::new(0.0, 0.0));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/vec2
    expect: ok
solution: |
  cd /home/learner/lab/crates/vec2
  cat > src/lib.rs <<'RS'
  //! A vector in the plane, with `f64` coordinates.

  use std::iter::Sum;
  use std::ops::{Add, AddAssign, Mul, Neg, Sub, SubAssign};

  #[derive(Debug, Clone, Copy, PartialEq, Default)]
  pub struct Vec2 {
      pub x: f64,
      pub y: f64,
  }

  impl Vec2 {
      pub fn new(x: f64, y: f64) -> Vec2 {
          Vec2 { x, y }
      }
  }

  impl Add for Vec2 {
      type Output = Vec2;

      fn add(self, other: Vec2) -> Vec2 {
          Vec2::new(self.x + other.x, self.y + other.y)
      }
  }

  impl Sub for Vec2 {
      type Output = Vec2;

      fn sub(self, other: Vec2) -> Vec2 {
          Vec2::new(self.x - other.x, self.y - other.y)
      }
  }

  impl Neg for Vec2 {
      type Output = Vec2;

      fn neg(self) -> Vec2 {
          Vec2::new(-self.x, -self.y)
      }
  }

  impl Mul<f64> for Vec2 {
      type Output = Vec2;

      fn mul(self, k: f64) -> Vec2 {
          Vec2::new(self.x * k, self.y * k)
      }
  }

  impl Mul<Vec2> for f64 {
      type Output = Vec2;

      fn mul(self, v: Vec2) -> Vec2 {
          v * self
      }
  }

  impl AddAssign for Vec2 {
      fn add_assign(&mut self, other: Vec2) {
          *self = *self + other;
      }
  }

  impl SubAssign for Vec2 {
      fn sub_assign(&mut self, other: Vec2) {
          *self = *self - other;
      }
  }

  impl Sum for Vec2 {
      fn sum<I: Iterator<Item = Vec2>>(vectors: I) -> Vec2 {
          vectors.fold(Vec2::default(), |total, v| total + v)
      }
  }
  RS
  cargo build
```

```task
id: poly-references
title: Polynomials by reference
goal: |
  `~/lab/crates/poly` has a `Poly`, a polynomial with integer coefficients, stored from the constant term up: `Poly::new(vec![1, 0, 3])` is 1 + 3x². It implements `Add` by value, so `p + q` moves both. Keep `p + q`, and add operators that leave their operands usable:

  - `&p + &q`, the sum, and `&p * &q`, the product, each a new `Poly`
  - `-&p`, every coefficient negated
  - `p[i]`, the coefficient of xⁱ, which is 0 for any `i` past the last coefficient
hints:
  - "Implement the traits for `&Poly`: `impl Add<&Poly> for &Poly`, with `type Output = Poly`, an owned result. `impl Neg for &Poly` is the same for one operand."
  - "Move the adding into the reference impl, and make the by-value `add` call it: `&self + &other`."
  - "A product of polynomials with n and m coefficients has n + m - 1, and the term for `a[i]` times `b[j]` goes to `i + j`. The zero polynomial has no coefficients at all, so it needs a case of its own: n + m - 1 would underflow."
  - "Build each result with `Poly::new`, which drops zeros at the end, so that `&p + &(-&p)` equals `Poly::new(vec![])`."
  - "`impl Index<usize> for Poly` with `type Output = i64`. `self.coeffs.get(power).unwrap_or(&0)` returns a reference to a coefficient, or to a constant 0, which lives as long as the program."
folder: /home/learner/lab/crates/poly
setup: |
  @include shared/associated-types-and-operators.sh
checks:
  - name: poly passes the tests
    run: |
      sy-test /home/learner/lab/crates/poly <<'RS'
      use poly::Poly;

      fn p(coeffs: &[i64]) -> Poly {
          Poly::new(coeffs.to_vec())
      }

      #[test]
      fn add_by_reference_keeps_both() {
          let a = p(&[1, 2]);
          let b = p(&[0, -2, 3]);
          assert_eq!(&a + &b, p(&[1, 0, 3]));
          assert_eq!(&b + &a, p(&[1, 0, 3]));
          assert_eq!(a, p(&[1, 2]));
          assert_eq!(a + b, p(&[1, 0, 3]));
      }

      #[test]
      fn sums_drop_zeros_at_the_end() {
          assert_eq!(&p(&[1, 2, 3]) + &p(&[0, 0, -3]), p(&[1, 2]));
      }

      #[test]
      fn multiply() {
          let a = p(&[1, 2]);
          let b = p(&[0, -2, 3]);
          assert_eq!(&a * &b, p(&[0, -2, -1, 6]));
          assert_eq!(&b * &a, p(&[0, -2, -1, 6]));
          assert_eq!(&a * &a, p(&[1, 4, 4]));
      }

      #[test]
      fn zero_times_anything_is_zero() {
          let zero = p(&[]);
          let a = p(&[1, 2]);
          assert_eq!(&zero * &a, zero);
          assert_eq!(&a * &zero, zero);
          assert_eq!(&zero * &zero, zero);
      }

      #[test]
      fn negate() {
          let a = p(&[1, -2, 0, 4]);
          assert_eq!(-&a, p(&[-1, 2, 0, -4]));
          assert_eq!(&a + &(-&a), p(&[]));
      }

      #[test]
      fn coefficients_by_index() {
          let q = p(&[7, 0, -1]);
          assert_eq!(q[0], 7);
          assert_eq!(q[1], 0);
          assert_eq!(q[2], -1);
          assert_eq!(q[3], 0);
          assert_eq!(q[100], 0);
          assert_eq!(p(&[])[0], 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/poly
    expect: ok
solution: |
  cd /home/learner/lab/crates/poly
  cat > src/lib.rs <<'RS'
  //! Polynomials with integer coefficients.

  use std::ops::{Add, Index, Mul, Neg};

  /// A polynomial, as its coefficients from the constant term up: `[1, 0, 3]` is 1 + 3x².
  #[derive(Debug, Clone, PartialEq)]
  pub struct Poly {
      coeffs: Vec<i64>,
  }

  impl Poly {
      /// The polynomial with these coefficients, constant term first. Zeros at the end are dropped,
      /// so that equal polynomials are equal values: `Poly::new(vec![1, 2, 0])` is 1 + 2x.
      pub fn new(mut coeffs: Vec<i64>) -> Poly {
          while coeffs.last() == Some(&0) {
              coeffs.pop();
          }
          Poly { coeffs }
      }
  }

  impl Add<&Poly> for &Poly {
      type Output = Poly;

      fn add(self, other: &Poly) -> Poly {
          let mut sum = vec![0; self.coeffs.len().max(other.coeffs.len())];
          for (i, c) in self.coeffs.iter().enumerate() {
              sum[i] += c;
          }
          for (i, c) in other.coeffs.iter().enumerate() {
              sum[i] += c;
          }
          Poly::new(sum)
      }
  }

  impl Add for Poly {
      type Output = Poly;

      fn add(self, other: Poly) -> Poly {
          &self + &other
      }
  }

  impl Mul<&Poly> for &Poly {
      type Output = Poly;

      fn mul(self, other: &Poly) -> Poly {
          if self.coeffs.is_empty() || other.coeffs.is_empty() {
              return Poly::new(Vec::new());
          }
          let mut product = vec![0; self.coeffs.len() + other.coeffs.len() - 1];
          for (i, a) in self.coeffs.iter().enumerate() {
              for (j, b) in other.coeffs.iter().enumerate() {
                  product[i + j] += a * b;
              }
          }
          Poly::new(product)
      }
  }

  impl Neg for &Poly {
      type Output = Poly;

      fn neg(self) -> Poly {
          Poly::new(self.coeffs.iter().map(|c| -c).collect())
      }
  }

  impl Index<usize> for Poly {
      type Output = i64;

      /// The coefficient of x to the power `power`, which is 0 past the last one.
      fn index(&self, power: usize) -> &i64 {
          self.coeffs.get(power).unwrap_or(&0)
      }
  }
  RS
  cargo build
```

```task
id: container-items
title: Containers with an item type
goal: |
  `~/lab/crates/container` has the Reference's `Container` trait, for collections that start empty and take one item at a time, with an associated type `Item` and an impl for `Vec<T>`. Extend it:

  - a method `size(&self) -> usize`, the number of items
  - an impl for `String`, whose items are `char`s, and whose size counts `char`s, not bytes
  - an impl for `BTreeSet<T>`, for any `T: Ord`, where an item already in the set isn't added twice
  - `fill(items)`, a function that makes a container of any type `C: Container` from anything iterable whose items are `C::Item`, inserted in order
  - `fill_sorted(items)`, the same, but inserted from the smallest item to the largest
hints:
  - "Add `fn size(&self) -> usize;` to the trait, and write it in each impl: `len()` for a `Vec` and a `BTreeSet`, and `chars().count()` for a `String`, whose `len()` is in bytes."
  - "`BTreeSet` has an `insert` of its own, which returns whether the item was new. Inside the impl, `self.insert(item);` calls that one, since a type's own methods come before trait methods, and `BTreeSet::insert(self, item);` says so outright."
  - "`fn fill<C, I>(items: I) -> C where C: Container, I: IntoIterator<Item = C::Item>`: the bound on `I` ties its items to the container's. The body starts from `C::empty()`."
  - "`fill_sorted` needs `C::Item: Ord` too. Collect the items into a `Vec<C::Item>`, `sort` it, and pass it to `fill`."
  - "A test calls `Container::insert(&mut s, 'é')` on a `String`, since `String` has an `insert(index, ch)` of its own, which `s.insert(…)` would find first. The next lesson is about such names."
folder: /home/learner/lab/crates/container
setup: |
  @include shared/associated-types-and-operators.sh
checks:
  - name: container passes the tests
    run: |
      sy-test /home/learner/lab/crates/container <<'RS'
      use container::{Container, fill, fill_sorted};
      use std::collections::BTreeSet;

      #[test]
      fn fill_a_vec_in_order() {
          let v: Vec<i32> = fill([3, 1, 2]);
          assert_eq!(v, [3, 1, 2]);
          assert_eq!(v.size(), 3);
      }

      #[test]
      fn fill_a_string_with_chars() {
          let s: String = fill("héllo".chars());
          assert_eq!(s, "héllo");
          assert_eq!(s.size(), 5, "five chars, in six bytes");
          assert_eq!(String::empty().size(), 0);
      }

      #[test]
      fn fill_a_set() {
          let set: BTreeSet<&str> = fill(["b", "a", "b"]);
          assert_eq!(set.size(), 2);
          assert_eq!(set.into_iter().collect::<Vec<_>>(), ["a", "b"]);
      }

      #[test]
      fn fill_from_owned_strings() {
          let names: Vec<String> = fill(vec!["Ada".to_string(), "Grace".to_string()]);
          assert_eq!(names, ["Ada", "Grace"]);
      }

      #[test]
      fn fill_sorted_inserts_from_the_smallest() {
          let s: String = fill_sorted("rust".chars());
          assert_eq!(s, "rstu");
          let v: Vec<i32> = fill_sorted(vec![3, 1, 2]);
          assert_eq!(v, [1, 2, 3]);
      }

      #[test]
      fn insert_one_at_a_time() {
          let mut s = String::empty();
          Container::insert(&mut s, 'é');
          Container::insert(&mut s, '!');
          assert_eq!(s, "é!");
          assert_eq!(s.size(), 2);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/container
    expect: ok
solution: |
  cd /home/learner/lab/crates/container
  cat > src/lib.rs <<'RS'
  //! Collections that start empty and take one item at a time, as in the Reference's `Container`.

  use std::collections::BTreeSet;

  /// A collection that starts empty and takes one item at a time.
  pub trait Container {
      /// The type of the items it holds.
      type Item;

      /// A container with no items.
      fn empty() -> Self;

      /// Adds one item.
      fn insert(&mut self, item: Self::Item);

      /// The number of items in it.
      fn size(&self) -> usize;
  }

  impl<T> Container for Vec<T> {
      type Item = T;

      fn empty() -> Vec<T> {
          Vec::new()
      }

      fn insert(&mut self, item: T) {
          self.push(item);
      }

      fn size(&self) -> usize {
          self.len()
      }
  }

  impl Container for String {
      type Item = char;

      fn empty() -> String {
          String::new()
      }

      fn insert(&mut self, item: char) {
          self.push(item);
      }

      fn size(&self) -> usize {
          self.chars().count()
      }
  }

  impl<T: Ord> Container for BTreeSet<T> {
      type Item = T;

      fn empty() -> BTreeSet<T> {
          BTreeSet::new()
      }

      fn insert(&mut self, item: T) {
          BTreeSet::insert(self, item);
      }

      fn size(&self) -> usize {
          self.len()
      }
  }

  /// A container of type `C` holding `items`, inserted in the order they come.
  pub fn fill<C, I>(items: I) -> C
  where
      C: Container,
      I: IntoIterator<Item = C::Item>,
  {
      let mut container = C::empty();
      for item in items {
          container.insert(item);
      }
      container
  }

  /// A container of type `C` holding `items`, inserted from the smallest to the largest.
  pub fn fill_sorted<C, I>(items: I) -> C
  where
      C: Container,
      C::Item: Ord,
      I: IntoIterator<Item = C::Item>,
  {
      let mut items: Vec<C::Item> = items.into_iter().collect();
      items.sort();
      fill(items)
  }
  RS
  cargo build
```
