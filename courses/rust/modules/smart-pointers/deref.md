---
id: deref
title: "Deref"
summary: "`*` follows a reference, and a box too. This lesson builds the Book's `MyBox`, reads E0614 when `*` won't work on it, and implements `Deref` so it does. It follows deref coercion from `&MyBox<String>` to `&str`, adds `DerefMut` for the mutable side, and meets the one coercion Rust never does, `&` to `&mut`. It lists the places in a program where coercion happens and the method lookup that looks through `Deref` on every call, then the places it stops: a generic bound and a `match` pattern. It ends with when a type should implement `Deref` at all."
minutes: 40
objectives:
  - "Explain what `*` does on a reference, a box and a type that implements `Deref`, and why `*` on your own type can't move the value out"
  - "Implement `Deref` and `DerefMut` for a wrapper type"
  - "Follow deref coercion through a chain of `deref` calls, and name the places in a program where it happens"
  - "Predict which method a call on a smart pointer runs, and explain why a generic smart pointer has associated functions instead of methods"
  - "Fix the errors where coercion doesn't apply, a generic bound or a `match` pattern, with `&*`, `as_str` and `as_deref`"
  - "Decide whether a type should implement `Deref`"
sources:
  - title: The Rust Programming Language, Treating Smart Pointers Like Regular References
    url: https://doc.rust-lang.org/book/ch15-02-deref.html
  - title: The standard library, Deref
    url: https://doc.rust-lang.org/std/ops/trait.Deref.html
  - title: The standard library, DerefMut
    url: https://doc.rust-lang.org/std/ops/trait.DerefMut.html
  - title: The Rust Reference, Type coercions
    url: https://doc.rust-lang.org/reference/type-coercions.html
  - title: The Rust Reference, Method-call expressions
    url: https://doc.rust-lang.org/reference/expressions/method-call-expr.html
  - title: The Rust Reference, Array and array index expressions
    url: https://doc.rust-lang.org/reference/expressions/array-expr.html
  - title: Rust error codes, E0614
    url: https://doc.rust-lang.org/error_codes/E0614.html
  - title: The standard library, Option::as_deref
    url: https://doc.rust-lang.org/std/option/enum.Option.html#method.as_deref
  - title: Rust API Guidelines, Predictability
    url: https://rust-lang.github.io/api-guidelines/predictability.html
  - title: Clippy lints
    url: https://rust-lang.github.io/rust-clippy/stable/index.html
resources:
  - title: The standard library, String, methods from Deref
    url: https://doc.rust-lang.org/std/string/struct.String.html#deref-methods-str
    kind: reference
    note: "The `str` methods every `String` has through `Deref`, listed on `String`'s own page under \"Methods from Deref<Target = str>\"."
  - title: Rust Design Patterns, Deref polymorphism
    url: https://rust-unofficial.github.io/patterns/anti_patterns/deref.html
    kind: guide
    note: "Why implementing `Deref` from one struct to another, to borrow its methods the way a subclass would, is an anti-pattern, and what to write instead."
---

## Following a pointer

[[ownership]] used `*` to follow a reference to the value it points to, and the last lesson used it on a box. This lesson is about what `*` needs to work, and what Rust does with it that you never write. The Book starts with a reference to an `i32`, in a package named `deref-example` as in the Book, and leaves out the `*`:

```console runnable
$ cargo new deref-example
    Creating binary (application) `deref-example` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let x = 5;
    let y = &x;

    assert_eq!(5, x);
    assert_eq!(5, y);
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0277]: can't compare `{integer}` with `&{integer}`
 --> src/main.rs:6:5
  |
6 |     assert_eq!(5, y);
  |     ^^^^^^^^^^^^^^^^ no implementation for `{integer} == &{integer}`
  |
  = help: the trait `PartialEq<&{integer}>` is not implemented for `{integer}`
  = help: the following other types implement trait `PartialEq<Rhs>`:
            f128
            f16
            f32
            f64
            i128
            i16
            i32
            i64
          and 8 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "can't compare `{integer}` with `&{integer}`". `assert_eq!` compares its two arguments with `==`, and `==` needs a `PartialEq` implementation between the two types. There is one between two numbers, and none between a number and a reference to one.
- `{integer}` is rustc's name for an integer whose type isn't settled yet. The second help lists the number types that do implement `PartialEq`, and "and 8 others" stands for the rest.
- The Book: "Comparing a number and a reference to a number isn't allowed because they're different types."

With the `*`, and a box next to the reference:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let y = &x;
    let z = Box::new(x);

    assert_eq!(5, *y);
    assert_eq!(5, *z);
    println!("x = {x}, *y = {}, *z = {}", *y, *z);
}
$ cargo run -q
x = 5, *y = 5, *z = 5
```

- `*y` follows the reference to `x`'s 5.
- `Box::new(x)` copies the 5 into a box, since an `i32` is `Copy`, and `*z` follows the box's pointer to it. The Book: "we can use the dereference operator to follow the box's pointer in the same way that we did when y was a reference."
- Both asserts pass, and the three values print as 5.

## A pointer of your own

What lets `*` work on a box? To find out, the Book builds its own: `MyBox<T>`, a tuple struct with one field, which is how `Box<T>` is defined too. One difference: "Our version will not store its data on the heap." The value sits in the struct; this lesson is about how `*` and the rest of the language treat it. Listing 15-9:

```console runnable
$ cat src/main.rs
struct MyBox<T>(T);

impl<T> MyBox<T> {
    fn new(x: T) -> MyBox<T> {
        MyBox(x)
    }
}

fn main() {
    let x = 5;
    let y = MyBox::new(x);

    assert_eq!(5, x);
    assert_eq!(5, *y);
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0614]: type `MyBox<{integer}>` cannot be dereferenced
  --> src/main.rs:14:19
   |
14 |     assert_eq!(5, *y);
   |                   ^^ can't be dereferenced

For more information about this error, try `rustc --explain E0614`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- [E0614](https://doc.rust-lang.org/error_codes/E0614.html), "type `MyBox<{integer}>` cannot be dereferenced", under the `*y`. The first `assert_eq!` compiled: `x` is a plain number.
- The error page: "Only types implementing std::ops::Deref can be dereferenced (such as &T)."

## Implementing Deref

`Deref`, in `std::ops`, has an associated type and one method:

```rust
pub trait Deref {
    type Target: ?Sized;

    // Required method
    fn deref(&self) -> &Self::Target;
}
```

- `Target` is the type that `*` gives. It's an associated type, as `TryFrom`'s `Error` was in [[generics-and-traits]]: each implementation picks its own.
- `?Sized`, from the same module, allows a `Target` whose size is only known at run time: `String`'s target is `str` and `Vec<T>`'s is `[T]`, the dynamically sized types of the last lesson.
- `deref` borrows the pointer and returns a reference to what it points to.

Listing 15-10, with three more lines at the end:

```console runnable
$ cat src/main.rs
use std::ops::Deref;

struct MyBox<T>(T);

impl<T> MyBox<T> {
    fn new(x: T) -> MyBox<T> {
        MyBox(x)
    }
}

impl<T> Deref for MyBox<T> {
    type Target = T;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

fn main() {
    let x = 5;
    let y = MyBox::new(x);

    assert_eq!(5, x);
    assert_eq!(5, *y);
    assert_eq!(5, *(y.deref()));

    let r: &i32 = y.deref();
    let n: i32 = *y;
    println!("*y = {}, r = {r}, n = {n}", *y);
}
$ cargo run -q
*y = 5, r = 5, n = 5
```

- `type Target = T;`: a `MyBox<T>` dereferences to a `T`. `deref` returns `&self.0`, a reference to the field.
- `assert_eq!(5, *y)` compiles now. The Book: "When we entered *y in Listing 15-9, behind the scenes Rust actually ran this code: *(y.deref())". The third `assert_eq!` writes that out, and it passes too.
- `y.deref()` on its own is a `&i32`, `r`, which prints as 5.
- `*y` is an `i32`, and since `i32` is `Copy`, `let n: i32 = *y;` copies it out.

`deref` returns a reference and not the value because, in the Book's words, "If the deref method returned the value directly instead of a reference to the value, the value would be moved out of self." And the replacement happens once for each `*` you write: "Because the substitution of the * operator does not recurse infinitely, we end up with data of type i32".

## Moving out through Deref

From here on, `MyBox` lives in its own file, `src/mybox.rs`, declared with `mod mybox;` as in [[modules-and-crates]], so the programs show only `main`:

```console runnable
$ cat src/mybox.rs
use std::ops::Deref;

pub struct MyBox<T>(T);

impl<T> MyBox<T> {
    pub fn new(x: T) -> MyBox<T> {
        MyBox(x)
    }
}

impl<T> Deref for MyBox<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.0
    }
}
```

- `MyBox` and `new` are `pub` so `main.rs` can use them. The field stays private: code outside the module reaches the value only through `Deref`.
- `deref` returns `&T`, which is `&Self::Target` written out.

The last lesson moved a `String` out of a box with `let s = *b;`. With `MyBox`:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn main() {
    let m = MyBox::new(String::from("Rust"));
    let s: String = *m;
    println!("{s}");
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0507]: cannot move out of dereference of `MyBox<String>`
 --> src/main.rs:7:21
  |
7 |     let s: String = *m;
  |                     ^^ move occurs because value has type `String`, which does not implement the `Copy` trait
  |
help: consider removing the dereference here
  |
7 -     let s: String = *m;
7 +     let s: String = m;
  |
help: consider cloning the value if the performance cost is acceptable
  |
7 -     let s: String = *m;
7 +     let s: String = m.clone();
  |

For more information about this error, try `rustc --explain E0507`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- [E0507](https://doc.rust-lang.org/error_codes/E0507.html), "cannot move out of dereference of `MyBox<String>`". `*m` is `*(m.deref())`: the `String` behind the `&String` that `deref` returned, and nothing can be moved out from behind a reference.
- The first help, "consider removing the dereference here", doesn't work: `let s: String = m;` is E0308, expected `String`, found `MyBox<String>`.
- The second does. `MyBox` has no `clone` of its own, so `m.clone()` finds `String`'s through `Deref` and returns a new `String`. The section on methods below shows how.

Moving out with `*` is the special case the last lesson quoted, built into the language for `Box` alone. A `Deref` you write, and the other smart pointers in this module, give `*` a reference and nothing more.

## Deref coercion

The Book: "Deref coercion converts a reference to a type that implements the Deref trait into a reference to another type." It runs where a function's parameter and the argument passed don't have the same type. Listings 15-11 to 15-13 in one program, with a third call:

```console runnable
$ cat src/main.rs
mod mybox;

use std::ops::Deref;

use mybox::MyBox;

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    hello(&m);
    hello(&(*m)[..]);
    hello(m.deref().deref());
}
$ cargo run -q
Hello, Rust!
Hello, Rust!
Hello, Rust!
```

- `hello` takes a `&str`, and `hello(&m)` passes a `&MyBox<String>`. The compiler calls `MyBox`'s `deref`, which gives a `&String`. That isn't a `&str` either, and `String` implements `Deref<Target = str>`, so it calls `String`'s `deref` too. The Book: "Rust will analyze the types and use Deref::deref as many times as necessary to get a reference to match the parameter's type."
- `hello(&(*m)[..])` is Listing 15-13, what you'd write without coercion: `*m` is the `String`, `[..]` slices all of it, a `str`, and `&` borrows that.
- `hello(m.deref().deref())` makes the compiler's two calls by hand. Calling `deref` needs the trait in scope, hence `use std::ops::Deref;`, as for any trait's method in [[generics-and-traits]].
- All three print the same. The Book: "The number of times that Deref::deref needs to be inserted is resolved at compile time, so there is no runtime penalty for taking advantage of deref coercion!"

[[ownership]] passed a `&String` where a `&str` was wanted: that was this coercion, one step long. A box in a box takes three:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn main() {
    let m = MyBox::new(MyBox::new(String::from("Rust")));
    hello(&m);
    println!("{} has {} bytes", m.to_uppercase(), m.len());
}
$ cargo run -q
Hello, Rust!
RUST has 4 bytes
```

- `&m` is a `&MyBox<MyBox<String>>`. Three `deref`s turn it into a `&str`: to the inner `MyBox`, to the `String`, to the `str`.
- `m.to_uppercase()` finds `str`'s method three steps down, and `m.len()` finds `String`'s two steps down: "RUST", 4 bytes. That is method lookup rather than coercion, and it has a section of its own below.

## DerefMut

The Book lists three coercions:

- "From &T to &U when T: Deref<Target=U>"
- "From &mut T to &mut U when T: DerefMut<Target=U>"
- "From &mut T to &U when T: Deref<Target=U>"

The second needs a trait `MyBox` doesn't have yet:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn main() {
    let mut m = MyBox::new(String::from("Rust"));
    m.push_str("acean");
    println!("{}", *m);
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
warning: variable does not need to be mutable
 --> src/main.rs:6:9
  |
6 |     let mut m = MyBox::new(String::from("Rust"));
  |         ----^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

error[E0596]: cannot borrow data in dereference of `MyBox<String>` as mutable
 --> src/main.rs:7:5
  |
7 |     m.push_str("acean");
  |     ^ cannot borrow as mutable
  |
  = help: trait `DerefMut` is required to modify through a dereference, but it is not implemented for `MyBox<String>`

For more information about this error, try `rustc --explain E0596`.
warning: `deref-example` (bin "deref-example") generated 1 warning
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error; 1 warning emitted
```

- [E0596](https://doc.rust-lang.org/error_codes/E0596.html), "cannot borrow data in dereference of `MyBox<String>` as mutable". `push_str` takes `&mut self`, so it needs a `&mut String`, and `deref` only gives a `&String`.
- The help names the fix: "trait `DerefMut` is required to modify through a dereference, but it is not implemented for `MyBox<String>`".
- The warning comes first. The call went through `deref`, which borrows `m` immutably, so nothing borrowed `m` mutably, and rustc says its `mut` isn't needed.

`DerefMut` is the mutable twin:

```rust
pub trait DerefMut: Deref {
    // Required method
    fn deref_mut(&mut self) -> &mut Self::Target;
}
```

- `Deref` is a supertrait, as `Clone` is for `Copy` in [[generics-and-traits]]: a type implements `Deref` first, and `DerefMut` uses its `Target`.
- `deref_mut` borrows the pointer mutably and returns a mutable reference to the target.

```console runnable
$ cat src/mybox.rs
use std::ops::{Deref, DerefMut};

pub struct MyBox<T>(T);

impl<T> MyBox<T> {
    pub fn new(x: T) -> MyBox<T> {
        MyBox(x)
    }
}

impl<T> Deref for MyBox<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.0
    }
}

impl<T> DerefMut for MyBox<T> {
    fn deref_mut(&mut self) -> &mut T {
        &mut self.0
    }
}
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn shout(name: &mut String) {
    name.make_ascii_uppercase();
    hello(name);
}

fn main() {
    let mut m = MyBox::new(String::from("Rust"));
    m.push_str("acean");
    hello(&m);
    shout(&mut m);
    *m = String::from("Ferris");
    hello(&m);
}
$ cargo run -q
Hello, Rustacean!
Hello, RUSTACEAN!
Hello, Ferris!
```

- `mybox.rs` imports both traits and adds `deref_mut`, which returns `&mut self.0`.
- `m.push_str("acean")` compiles now. The call goes through `deref_mut` to the `String`: "Rustacean".
- `shout(&mut m)` passes a `&mut MyBox<String>` where a `&mut String` is wanted: the second coercion.
- Inside `shout`, `hello(name)` passes a `&mut String` where a `&str` is wanted: the third, mutable to shared and `String` to `str` in one go. "Hello, RUSTACEAN!"
- `*m = String::from("Ferris");` assigns through `*`. The `DerefMut` docs: "In mutable contexts, *v (where T is neither a reference nor a raw pointer) is equivalent to *DerefMut::deref_mut(&mut v)." The old `String` is dropped and the new one takes its place in the field.

The coercion missing from the list goes the other way, from `&` to `&mut`:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn shout(name: &mut String) {
    name.make_ascii_uppercase();
    hello(name);
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    shout(&m);
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0308]: mismatched types
  --> src/main.rs:16:11
   |
16 |     shout(&m);
   |     ----- ^^ types differ in mutability
   |     |
   |     arguments to this function are incorrect
   |
   = note: expected mutable reference `&mut String`
                      found reference `&MyBox<String>`
note: function defined here
  --> src/main.rs:9:4
   |
 9 | fn shout(name: &mut String) {
   |    ^^^^^ -----------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- E0308, "types differ in mutability": `shout` wants a `&mut String`, and the argument is a `&MyBox<String>`.
- The Book: "Immutable references will never coerce to mutable references." A `&mut` must be the only reference to its data, and a `&` makes no such promise: other `&`s to `m` could exist. The fix is in `main`: `let mut m`, and `shout(&mut m)`.

## Where coercion happens

The compiler doesn't try coercions everywhere. The Reference: "A coercion can only occur at certain coercion sites in a program; these are typically places where the desired type is explicit or can be derived by propagation from explicit types (without type inference)." The sites are:

- a `let` with a type, and `static` and `const` items
- the arguments of a function call
- the fields of a struct, union or enum variant being built
- a function's result: its final expression, or a `return`
- the value on the right of an assignment

One of each, all turning a `&MyBox<String>` into a `&str`:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

struct Greeting<'a> {
    name: &'a str,
}

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn as_text(m: &MyBox<String>) -> &str {
    m
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    let other = MyBox::new(String::from("Ferris"));

    let a: &str = &m;
    hello(&m);
    let g = Greeting { name: &m };
    let r = as_text(&m);
    let mut last: &str = "nobody";
    println!("{a} {} {r} {last}", g.name);
    last = &other;
    println!("{last}");
}
$ cargo run -q
Hello, Rust!
Rust Rust Rust nobody
Ferris
```

- `let a: &str = &m;`: a `let` with a type.
- `hello(&m)`: an argument.
- `Greeting { name: &m }`: a struct field declared `&str`.
- `as_text` returns `m`, a `&MyBox<String>`, as the `&str` its signature names: a function result. Elision gives the result `m`'s lifetime, as in [[lifetimes]].
- `last = &other;`: an assignment to a variable declared `&str`.
- The output is `hello`'s line, the three coerced `&str`s and the first `last`, then `last` after the assignment, "Ferris".

Where no type is written, there is nothing to coerce to:

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn main() {
    let m = MyBox::new(String::from("Rust"));
    let t = &m;
    println!("{}", t.len());
    let n: usize = t;
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0308]: mismatched types
 --> src/main.rs:9:20
  |
9 |     let n: usize = t;
  |            -----   ^ expected `usize`, found `&MyBox<String>`
  |            |
  |            expected due to this
  |
  = note:   expected type `usize`
          found reference `&MyBox<String>`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- `let t = &m;` has no type, so `t` is what `&m` is, a `&MyBox<String>`: the E0308 says so when `t` is put where a `usize` goes. Assigning to the wrong type is a quick way to make rustc tell you a type.
- `t.len()` compiled, the line before. A method call isn't a coercion site; it has a rule of its own.

## Methods look through Deref

For a method call, the compiler makes a list of types to look for the method on. The Reference: "Obtain these by repeatedly dereferencing the receiver expression's type, adding each type encountered to the list, then finally attempting an array unsized coercion at the end, and adding the result type if that is successful." Then: "for each candidate T, add &T and &mut T to the list immediately after T." The first type in the list with a method of that name wins.

```console runnable
$ cat src/main.rs
mod mybox;

use mybox::MyBox;

fn main() {
    let m = MyBox::new(vec![10, 20, 30]);
    println!(
        "len {}, first {:?}, contains 20: {}",
        m.len(),
        m.first(),
        m.contains(&20)
    );
    println!("m[1] = {}, &m[1..] = {:?}", m[1], &m[1..]);
    let total: i32 = m.iter().sum();
    println!("total {total}");

    let b = Box::new([1, 2]);
    println!("b.len() = {}", b.len());
}
$ cargo run -q
len 3, first Some(10), contains 20: true
m[1] = 20, &m[1..] = [20, 30]
total 60
b.len() = 2
```

- For `m`, a `MyBox<Vec<i32>>`, the list is `MyBox<Vec<i32>>` and its two references, `Vec<i32>` and its two, then `[i32]`, the `Vec`'s target, and its two.
- `m.len()` stops at `&Vec<i32>`: `Vec` has a `len` of its own. `first`, `contains` and `iter` are slice methods, found at `&[i32]`.
- `m[1]` and `&m[1..]` index through the same chain. The Reference on index expressions: "Just as with methods, Rust will also insert dereference operations on a repeatedly to find an implementation."
- `b` is the Reference's own example, a `Box<[i32; 2]>`, whose list it spells out: "Box<[i32;2]>, &Box<[i32;2]>, &mut Box<[i32;2]>, [i32; 2] (by dereferencing), &[i32; 2], &mut [i32; 2], [i32] (by unsized coercion), &[i32], and finally &mut [i32]". An array has no `len` of its own, so `b.len()` is found at `&[i32]`, after the unsized coercion.

The `Deref` docs put it in one line: "T implicitly implements all the methods of the type U which take the &self receiver." `DerefMut` adds "all the (mutable) methods of the type U", which is how `push_str` worked above.

## Where coercion stops

Coercion turns a reference into the one type a site names. A generic parameter doesn't name one, and a `match` pattern isn't a coercion site, so neither gets a coercion:

```console runnable
$ cat src/main.rs
mod mybox;

use std::fmt::Display;

use mybox::MyBox;

fn show(x: &impl Display) {
    println!("{x}");
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    show(&m);
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0277]: `MyBox<String>` doesn't implement `std::fmt::Display`
  --> src/main.rs:13:10
   |
13 |     show(&m);
   |     ---- ^^ unsatisfied trait bound
   |     |
   |     required by a bound introduced by this call
   |
help: the trait `std::fmt::Display` is not implemented for `MyBox<String>`
  --> src/mybox.rs:3:1
   |
 3 | pub struct MyBox<T>(T);
   | ^^^^^^^^^^^^^^^^^^^
note: required by a bound in `show`
  --> src/main.rs:7:18
   |
 7 | fn show(x: &impl Display) {
   |                  ^^^^^^^ required by this bound in `show`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- E0277, "`MyBox<String>` doesn't implement `std::fmt::Display`". `show` is generic: the compiler takes the type from the argument, `MyBox<String>`, then checks the bound. `String` implements `Display`, and `MyBox` doesn't. `Deref` passes on the target's methods, not its trait implementations.
- The help points at `MyBox`'s definition in `src/mybox.rs`, the type that would need the implementation.
- To call `show` with the `String`, dereference by hand: `show(&*m)`. `*m` is the `String`, and `&` borrows it.

A `match` compares its value against patterns of the value's type:

```console runnable
$ cat src/main.rs
fn main() {
    let answer = String::from("yes");
    match answer {
        "yes" => println!("agreed"),
        _ => println!("no"),
    }
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0308]: mismatched types
 --> src/main.rs:4:9
  |
3 |     match answer {
  |           ------ this expression has type `String`
4 |         "yes" => println!("agreed"),
  |         ^^^^^ expected `String`, found `&str`
  |
help: consider converting the `String` to a `&str` using `.as_str()`
  |
3 |     match answer.as_str() {
  |                 +++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- E0308, "expected `String`, found `&str`": `answer` is a `String`, and the literal `"yes"` is a `&str`. A string literal pattern only matches a `&str`.
- The help is the fix: `match answer.as_str()`.

A pattern doesn't look through a box either:

```console runnable
$ cat src/main.rs
fn main() {
    let b = Box::new(Some(3));
    match b {
        Some(n) => println!("{n}"),
        None => println!("none"),
    }
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0308]: mismatched types
 --> src/main.rs:4:9
  |
3 |     match b {
  |           - this expression has type `Box<Option<{integer}>>`
4 |         Some(n) => println!("{n}"),
  |         ^^^^^^^ expected `Box<Option<{integer}>>`, found `Option<_>`
  |
  = note: expected struct `Box<Option<{integer}>>`
               found enum `Option<_>`
help: consider dereferencing to access the inner value using the `Deref` trait
  |
3 |     match *b {
  |           +

error[E0308]: mismatched types
 --> src/main.rs:5:9
  |
3 |     match b {
  |           - this expression has type `Box<Option<{integer}>>`
4 |         Some(n) => println!("{n}"),
5 |         None => println!("none"),
  |         ^^^^ expected `Box<Option<{integer}>>`, found `Option<_>`
  |
  = note: expected struct `Box<Option<{integer}>>`
               found enum `Option<_>`
help: consider dereferencing to access the inner value using the `Deref` trait
  |
3 |     match *b {
  |           +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `deref-example` (bin "deref-example") due to 2 previous errors
```

- One E0308 per arm: `b` is a `Box<Option<{integer}>>`, and `Some(n)` and `None` are `Option` patterns.
- The help: "consider dereferencing to access the inner value using the `Deref` trait", `match *b`.

With an `Option<String>`, the help is wrong:

```console runnable
$ cat src/main.rs
fn main() {
    let user: Option<String> = Some(String::from("admin"));
    match user {
        Some("admin") => println!("welcome back"),
        Some(name) => println!("hello, {name}"),
        None => println!("who are you?"),
    }
}
$ cargo build
   Compiling deref-example v0.1.0 (/home/learner/lab/deref-example)
error[E0308]: mismatched types
 --> src/main.rs:4:14
  |
3 |     match user {
  |           ---- this expression has type `Option<String>`
4 |         Some("admin") => println!("welcome back"),
  |              ^^^^^^^ expected `String`, found `&str`
  |
help: consider converting the `String` to a `&str` using `.as_str()`
  |
3 |     match user.as_str() {
  |               +++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `deref-example` (bin "deref-example") due to 1 previous error
```

- The literal inside `Some` meets the `String` in the `Option`: "expected `String`, found `&str`".
- `user` is an `Option<String>`, which has no `as_str`. Following the help gives E0599, "no method named `as_str` found for enum `Option<T>`".
- What works is `as_deref`, from [[enums-and-patterns]]. The std docs: it converts "from Option<T> (or &Option<T>) to Option<&T::Target>", "additionally coercing the contents via Deref". `String`'s target is `str`, so `user.as_deref()` is an `Option<&str>`.

All four, fixed:

```console runnable
$ cat src/main.rs
mod mybox;

use std::fmt::Display;

use mybox::MyBox;

fn show(x: &impl Display) {
    println!("{x}");
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    show(&*m);

    let answer = String::from("yes");
    match answer.as_str() {
        "yes" => println!("agreed"),
        _ => println!("no"),
    }

    let b = Box::new(Some(3));
    match *b {
        Some(n) => println!("{n}"),
        None => println!("none"),
    }

    let user: Option<String> = Some(String::from("admin"));
    match user.as_deref() {
        Some("admin") => println!("welcome back"),
        Some(name) => println!("hello, {name}"),
        None => println!("who are you?"),
    }
}
$ cargo run -q
Rust
agreed
3
welcome back
```

- `show(&*m)` prints "Rust".
- `match answer.as_str()` matches `"yes"`: "agreed".
- `match *b` matches the `Option` in the box, and `n` binds a copy of the 3.
- `match user.as_deref()` matches `Some("admin")`: "welcome back". In the `Some(name)` arm, `name` would be a `&str`.

## When to implement Deref

A `Deref` implementation changes how every reference to your type behaves. The docs: "Deref coercion is a powerful language feature which has far-reaching implications for every type that implements Deref. The compiler will silently insert calls to Deref::deref." Their advice, for both traits, is to implement them if:

- "a value of the type transparently behaves like a value of the target type;"
- "the implementation of the deref function is cheap; and"
- "users of the type will not be surprised by any deref coercion behavior."

and not to if:

- "the deref implementations could fail unexpectedly; or"
- "the type has methods that are likely to collide with methods on the target type; or"
- "committing to deref coercion as part of the public API is not desirable."

A collision, with a `len` on `MyBox`:

```console runnable
$ cat src/main.rs
mod mybox;

use std::ops::Deref;

use mybox::MyBox;

impl<T> MyBox<T> {
    fn len(&self) -> usize {
        1
    }
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    println!("{} {} {}", m.len(), (*m).len(), m.deref().len());
}
$ cargo run -q
1 4 4
```

- `m.len()` is `MyBox`'s, 1. The list of types starts with `MyBox<String>` and its references, and a method found there wins before any `deref`.
- `(*m).len()` and `m.deref().len()` start at the `String`: 4.

The docs on generic pointers: "Generic implementations, such as for Box<T> (which is generic over every type and dereferences to T) should be careful to provide few or no methods, since the target type is unknown and therefore every method could collide with one on the target type, causing confusion for users." So `Box`'s own functions take the box as an ordinary argument, `Box::into_raw(b)` and `Box::leak(b)`, and the Rust API Guidelines make it a rule: "Smart pointers do not add inherent methods". `Rc`, two lessons on, does the same.

`String` is the other kind: one specific target, `str`. The docs: "String and str both have many methods, and String additionally behaves as if it has every method of str because of deref coercion." `Vec<T>` derefs to `[T]`, and `PathBuf` to `Path`. Each owns its target's data and hands it out by reference, which is the job the API Guidelines keep `Deref` for: "Only smart pointers implement Deref and DerefMut".

A `deref` shouldn't fail either: "This trait's method should never unexpectedly fail. Deref coercion means the compiler will often insert calls to Deref::deref implicitly." A panic from a call you never wrote is hard to trace.

Clippy watches the other side, a `*` you didn't need to write:

```console runnable
$ cat src/main.rs
mod mybox;

use std::fmt::Display;

use mybox::MyBox;

fn hello(name: &str) {
    println!("Hello, {name}!");
}

fn show(x: &impl Display) {
    println!("{x}");
}

fn main() {
    let m = MyBox::new(String::from("Rust"));
    hello(&*m);
    let name: &str = &**m;
    hello(name);
    show(&*m);
}
$ cargo clippy -q
warning: deref which would be done by auto-deref
  --> src/main.rs:17:11
   |
17 |     hello(&*m);
   |           ^^^ help: try: `&m`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#explicit_auto_deref
   = note: `#[warn(clippy::explicit_auto_deref)]` on by default

warning: deref which would be done by auto-deref
  --> src/main.rs:18:22
   |
18 |     let name: &str = &**m;
   |                      ^^^^ help: try: `&m`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#explicit_auto_deref
```

- `explicit_auto_deref`: "deref which would be done by auto-deref". `hello(&*m)` dereferences to the `String` by hand where coercion would, and `&**m` goes one step further, to the `str`. The help for both is `&m`. Clippy's docs: "Checks for dereferencing expressions which would be covered by auto-deref."
- `show(&*m)` gets no warning: a generic bound is no coercion site, so the `&*` is needed there.

## Check yourself

```quiz
id: deref-star-desugar
question: "`MyBox<T>` implements `Deref<Target = T>`, and `y` is a `MyBox<i32>`. What does the compiler run for `*y`?"
options:
  - text: "`*(y.deref())`"
    correct: true
  - text: "`y.deref()`"
    why: "That's a `&i32`. The `*` is still applied, once, to the reference `deref` returns."
  - text: "`*(*(y.deref()))`"
    why: "The substitution happens once for each `*` you write; it doesn't recurse."
  - text: "`y.0`"
    why: "`*` doesn't read fields. It calls `deref`, which here happens to return `&self.0`."
explain: "Rust replaces `*` on a type that implements `Deref` with a call to `deref` and a plain `*` on the reference it returns."
```

```quiz
id: coercion-chain
question: "`m` is a `MyBox<MyBox<String>>` and `fn hello(name: &str)`. How does `hello(&m)` compile?"
options:
  - text: "The compiler inserts three `deref` calls, to `&MyBox<String>`, `&String` and `&str`"
    correct: true
  - text: "It doesn't: deref coercion goes one step at most"
    why: "It goes as many steps as it takes. The program printed \"Hello, Rust!\"."
  - text: "The program calls `deref` in a loop at run time until the types match"
    why: "The number of calls is settled at compile time, so it costs nothing at run time."
explain: "Rust uses `Deref::deref` as many times as it needs to reach the parameter's type, and works that out at compile time."
```

```quiz
id: deref-mut-needed
question: "`MyBox<String>` implements `Deref` and not `DerefMut`, and `m` is a `let mut` `MyBox<String>`. Which line compiles?"
options:
  - text: "`let n = m.len();`"
    correct: true
  - text: "`m.push_str(\"!\");`"
    why: "E0596: `push_str` needs a `&mut String`, and only `DerefMut` gives one."
  - text: "`*m = String::from(\"Ferris\");`"
    why: "Assigning through `*` is a mutable context: it needs `deref_mut`."
  - text: "`let s: String = *m;`"
    why: "E0507: `*m` is behind the reference `deref` returns, and nothing can be moved out from there. Only a `Box` allows it."
explain: "`Deref` gives you the target's `&self` methods. Anything that changes the target goes through `DerefMut`."
```

```quiz
id: coercion-sites
question: "`m` is a `MyBox<String>`. In which line does `&m` become a `&str`?"
options:
  - text: "`let s: &str = &m;`"
    correct: true
  - text: "`let t = &m;`"
    why: "No type is written, so there is nothing to coerce to: `t` is a `&MyBox<String>`."
  - text: "`show(&m);`, with `fn show(x: &impl Display)`"
    why: "A generic parameter names no type to coerce to: E0277, `MyBox<String>` doesn't implement `Display`."
explain: "Coercion happens where the type is written down: a `let` with a type, an argument, a struct field, a function's result, an assignment."
```

```quiz
id: match-option-string
question: "`user` is an `Option<String>`. Which `match` can have the arm `Some(\"admin\") => …`?"
options:
  - text: "`match user.as_deref()`"
    correct: true
  - text: "`match user`"
    why: "E0308: the literal is a `&str`, and the value in the `Option` a `String`. Patterns don't coerce."
  - text: "`match user.as_str()`"
    why: "E0599: `Option` has no `as_str`, though rustc's help suggested it."
explain: "`as_deref` borrows the `String` and derefs it, giving an `Option<&str>`."
```

```quiz
id: smart-pointer-functions
question: "Why is it `Box::leak(b)` and not `b.leak()`?"
options:
  - text: "A method on `Box<T>` would come first in method lookup and hide any method of the same name on `T`"
    correct: true
  - text: "A method can't take `self` by value"
    why: "It can: `into_iter(self)` does."
  - text: "`Box` can't have methods because it's built into the language"
    why: "`Box` gets special treatment from `*`, but it's a struct with `impl` blocks like any other."
explain: "A generic pointer can't know its target's methods, so it keeps its own functions off the method list: \"Smart pointers do not add inherent methods\"."
```

```command
id: explain-e0614
question: "Print rustc's explanation of E0614, the error for `*` on a type that can't be dereferenced."
accept: [rustc --explain E0614]
pattern: '^rustc --explain E0614$'
placeholder: rustc …
```
## Practice

```task
id: sorted-vec
title: A sorted vector
goal: |
  `~/lab/crates/sorted` has a `SortedVec<T>`: a `Vec<T>` in a tuple struct, kept sorted, smallest first. `new` is written. Make it read like a slice and fill in the rest, so:

  - a `SortedVec<T>` dereferences to a `[T]`, so slice methods and indexing work on it, `len`, `first`, `contains`, `binary_search`, `iter`, `windows`, `s[0]` and `&s[1..]` among them, and `&s` can be passed where a `&[T]` is wanted
  - it doesn't implement `DerefMut`: through a `&mut [T]`, any code could `swap` or `reverse` the values out of order. The tests don't build if it does
  - `insert(value)` puts `value` where it belongs, after any values equal to it, and returns its index: inserting 20 into `[5, 10, 20, 30]` makes `[5, 10, 20, 20, 30]` and returns 3
  - `remove(index)` takes out the value at `index` and returns it, and the rest stay in order
  - `SortedVec::from(values)` sorts the vector it's given
hints:
  - "`impl<T> Deref for SortedVec<T>` with `type Target = [T];`, and `&self.0` in `deref`: the `&Vec<T>` coerces to the `&[T]` the signature names, a function result."
  - "Inside `insert`, `self.partition_point(|x| *x <= value)` reaches the slice through your own `Deref`. It returns the index of the first value that isn't `<= value`, which is where `value` goes, and `self.0.insert(index, value)` puts it there."
  - "`Vec::remove` shifts the values after `index` down one place, which keeps the order. `swap_remove` would move the last value into the gap."
  - "`from` can take `mut values: Vec<T>`, call `values.sort()`, and wrap it."
folder: /home/learner/lab/crates/sorted
setup: |
  @include shared/deref.sh
checks:
  - name: sorted passes the tests
    run: |
      sy-test /home/learner/lab/crates/sorted <<'RS'
      use sorted::SortedVec;

      fn total(values: &[i32]) -> i32 {
          values.iter().sum()
      }

      #[test]
      fn insert_keeps_the_order() {
          let mut s = SortedVec::new();
          for v in [5, 1, 4, 2, 3] {
              let i = s.insert(v);
              assert_eq!(s[i], v);
          }
          assert_eq!(&s[..], [1, 2, 3, 4, 5]);
      }

      #[test]
      fn insert_goes_after_equal_values() {
          let mut s = SortedVec::new();
          assert_eq!(s.insert(10), 0);
          assert_eq!(s.insert(30), 1);
          assert_eq!(s.insert(20), 1);
          assert_eq!(s.insert(5), 0);
          assert_eq!(s.insert(20), 3);
          assert_eq!(s.insert(5), 1);
          assert_eq!(&s[..], [5, 5, 10, 20, 20, 30]);
      }

      #[test]
      fn reads_like_a_slice() {
          let s = SortedVec::from(vec![3, 1, 2]);
          assert_eq!(s.len(), 3);
          assert_eq!(s.first(), Some(&1));
          assert_eq!(s.last(), Some(&3));
          assert!(s.contains(&2));
          assert_eq!(s.binary_search(&3), Ok(2));
          assert_eq!(s.iter().map(|x| x * 10).collect::<Vec<_>>(), [10, 20, 30]);
          assert_eq!(&s[1..], [2, 3]);
          assert_eq!(total(&s), 6);
          assert!(s.windows(2).all(|w| w[0] <= w[1]));
      }

      #[test]
      fn from_sorts() {
          let s = SortedVec::from(vec!["pear", "apple", "fig"]);
          assert_eq!(&s[..], ["apple", "fig", "pear"]);
          assert!(SortedVec::<i32>::from(Vec::new()).is_empty());
      }

      #[test]
      fn remove_keeps_the_order() {
          let mut s = SortedVec::from(vec![4, 2, 8, 6, 10]);
          assert_eq!(s.remove(1), 4);
          assert_eq!(&s[..], [2, 6, 8, 10]);
          assert_eq!(s.remove(0), 2);
          assert_eq!(&s[..], [6, 8, 10]);
      }

      #[test]
      fn values_need_only_be_ord() {
          let mut s = SortedVec::new();
          s.insert(String::from("pear"));
          s.insert(String::from("apple"));
          assert_eq!(s[0], "apple");
          assert_eq!(s.remove(1), "pear");
      }

      // With `DerefMut` on `SortedVec`, both impls below apply, the call is ambiguous, and the
      // tests don't build.
      trait AmbiguousIfDerefMut<A> {
          fn check() {}
      }
      impl<T: ?Sized> AmbiguousIfDerefMut<()> for T {}
      impl<T: ?Sized + std::ops::DerefMut> AmbiguousIfDerefMut<u8> for T {}

      #[test]
      fn has_no_deref_mut() {
          <SortedVec<i32> as AmbiguousIfDerefMut<_>>::check();
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/sorted
    expect: ok
solution: |
  cd /home/learner/lab/crates/sorted
  cat > src/lib.rs <<'RS'
  //! A vector that keeps its values in order.

  use std::ops::Deref;

  /// A `Vec<T>` whose values are always sorted, smallest first.
  #[derive(Debug, Clone, PartialEq)]
  pub struct SortedVec<T>(Vec<T>);

  impl<T: Ord> Default for SortedVec<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T: Ord> SortedVec<T> {
      /// An empty vector.
      pub fn new() -> Self {
          SortedVec(Vec::new())
      }

      /// Puts `value` where it belongs, after any values equal to it, and returns its index.
      pub fn insert(&mut self, value: T) -> usize {
          let index = self.partition_point(|x| *x <= value);
          self.0.insert(index, value);
          index
      }

      /// Takes out the value at `index` and returns it.
      pub fn remove(&mut self, index: usize) -> T {
          self.0.remove(index)
      }
  }

  /// Sorts the values.
  impl<T: Ord> From<Vec<T>> for SortedVec<T> {
      fn from(mut values: Vec<T>) -> Self {
          values.sort();
          SortedVec(values)
      }
  }

  /// Reads as a slice. There's no `DerefMut`: a `&mut [T]` could unsort it.
  impl<T> Deref for SortedVec<T> {
      type Target = [T];

      fn deref(&self) -> &[T] {
          &self.0
      }
  }
  RS
  cargo build
```

```task
id: tracked-changes
title: Counting changes
goal: |
  `~/lab/crates/tracked` has a `Tracked<T>`: a value, and a count of how many times it has been borrowed mutably. `new` is written. Make it a smart pointer, so:

  - a `Tracked<T>` dereferences to its `T`, for reading and for changing: `t.len()`, `t[0]`, `t.push(4)`, `*t = vec![7]`, and passing `&t` or `&mut t` where a `&T` or a `&mut T` is wanted all work
  - every mutable borrow through it adds one to the count, whether you write it or the compiler inserts it: `t.push(4)`, `t[0] = 10`, `add_one(&mut t)` and `*t = vec![7]` are one each. Reads add nothing, through a `&mut Tracked<T>` too
  - `Tracked::changes(&t)` returns the count and `Tracked::into_inner(t)` the value. They're associated functions, not methods, so they hide nothing: on a `Tracked<Doc>`, `t.changes()` still calls `Doc`'s own `changes` method
  - a `Tracked<T>` displays as its value when `T: Display`, width and alignment included: `format!("[{:>5}]", Tracked::new("ab"))` is `"[   ab]"`
hints:
  - "`Deref` returns `&self.value`. `DerefMut` adds one to `self.changes` and returns `&mut self.value`: every mutable access goes through `deref_mut`, so that's the one place to count."
  - "`changes(this: &Self)` returns `this.changes`, and `into_inner(this: Self)` moves `this.value` out."
  - "`Display` doesn't come through `Deref`, so `Tracked` needs its own: `impl<T: fmt::Display> fmt::Display for Tracked<T>`, with `use std::fmt;`."
  - "In `fmt`, `self.value.fmt(f)` hands the same formatter, width and all, to `T`'s own `Display`. `write!(f, \"{}\", self.value)` would format the value afresh, without the width."
folder: /home/learner/lab/crates/tracked
setup: |
  @include shared/deref.sh
checks:
  - name: tracked passes the tests
    run: |
      sy-test /home/learner/lab/crates/tracked <<'RS'
      use tracked::Tracked;

      fn total(values: &[i32]) -> i32 {
          values.iter().sum()
      }

      fn add_one(values: &mut Vec<i32>) {
          values.push(1);
      }

      #[test]
      fn reads_are_not_changes() {
          let t = Tracked::new(vec![1, 2, 3]);
          assert_eq!(t.len(), 3);
          assert_eq!(t[0], 1);
          assert_eq!(total(&t), 6);
          assert_eq!(t.iter().max(), Some(&3));
          assert_eq!(*t, [1, 2, 3]);
          assert_eq!(Tracked::changes(&t), 0);
      }

      #[test]
      fn each_mutable_borrow_is_a_change() {
          let mut t = Tracked::new(vec![1, 2, 3]);
          t.push(4);
          assert_eq!(Tracked::changes(&t), 1);
          t[0] = 10;
          assert_eq!(Tracked::changes(&t), 2);
          add_one(&mut t);
          assert_eq!(Tracked::changes(&t), 3);
          *t = vec![7];
          assert_eq!(Tracked::changes(&t), 4);
          assert_eq!(*t, [7]);
      }

      #[test]
      fn reading_through_a_mutable_reference_is_not_a_change() {
          let mut t = Tracked::new(String::from("ab"));
          let r = &mut t;
          assert_eq!(r.len(), 2);
          assert!(r.starts_with('a'));
          assert_eq!(Tracked::changes(&t), 0);
      }

      #[test]
      fn methods_of_the_value_are_not_hidden() {
          struct Doc {
              edits: usize,
          }
          impl Doc {
              fn changes(&self) -> usize {
                  self.edits
              }
          }
          let mut t = Tracked::new(Doc { edits: 7 });
          t.edits += 1;
          assert_eq!(t.changes(), 8);
          assert_eq!(Tracked::changes(&t), 1);
          assert_eq!(Tracked::into_inner(t).edits, 8);
      }

      #[test]
      fn displays_as_its_value() {
          assert_eq!(Tracked::new(42).to_string(), "42");
          assert_eq!(format!("[{:>5}]", Tracked::new("ab")), "[   ab]");
          assert_eq!(format!("[{:<4}]", Tracked::new(1.5)), "[1.5 ]");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tracked
    expect: ok
solution: |
  cd /home/learner/lab/crates/tracked
  cat > src/lib.rs <<'RS'
  //! A value that counts how often it is borrowed mutably.

  use std::fmt;
  use std::ops::{Deref, DerefMut};

  /// A `T` that counts its mutable borrows.
  #[derive(Debug)]
  pub struct Tracked<T> {
      value: T,
      changes: usize,
  }

  impl<T> Tracked<T> {
      /// A tracked `value`, with no changes yet.
      pub fn new(value: T) -> Self {
          Tracked { value, changes: 0 }
      }

      /// How many times `this` has been borrowed mutably. It's called as `Tracked::changes(&t)`, so
      /// it can't hide a `changes` method of `T`.
      pub fn changes(this: &Self) -> usize {
          this.changes
      }

      /// The value, unwrapped.
      pub fn into_inner(this: Self) -> T {
          this.value
      }
  }

  impl<T> Deref for Tracked<T> {
      type Target = T;

      fn deref(&self) -> &T {
          &self.value
      }
  }

  impl<T> DerefMut for Tracked<T> {
      fn deref_mut(&mut self) -> &mut T {
          self.changes += 1;
          &mut self.value
      }
  }

  /// Shows the value, with the formatter's width and alignment.
  impl<T: fmt::Display> fmt::Display for Tracked<T> {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          self.value.fmt(f)
      }
  }
  RS
  cargo build
```

```task
id: where-coercion-stops
title: Where coercion stops
goal: |
  `~/lab/crates/jobs` keeps jobs that wait on other jobs. A `Job` has a `Name`, which derefs to `str`, a `level`, and the job it waits on, an `Option<Box<Job>>`. It doesn't compile: five errors, each where the code counts on a deref that doesn't happen. Fix them without changing a signature or a type, so:

  - `priority(job)` returns 3 for a `"high"` job, 1 for a `"low"` one and 2 for any other level
  - `chain_len(job)` returns how many jobs the chain from `job` holds, `job` included, and leaves the jobs where they are
  - `waits_on(job, name)` returns whether the job that `job` waits on, the next one only, is called `name`
  - `loud_name(job)` returns the job's name in capitals, through `shout`
hints:
  - "`match job.level` compares a `String` with `&str` patterns. The help is right this time: `.as_str()`."
  - "`match job.after` would move the box out of a borrowed `Job`. `match &job.after` borrows it: `next` is a `&Box<Job>`, and `chain_len(next)` coerces it to the `&Job` the parameter wants."
  - "`next.name == name` compares a `Name` with a `&str`, and `==` doesn't deref. `*next.name` is the `str`, and so is `*name`: `*next.name == *name`."
  - "`shout` is generic, so `&job.name` stays a `&Name`, and `Name` doesn't implement `AsRef<str>`. `&*job.name` is a `&str`, which does."
folder: /home/learner/lab/crates/jobs
setup: |
  @include shared/deref.sh
checks:
  - name: jobs passes the tests
    run: |
      sy-test /home/learner/lab/crates/jobs <<'RS'
      use jobs::{Job, Name, chain_len, loud_name, priority, waits_on};

      fn job(name: &str, level: &str, after: Option<Job>) -> Job {
          Job {
              name: Name::new(name),
              level: level.to_string(),
              after: after.map(Box::new),
          }
      }

      fn release() -> Job {
          job("deploy", "high", Some(job("test", "low", Some(job("build", "normal", None)))))
      }

      #[test]
      fn priority_reads_the_level() {
          assert_eq!(priority(&job("a", "high", None)), 3);
          assert_eq!(priority(&job("a", "low", None)), 1);
          assert_eq!(priority(&job("a", "normal", None)), 2);
          assert_eq!(priority(&job("a", "HIGH", None)), 2);
      }

      #[test]
      fn chain_len_counts_every_job() {
          assert_eq!(chain_len(&release()), 3);
          assert_eq!(chain_len(&job("solo", "low", None)), 1);
      }

      #[test]
      fn waits_on_checks_the_next_job_only() {
          let r = release();
          assert!(waits_on(&r, "test"));
          assert!(!waits_on(&r, "build"));
          assert!(!waits_on(&r, "deploy"));
          assert!(!waits_on(&job("solo", "low", None), "solo"));
      }

      #[test]
      fn loud_name_shouts() {
          assert_eq!(loud_name(&release()), "DEPLOY");
          assert_eq!(loud_name(&job("Ferris", "low", None)), "FERRIS");
      }

      #[test]
      fn the_jobs_stay_whole() {
          let r = release();
          assert_eq!(chain_len(&r), 3);
          assert!(waits_on(&r, "test"));
          assert_eq!(chain_len(&r), 3);
          assert_eq!(&*r.name, "deploy");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/jobs
    expect: ok
solution: |
  cd /home/learner/lab/crates/jobs
  cat > src/lib.rs <<'RS'
  //! Jobs that wait on other jobs.

  use std::ops::Deref;

  /// A job's name. It reads as a `str`.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Name(String);

  impl Name {
      /// The name `name`.
      pub fn new(name: &str) -> Name {
          Name(name.to_string())
      }
  }

  impl Deref for Name {
      type Target = str;

      fn deref(&self) -> &str {
          &self.0
      }
  }

  /// A job, its level, and the job it waits on, if any.
  pub struct Job {
      pub name: Name,
      pub level: String,
      pub after: Option<Box<Job>>,
  }

  /// 3 for a "high" job, 1 for a "low" one, 2 for any other level.
  pub fn priority(job: &Job) -> u8 {
      match job.level.as_str() {
          "high" => 3,
          "low" => 1,
          _ => 2,
      }
  }

  /// How many jobs the chain from `job` holds, `job` included.
  pub fn chain_len(job: &Job) -> usize {
      match &job.after {
          Some(next) => 1 + chain_len(next),
          None => 1,
      }
  }

  /// Whether the job that `job` waits on is called `name`.
  pub fn waits_on(job: &Job, name: &str) -> bool {
      match &job.after {
          Some(next) => *next.name == *name,
          None => false,
      }
  }

  /// `text` in capitals.
  pub fn shout(text: impl AsRef<str>) -> String {
      text.as_ref().to_uppercase()
  }

  /// The job's name in capitals.
  pub fn loud_name(job: &Job) -> String {
      shout(&*job.name)
  }
  RS
  cargo build
```
