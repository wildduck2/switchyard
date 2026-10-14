---
id: generic-types
title: "Generic types"
summary: "A type parameter lets one definition stand for many: `largest<T>` finds the largest item of a slice of `i32`s, `char`s or `f64`s, `Point<T>` holds two numbers of any one type, and `Change<T>` records an added or removed line of any kind. This lesson writes generic functions, structs, enums and methods, reads the errors for a missing bound, a mismatched type and a wrong number of arguments, names a type with the turbofish where the compiler can't infer it, and finds the copies the compiler makes of each generic function in the compiled binary."
minutes: 40
objectives:
  - Replace functions or types that differ only in a type with one generic definition, and declare its type parameters
  - Read E0369 and E0277 for a type parameter that the body uses in a way not every type allows, and add the bound the help suggests
  - Write generic structs and enums with one or more type parameters, and read E0308, E0107 and E0282 for them
  - Write methods for every `Point<T>` and methods for one concrete type only, and give a type argument with the turbofish
  - Find the copies monomorphization makes of a generic function in a binary with `nm -C`, and say what they cost
sources:
  - title: The Rust Programming Language, Generic Types, Traits, and Lifetimes
    url: https://doc.rust-lang.org/book/ch10-00-generics.html
  - title: The Rust Programming Language, Generic Data Types
    url: https://doc.rust-lang.org/book/ch10-01-syntax.html
  - title: The Rust Reference, Generic parameters
    url: https://doc.rust-lang.org/reference/items/generics.html
  - title: The Rust Reference, Paths in expressions
    url: https://doc.rust-lang.org/reference/paths.html#paths-in-expressions
  - title: The rustc book, Symbol Mangling
    url: https://doc.rust-lang.org/rustc/symbol-mangling/index.html
  - title: GNU Binutils, nm
    url: https://sourceware.org/binutils/docs/binutils/nm.html
resources:
  - title: Rust By Example, Generics
    url: https://doc.rust-lang.org/rust-by-example/generics.html
    kind: guide
    note: "Short examples of generic functions, structs and impls, with the terms this lesson uses: a type parameter, a concrete type and a generic type."
  - title: The rustc book, v0 Symbol Format
    url: https://doc.rust-lang.org/rustc/symbol-mangling/v0.html
    kind: spec
    note: "How rustc encodes a function's path and its generic arguments in a symbol name, which `nm -C` decodes back into `largest::largest::<i32>`."
  - title: Error code E0107
    url: https://doc.rust-lang.org/error_codes/E0107.html
    kind: reference
    note: "The error for the wrong number of generic arguments, with examples for structs, enums and functions."
---

## Two functions, one body

Chapter 10 of the Book starts from duplication: "Every programming language has tools for effectively handling the duplication of concepts. In Rust, one such tool is generics: abstract stand-ins for concrete types or other properties."

A package, `largest`, finds the largest number in a list and the largest character in another, with a function for each:

```console runnable
$ cargo new largest
    Creating binary (application) `largest` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn largest_i32(list: &[i32]) -> &i32 {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

fn largest_char(list: &[char]) -> &char {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

fn main() {
    let number_list = vec![34, 50, 25, 100, 65];
    let result = largest_i32(&number_list);
    println!("The largest number is {result}");

    let char_list = vec!['y', 'm', 'a', 'q'];
    let result = largest_char(&char_list);
    println!("The largest char is {result}");
}
$ cargo run -q
The largest number is 100
The largest char is y
```

- `largest_i32` takes a slice of `i32`s and returns a reference to the largest one. `largest_char` does the same for a slice of `char`s.
- The two bodies are the same, line for line. Each starts from a reference to the first item, `&list[0]`, and moves it to any later item that compares greater with `>`. Only the types in the signatures differ.
- A third list, of `f64`s, would need a third copy. The Book: "duplicating code is tedious and error-prone. We also have to remember to update the code in multiple places when we want to change it."
- `&list[0]` panics on an empty slice, in both functions. This lesson keeps the Book's version of the body; the first practice task returns `None` for an empty slice instead.

## A type parameter

One function can take the place of both if the type is a parameter, the way a value is. The Book names it `T`: "by convention, type parameter names in Rust are short, often just one letter, and Rust’s type-naming convention is UpperCamelCase. Short for type, T is the default choice of most Rust programmers."

A type parameter has to be declared before it's used, in angle brackets between the function's name and its parameter list. `fn largest<T>(list: &[T]) -> &T` reads, in the Book's words, "The function largest is generic over some type T." It takes a slice of `T`s and returns a reference to a `T`. The two functions become one, and `main` calls it twice:

```console runnable
$ cat src/main.rs
fn largest<T>(list: &[T]) -> &T {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

fn main() {
    let number_list = vec![34, 50, 25, 100, 65];
    let result = largest(&number_list);
    println!("The largest number is {result}");

    let char_list = vec!['y', 'm', 'a', 'q'];
    let result = largest(&char_list);
    println!("The largest char is {result}");
}
$ cargo build -q
error[E0369]: binary operation `>` cannot be applied to type `&T`
 --> src/main.rs:5:17
  |
5 |         if item > largest {
  |            ---- ^ ------- &T
  |            |
  |            &T
  |
help: consider restricting type parameter `T` with trait `PartialOrd`
  |
1 | fn largest<T: std::cmp::PartialOrd>(list: &[T]) -> &T {
  |             ++++++++++++++++++++++

For more information about this error, try `rustc --explain E0369`.
error: could not compile `largest` (bin "largest") due to 1 previous error
```

- [E0369](https://doc.rust-lang.org/error_codes/E0369.html): "binary operation `>` cannot be applied to type `&T`". The compiler checks the body once, for every type `T` could be, and `T` could be a type whose values have no order.
- The labels mark both sides of `>`: `item` and `largest` are both `&T`.
- The help adds a requirement to `T`: `T: std::cmp::PartialOrd`. `PartialOrd` is the standard library's trait for `<`, `>`, `<=` and `>=`. A trait is a set of methods that a type implements, and lesson 2 is about them. Here, it's enough that `T: PartialOrd` lets the body compare two `T`s, and restricts `T` to the types that implement it.

The Book: "this error states that the body of largest won’t work for all possible types that T could be. Because we want to compare values of type T in the body, we can only use types whose values can be ordered." The fix is the help's suggestion, without the path, since `PartialOrd` is in the prelude:

```console runnable
$ sed -n 1p src/main.rs
fn largest<T: PartialOrd>(list: &[T]) -> &T {
$ cargo run -q
The largest number is 100
The largest char is y
```

- Only the first line changed. `T: PartialOrd` is a trait bound, and lesson 3 is about writing them.
- Both calls work, because `i32` and `char` both implement `PartialOrd`. The compiler works out `T` from each argument: `&number_list` is a `&Vec<i32>`, so `T` is `i32` in the first call, and `char` in the second.

The bound is a promise in both directions. The body may use only what `PartialOrd` provides, and each caller must pass a type that implements it. A struct of your own doesn't, until you give it the trait:

```console runnable
$ cat src/main.rs
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

struct Size {
    width: u32,
    height: u32,
}

fn main() {
    let sizes = vec![
        Size {
            width: 3,
            height: 4,
        },
        Size {
            width: 5,
            height: 2,
        },
    ];
    let result = largest(&sizes);
    println!("The largest size is {}x{}", result.width, result.height);
}
$ cargo build -q
error[E0277]: can't compare `Size` with `Size`
  --> src/main.rs:29:26
   |
29 |     let result = largest(&sizes);
   |                  ------- ^^^^^^ no implementation for `Size < Size` and `Size > Size`
   |                  |
   |                  required by a bound introduced by this call
   |
   = help: the trait `PartialOrd` is not implemented for `Size`
note: required by a bound in `largest`
  --> src/main.rs:1:15
   |
 1 | fn largest<T: PartialOrd>(list: &[T]) -> &T {
   |               ^^^^^^^^^^ required by this bound in `largest`
help: consider annotating `Size` with `#[derive(PartialOrd)]`
   |
13 + #[derive(PartialOrd)]
14 | struct Size {
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `largest` (bin "largest") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "can't compare `Size` with `Size`". `largest` and its body are fine. The error is at the call, `largest(&sizes)`, which breaks the bound.
- "required by a bound introduced by this call", and the note points at the bound itself, `T: PartialOrd`, in `largest`'s signature.
- The help suggests `#[derive(PartialOrd)]` on `Size`. Deriving would compare `width` first and then `height`, and whether that's the order a size should have is a question for `Size`, not for `largest`.

## Generic structs

A struct can have type parameters too, declared after its name and used in its fields' types. `Point<T>` holds two coordinates, both of type `T`. The Book: "the fields x and y are both that same type, whatever that type may be."

```console runnable
$ cargo new points
    Creating binary (application) `points` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Point<T> {
    x: T,
    y: T,
}

fn main() {
    let wont_work = Point { x: 5, y: 4.0 };
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:7:38
  |
7 |     let wont_work = Point { x: 5, y: 4.0 };
  |                                      ^^^ expected integer, found floating-point number

For more information about this error, try `rustc --explain E0308`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types. `x: 5` makes `T` an integer, so `y` must be one too, and `4.0` is a float: "expected integer, found floating-point number".
- `let wont_work` is the Book's name for this point. Nothing was wrong with the struct; the two fields just can't have two types with one parameter.

Two fields of different types need two parameters, `Point<T, U>`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Point<T, U> {
    x: T,
    y: U,
}

fn main() {
    let both_integer = Point { x: 5, y: 10 };
    let both_float = Point { x: 1.0, y: 4.0 };
    let integer_and_float = Point { x: 5, y: 4.0 };
    println!("{both_integer:?}");
    println!("{both_float:?}");
    println!("{integer_and_float:?}");
}
$ cargo run -q
warning: fields `x` and `y` are never read
 --> src/main.rs:3:5
  |
2 | struct Point<T, U> {
  |        ----- fields in this struct
3 |     x: T,
  |     ^
4 |     y: U,
  |     ^
  |
  = note: `Point` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Point { x: 5, y: 10 }
Point { x: 1.0, y: 4.0 }
Point { x: 5, y: 4.0 }
```

- `both_integer` is a `Point<i32, i32>`, `both_float` a `Point<f64, f64>` and `integer_and_float` a `Point<i32, f64>`. Each is a different type, made from one definition.
- The warning says the fields are never read. The program prints them, but through the derived `Debug`, and the note says the compiler's dead-code check ignores derived impls on purpose. It's a warning, so the program still runs.
- The Book on how many parameters to use: "You can use as many generic type parameters in a definition as you want, but using more than a few makes your code hard to read."

A use of the type has to give as many type arguments as it has parameters. `Point<T>` has one:

```console runnable
$ cat src/main.rs
struct Point<T> {
    x: T,
    y: T,
}

fn main() {
    let p: Point<i32, f64> = Point { x: 5, y: 10 };
    println!("{} {}", p.x, p.y);
}
$ cargo build -q
error[E0107]: struct takes 1 generic argument but 2 generic arguments were supplied
 --> src/main.rs:7:12
  |
7 |     let p: Point<i32, f64> = Point { x: 5, y: 10 };
  |            ^^^^^    ----- help: remove the unnecessary generic argument
  |            |
  |            expected 1 generic argument
  |
note: struct defined here, with 1 generic parameter: `T`
 --> src/main.rs:1:8
  |
1 | struct Point<T> {
  |        ^^^^^ -

For more information about this error, try `rustc --explain E0107`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- [E0107](https://doc.rust-lang.org/error_codes/E0107.html): "struct takes 1 generic argument but 2 generic arguments were supplied". The annotation `Point<i32, f64>` gives two.
- The help marks the extra one, `f64`, to remove, and the note shows the definition: `Point` with its one parameter, `T`.

## Generic enums

Two enums from the earlier modules are generic, and their definitions in the standard library read the same way:

```rust
enum Option<T> {
    Some(T),
    None,
}

enum Result<T, E> {
    Ok(T),
    Err(E),
}
```

The Book: "the Option<T> enum is generic over type T and has two variants: Some, which holds one value of type T, and a None variant that doesn’t hold any value." `Result` has two parameters, one for the value and one for the error.

An enum of your own works the same way. A package, `changes`, records the changes in a diff, `Change<T>`: a `T` that was added, a `T` that was removed, or nothing changed:

```console runnable
$ cargo new changes
    Creating binary (application) `changes` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug)]
enum Change<T> {
    Added(T),
    Removed(T),
    Kept,
}

fn main() {
    let lines = vec![
        Change::Kept,
        Change::Removed("use std::io;"),
        Change::Added("use std::fmt;"),
    ];
    let counts = vec![Change::Added(3), Change::Removed(1)];
    println!("{lines:?}");
    println!("{counts:?}");
}
$ cargo run -q
[Kept, Removed("use std::io;"), Added("use std::fmt;")]
[Added(3), Removed(1)]
```

- `lines` holds `Change<&str>` values, the lines of a file, and `counts` holds `Change<i32>`, counts of lines. One enum, two types.
- `Kept` holds no `T`. In `lines`, its `T` comes from the other two items of the `vec!`, which must all have one type.

A `Kept` on its own gives the compiler nothing to work `T` out from:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Change<T> {
    Added(T),
    Removed(T),
    Kept,
}

fn main() {
    let counts = vec![Change::Added(3), Change::Removed(1)];
    let nothing = Change::Kept;
    println!("{counts:?} {nothing:?}");
}
$ cargo build -q
error[E0282]: type annotations needed for `Change<_>`
  --> src/main.rs:10:9
   |
10 |     let nothing = Change::Kept;
   |         ^^^^^^^   ------------ type must be known at this point
   |
help: consider giving `nothing` an explicit type, where the type for type parameter `T` is specified
   |
10 |     let nothing: Change<T> = Change::Kept;
   |                +++++++++++

For more information about this error, try `rustc --explain E0282`.
error: could not compile `changes` (bin "changes") due to 1 previous error
```

- [E0282](https://doc.rust-lang.org/error_codes/E0282.html): "type annotations needed for `Change<_>`". The `_` is the type the compiler couldn't work out.
- Every value has one concrete type, even a `Kept` that never holds a `T`: the compiler must know whether `nothing` is a `Change<u32>` or a `Change<String>`, if only to know its size.
- The help shows where an annotation goes, with `T` as a placeholder for a type you choose.

## The turbofish

There are two places to put the type: on the variable, or on the path, with `::<…>`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Change<T> {
    Added(T),
    Removed(T),
    Kept,
}

fn main() {
    let counts = vec![Change::Added(3), Change::Removed(1)];
    let nothing: Change<u32> = Change::Kept;
    let also_nothing = Change::<u32>::Kept;
    let age = "42".parse::<u8>();
    let names = Vec::<String>::new();
    println!("{counts:?} {nothing:?} {also_nothing:?}");
    println!("{age:?} {names:?}");
}
$ cargo run -q
[Added(3), Removed(1)] Kept Kept
Ok(42) []
```

- `let nothing: Change<u32>` annotates the variable, as the help suggested.
- `Change::<u32>::Kept` gives the type argument in the path itself. `"42".parse::<u8>()` and `Vec::<String>::new()` do the same for a generic method and a generic type's function: `parse` can return many types, and `::<u8>` picks one.
- The Reference explains the `::` before the `<`: "The :: token is required before the opening < for generic arguments to avoid ambiguity with the less-than operator. This is colloquially known as “turbofish” syntax." In an expression, `parse<u8>()` would start with a comparison, `parse < u8`.
- In a type, such as the annotation `Change<u32>`, there is no comparison to confuse it with, and no `::` is needed.

## Generic methods

Methods on a generic type go in an `impl` block that declares the type's parameters too. The Book: "we have to declare T just after impl so that we can use T to specify that we’re implementing methods on the type Point<T>." A block can also be for one concrete type only:

```console runnable
$ cat src/main.rs
struct Point<T> {
    x: T,
    y: T,
}

impl<T> Point<T> {
    fn x(&self) -> &T {
        &self.x
    }
}

impl Point<f64> {
    fn distance_from_origin(&self) -> f64 {
        (self.x.powi(2) + self.y.powi(2)).sqrt()
    }
}

fn main() {
    let p = Point { x: 5, y: 10 };
    println!("p.x = {}", p.x());

    let q = Point { x: 3.0, y: 4.0 };
    println!("q.x = {}, distance {}", q.x(), q.distance_from_origin());
}
$ cargo run -q
p.x = 5
q.x = 3, distance 5
```

- `impl<T> Point<T>` declares `T`, then uses it. Its method `x` exists on every `Point`, whatever `T` is, and returns a reference to the field `x`. A method can share a field's name.
- `impl Point<f64>` declares nothing: `f64` is a concrete type. `distance_from_origin` exists only on `Point<f64>`, because it uses `powi` and `sqrt`, which only floats have. The Book calls this a constraint on the generic type when defining methods.
- `p` is a `Point<i32>`, so it has `x` but not `distance_from_origin`. `q` is a `Point<f64>` and has both: the distance of (3, 4) from the origin is 5.
- `{}` prints the `f64`s `3.0` and `5.0` as `3` and `5`: `Display` leaves out a fractional part of zero, where `Debug`, in `Point { x: 1.0, y: 4.0 }` above, keeps it.

Without `<T>` after `impl`, the `T` in `Point<T>` means a type named `T`, and there isn't one:

```console runnable
$ sed -n 6,10p src/main.rs
impl Point<T> {
    fn x(&self) -> &T {
        &self.x
    }
}
$ cargo build -q
error[E0425]: cannot find type `T` in this scope
 --> src/main.rs:6:12
  |
6 | impl Point<T> {
  |            ^ not found in this scope
  |
help: you might be missing a type parameter
  |
6 | impl<T> Point<T> {
  |     +++

error[E0425]: cannot find type `T` in this scope
 --> src/main.rs:7:21
  |
7 |     fn x(&self) -> &T {
  |                     ^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `points` (bin "points") due to 2 previous errors
```

- [E0425](https://doc.rust-lang.org/error_codes/E0425.html): "cannot find type `T` in this scope", once for `Point<T>` and once for the `&T` in the method. Without the declaration, `T` is a name like `Size`, and nothing in the program defines it.
- The help adds the missing declaration, `impl<T>`, with the `+++` marking the three characters to insert.

A method of `Point<f64>` isn't there for any other `Point`:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let p = Point { x: 5, y: 10 };
    println!("p.x = {}, distance {}", p.x(), p.distance_from_origin());

    let q = Point { x: 3.0, y: 4.0 };
    println!("q.x = {}, distance {}", q.x(), q.distance_from_origin());
}
$ cargo build -q
error[E0599]: no method named `distance_from_origin` found for struct `Point<{integer}>` in the current scope
  --> src/main.rs:20:48
   |
 1 | struct Point<T> {
   | --------------- method `distance_from_origin` not found for this struct
...
20 |     println!("p.x = {}, distance {}", p.x(), p.distance_from_origin());
   |                                                ^^^^^^^^^^^^^^^^^^^^ method not found in `Point<{integer}>`
   |
   = note: the method was found for `Point<f64>`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `points` (bin "points") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html): "no method named `distance_from_origin` found for struct `Point<{integer}>`". `{integer}` is an integer type the compiler hasn't settled yet. It would become `i32` if nothing else decided, and it isn't `f64` either way.
- The note says where the method is: "the method was found for `Point<f64>`".

A method can have type parameters of its own, besides the struct's. The Book's `mixup` takes another `Point` with any two types, and returns a point with `self`'s `x` and the other's `y`:

```console runnable
$ cat src/main.rs
struct Point<X1, Y1> {
    x: X1,
    y: Y1,
}

impl<X1, Y1> Point<X1, Y1> {
    fn mixup<X2, Y2>(self, other: Point<X2, Y2>) -> Point<X1, Y2> {
        Point {
            x: self.x,
            y: other.y,
        }
    }
}

fn main() {
    let p1 = Point { x: 5, y: 10.4 };
    let p2 = Point { x: "Hello", y: 'c' };

    let p3 = p1.mixup(p2);

    println!("p3.x = {}, p3.y = {}", p3.x, p3.y);
}
$ cargo run -q
p3.x = 5, p3.y = c
```

- `X1` and `Y1` are declared after `impl` and belong to the struct: `p1` is a `Point<i32, f64>`. `X2` and `Y2` are declared after `mixup` and belong to the method: `p2` is a `Point<&str, char>`.
- `p3` is a `Point<i32, char>`: `X1` from `p1`, `Y2` from `p2`. The Book: "some generic parameters are declared with impl and some are declared with the method definition."
- `mixup` takes `self` and `other` by value, so `p1` and `p2` are moved into it. Their other fields, `10.4` and `"Hello"`, are dropped.

## Monomorphization

Generic code costs nothing at run time. The Book: "Rust accomplishes this by performing monomorphization of the code using generics at compile time. Monomorphization is the process of turning generic code into specific code by filling in the concrete types that are used when compiled."

Each copy is a function in the compiled program, and `nm` lists the functions in a binary. `-C` decodes the compiler's symbol names back into Rust paths. The rustc book: "There is currently one stable mangling scheme version - v0", and v0 names keep a function's generic arguments, so each copy shows its type. Back in `largest`, with the `PartialOrd` version:

```console runnable
$ cat src/main.rs
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

fn main() {
    let number_list = vec![34, 50, 25, 100, 65];
    let result = largest(&number_list);
    println!("The largest number is {result}");

    let char_list = vec!['y', 'm', 'a', 'q'];
    let result = largest(&char_list);
    println!("The largest char is {result}");
}
$ cargo build -q
$ nm -C target/debug/largest | grep ' largest::'
0000000000009314 t largest::largest::<char>
00000000000093d4 t largest::largest::<i32>
00000000000089d8 T largest::main
```

- `cargo build -q` writes the debug binary, `target/debug/largest`, and prints nothing.
- Each line of `nm` is a symbol's address in hex, its type and its name. The `nm` manual: type `t` or `T` means "The symbol is in the text (code) section", a function, and "If lowercase, the symbol is usually local; if uppercase, the symbol is global (external)."
- `grep ' largest::'` keeps the symbols of the `largest` crate, whose paths start with the crate's name. `largest::largest` is the function `largest` in the crate `largest`.
- There are two copies: `largest::<char>` and `largest::<i32>`, at two addresses. The source has one `largest`; the binary has one per type it's called with.
- The third symbol is the program's `main`. Its type is a capital `T`, global, where both copies are a lowercase `t`, local.

A call with a third type makes a third copy:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let number_list = vec![34, 50, 25, 100, 65];
    let result = largest(&number_list);
    println!("The largest number is {result}");

    let char_list = vec!['y', 'm', 'a', 'q'];
    let result = largest(&char_list);
    println!("The largest char is {result}");

    let float_list = vec![2.5, -1.0, 9.75];
    let result = largest(&float_list);
    println!("The largest float is {result}");
}
$ cargo run -q
The largest number is 100
The largest char is y
The largest float is 9.75
$ nm -C target/debug/largest | grep ' largest::'
0000000000009aa0 t largest::largest::<char>
0000000000009b60 t largest::largest::<f64>
0000000000009c20 t largest::largest::<i32>
0000000000008e18 T largest::main
```

- `largest(&float_list)` works with no other change: `f64` implements `PartialOrd`. Its `>` is the comparison for floats, a different instruction from the one for `i32`s, which is why each type needs its own copy.
- `largest::<f64>` is a new symbol. Every address changed too, since the new code moved the others.

The Book: "Because Rust compiles generic code into code that specifies the type in each instance, we pay no runtime cost for using generics. When the code runs, it performs just as it would if we had duplicated each definition by hand." A release build shows how far that goes:

```console runnable
$ cargo build -q --release
$ nm -C target/release/largest | grep ' largest::'
0000000000008cb4 T largest::main
```

- `--release` builds with optimizations, into `target/release/largest`, and the same `nm` lists its symbols.
- `main` is still there, and no `largest::largest` is left. Each copy knew its exact types, so the optimizer put its code straight into `main`, where it's called, and dropped the separate function. The duplication the source avoided happened in the compiler, and the program runs as if it had been written by hand.

```diagram monomorphization
One generic `largest` in the source, three calls with `i32`, `char` and `f64`, and the three copies the compiler makes, one per type, each with its own symbol in the binary.
```

The copies aren't free at compile time: each one is compiled, and each takes space in the binary. A generic function called with ten types is compiled ten times. The std docs for `AsMut` keep the work in one copy with a non-generic function inside the generic one, with the comment: "Using a non-generic inner function, which contains most of the functionality, helps to minimize monomorphization overhead."

## Check yourself

```quiz
id: why-e0369
question: "`fn largest<T>(list: &[T]) -> &T` compares items with `>` and fails with E0369. Why, when every call in `main` passes `i32`s or `char`s?"
options:
  - text: "The body is checked once, for every type `T` could be, not for the types the calls pass"
    correct: true
  - text: "`>` can't compare references, only values"
    why: "References compare by the values they point to, when those can be compared. With `T: PartialOrd`, the same `item > largest` compiles."
  - text: "Generic functions can't use operators"
    why: "They can, with a bound that provides the operator: `T: PartialOrd` provides `>`."
explain: "Without a bound, `T` could be any type, including one with no order. The bound restricts `T`, and the body may then use what the bound provides."
```

```quiz
id: where-e0277
question: "`largest<T: PartialOrd>` is called with a slice of a struct that doesn't implement `PartialOrd`. Where does the compiler report E0277?"
options:
  - text: "At the call, with a note that points at the bound in `largest`'s signature"
    correct: true
  - text: "At the `>` in `largest`'s body"
    why: "The body was checked against the bound and is fine. The call is what breaks the bound."
  - text: "Nowhere: the program builds, and the comparison panics at run time"
    why: "Bounds are checked at compile time. A type without `PartialOrd` never reaches the comparison."
explain: "The bound is a promise both ways: the body uses only `PartialOrd`, and every caller passes a type that implements it."
```

```quiz
id: point-types
question: "`struct Point<T> { x: T, y: T }`. Which of these compiles?"
options:
  - text: "`let p = Point { x: 1.5, y: -2.0 };`"
    correct: true
  - text: "`let p = Point { x: 5, y: 4.0 };`"
    why: "`x` makes `T` an integer type, and `4.0` is a float. That's E0308, mismatched types."
  - text: "`let p: Point<i32, i32> = Point { x: 5, y: 10 };`"
    why: "`Point` has one type parameter, and the annotation gives two: E0107."
explain: "With one parameter, both fields have one type, which any type can be, as long as it's the same for both."
```

```quiz
id: impl-blocks
question: "A struct has `impl<T> Point<T> { fn x(&self) -> &T }` and `impl Point<f64> { fn distance_from_origin(&self) -> f64 }`. Which methods does a `Point<i32>` have?"
options:
  - text: "Only `x`"
    correct: true
  - text: "Both: an `i32` converts to an `f64`"
    why: "No conversion happens in method lookup. `distance_from_origin` is defined for `Point<f64>` only, and E0599 says so."
  - text: "Neither: the impl blocks need `<i32>` to cover it"
    why: "`impl<T> Point<T>` covers every `Point`, whatever its `T`."
explain: "`impl<T>` declares a parameter and covers every type; `impl Point<f64>` declares none and covers one type."
```

```quiz
id: turbofish-where
question: "Which line asks `parse` for an `i64`?"
options:
  - text: "`let n = \"7\".parse::<i64>();`"
    correct: true
  - text: "`let n = \"7\".parse<i64>();`"
    why: "In an expression, the `<` after `parse` reads as less-than. The turbofish needs `::` before it."
  - text: "`let n = \"7\".parse() as i64;`"
    why: "`parse` returns a `Result`, and `as` can't convert a `Result` to a number."
explain: "`::<…>` gives a generic method or function its type arguments in an expression. `let n: Result<i64, _> = \"7\".parse();` would work too, through the annotation."
```

```quiz
id: mono-copies
question: "A program calls `largest` with slices of `i32`, `char` and `f64`. How many copies of `largest` does a debug build contain, and why?"
options:
  - text: "Three, one per type: monomorphization compiles the generic function once for each concrete type it's used with"
    correct: true
  - text: "One, which checks the type of each argument at run time"
    why: "Rust doesn't keep types around at run time for generic code. `nm -C` lists three symbols, one per type."
  - text: "None until it's called: the compiler makes a copy when the program reaches each call"
    why: "All copies are made at compile time, and the binary has them before it runs."
explain: "The Book: monomorphization is \"the process of turning generic code into specific code by filling in the concrete types that are used when compiled.\""
```

```command
id: nm-demangle
question: List the symbols in the debug binary target/debug/largest, with their names decoded into Rust paths.
accept: [nm -C target/debug/largest, nm --demangle target/debug/largest]
pattern: '^nm (-C|--demangle) target/debug/largest$'
placeholder: nm …
```

## Practice

```task
id: one-function
title: One function for three types
goal: |
  `~/lab/crates/minmax` is a library with three functions that find the smallest and the largest value in a slice: `min_max_i32`, `min_max_f64` and `min_max_char`. Their bodies are the same, line for line; only the types differ. Replace the three with one generic function:

  - `min_max(values)` returns `Some((smallest, largest))`, or `None` for an empty slice, as the three did
  - it works for slices of `i32`, `f64` and `char`, and of any other type whose values can be compared with `<` and `>` and copied, such as `u64` or `&str`
  - `min_max_i32`, `min_max_f64` and `min_max_char` are gone
hints:
  - "Start from one of the three: rename it `min_max`, declare a type parameter, and put it where the type was: `pub fn min_max<T>(values: &[T]) -> Option<(T, T)>`."
  - "Then build, and read what the compiler says `T` is missing. `<` and `>` need `PartialOrd`, as `largest` did. `let mut min = values[0];` copies a value out of the slice, which needs `Copy`. A parameter can have both bounds: `T: PartialOrd + Copy`."
folder: /home/learner/lab/crates/minmax
setup: |
  @include shared/generic-types.sh
checks:
  - name: min_max passes the tests
    run: |
      sy-test /home/learner/lab/crates/minmax <<'RS'
      use minmax::min_max;

      #[test]
      fn numbers() {
          assert_eq!(min_max(&[3, 9, -4, 7]), Some((-4, 9)));
          assert_eq!(min_max(&[2.5, -1.0, 9.75]), Some((-1.0, 9.75)));
          assert_eq!(min_max(&[42u64]), Some((42, 42)));
      }

      #[test]
      fn chars_and_strs() {
          assert_eq!(min_max(&['y', 'm', 'a', 'q']), Some(('a', 'y')));
          assert_eq!(min_max(&["pear", "apple", "plum"]), Some(("apple", "plum")));
      }

      #[test]
      fn nothing() {
          assert_eq!(min_max::<i32>(&[]), None);
          assert_eq!(min_max::<char>(&[]), None);
      }
      RS
    expect: ok
  - name: The three copies are gone
    run: grep -c -E 'fn min_max_(i32|f64|char)' /home/learner/lab/crates/minmax/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/minmax
    expect: ok
solution: |
  cd /home/learner/lab/crates/minmax
  cat > src/lib.rs <<'RS'
  /// The smallest and the largest of `values`, or `None` if there are none.
  pub fn min_max<T: PartialOrd + Copy>(values: &[T]) -> Option<(T, T)> {
      if values.is_empty() {
          return None;
      }
      let mut min = values[0];
      let mut max = values[0];
      for &value in values {
          if value < min {
              min = value;
          }
          if value > max {
              max = value;
          }
      }
      Some((min, max))
  }
  RS
  cargo build
```

```task
id: one-grid
title: One grid for every kind of cell
goal: |
  `~/lab/crates/grid` has two grid types: `CharGrid`, a map drawn in characters, and `HeightGrid`, a map of heights. They store their cells the same way, row by row, and have the same `new`, `get` and `set`; only the type of a cell differs. Each also has a method of its own: `CharGrid::render` and `HeightGrid::highest`. Replace both with one generic struct, `Grid<T>`:

  - `Grid::new(width, height, fill)`, `get(x, y)` and `set(x, y, value)` work as before, for a grid of any cell type that can be cloned, such as `char`, `u8` or `String`
  - `render` is a method of `Grid<char>` only, and `highest` a method of `Grid<u8>` only
  - `CharGrid` and `HeightGrid` are gone
hints:
  - "`pub struct Grid<T>` with `cells: Vec<T>`. The methods for every cell type go in an `impl<T> Grid<T>` block, with `T` where `char` or `u8` was."
  - "`vec![fill; width * height]` clones `fill` into each cell, so `new` needs `T: Clone`. The bound can go on the block: `impl<T: Clone> Grid<T>`."
  - "A method for one cell type goes in a block for that type, as `distance_from_origin` did: `impl Grid<char> { pub fn render(&self) -> String { … } }`."
folder: /home/learner/lab/crates/grid
setup: |
  @include shared/generic-types.sh
checks:
  - name: Grid passes the tests
    run: |
      sy-test /home/learner/lab/crates/grid <<'RS'
      use grid::Grid;

      #[test]
      fn a_map_of_chars() {
          let mut map = Grid::new(3, 2, '.');
          map.set(1, 0, '#');
          map.set(2, 1, '@');
          map.set(3, 0, 'x');
          assert_eq!(map.get(1, 0), Some(&'#'));
          assert_eq!(map.get(0, 2), None);
          assert_eq!(map.render(), ".#.\n..@\n");
      }

      #[test]
      fn a_map_of_heights() {
          let mut heights: Grid<u8> = Grid::new(2, 2, 0);
          heights.set(0, 1, 7);
          heights.set(1, 1, 3);
          assert_eq!(heights.get(0, 1), Some(&7));
          assert_eq!(heights.get(1, 0), Some(&0));
          assert_eq!(heights.highest(), 7);
      }

      #[test]
      fn a_grid_of_strings() {
          let mut labels = Grid::new(2, 1, String::from("empty"));
          labels.set(1, 0, String::from("door"));
          assert_eq!(labels.get(0, 0), Some(&String::from("empty")));
          assert_eq!(labels.get(1, 0), Some(&String::from("door")));
      }
      RS
    expect: ok
  - name: CharGrid and HeightGrid are gone
    run: grep -c -E 'struct (CharGrid|HeightGrid)' /home/learner/lab/crates/grid/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/grid
    expect: ok
solution: |
  cd /home/learner/lab/crates/grid
  cat > src/lib.rs <<'RS'
  /// A grid of `T`s, `width` columns by `height` rows, stored row by row.
  pub struct Grid<T> {
      width: usize,
      height: usize,
      cells: Vec<T>,
  }

  impl<T: Clone> Grid<T> {
      /// A grid with every cell set to `fill`.
      pub fn new(width: usize, height: usize, fill: T) -> Grid<T> {
          Grid {
              width,
              height,
              cells: vec![fill; width * height],
          }
      }
  }

  impl<T> Grid<T> {
      /// The cell at column `x`, row `y`, or `None` outside the grid.
      pub fn get(&self, x: usize, y: usize) -> Option<&T> {
          if x < self.width && y < self.height {
              Some(&self.cells[y * self.width + x])
          } else {
              None
          }
      }

      /// Sets the cell at column `x`, row `y`. Outside the grid, does nothing.
      pub fn set(&mut self, x: usize, y: usize, value: T) {
          if x < self.width && y < self.height {
              self.cells[y * self.width + x] = value;
          }
      }
  }

  impl Grid<char> {
      /// The grid as text, one line per row.
      pub fn render(&self) -> String {
          let mut text = String::new();
          for (i, cell) in self.cells.iter().enumerate() {
              text.push(*cell);
              if (i + 1) % self.width == 0 {
                  text.push('\n');
              }
          }
          text
      }
  }

  impl Grid<u8> {
      /// The highest cell, or 0 for a grid with no cells.
      pub fn highest(&self) -> u8 {
          let mut highest = 0;
          for &cell in &self.cells {
              if cell > highest {
                  highest = cell;
              }
          }
          highest
      }
  }
  RS
  cargo build
```

```task
id: one-cell
title: One enum for every kind of cell
goal: |
  `~/lab/crates/cells` is part of a spreadsheet. A cell is empty, holds a value, or holds an error message such as `#DIV/0!`. There are two enums for it, `NumberCell` for numbers and `TextCell` for text, with the same three methods. Replace them with one generic enum, `Cell<T>`:

  - its variants are `Empty`, `Value(T)` and `Error(String)`: an error is a message, whatever the cell holds
  - `value()`, `is_error()` and `value_or(default)` work as before, for a cell of any type
  - like the old enums, a `Cell` can be printed with `{:?}` and compared with `==`
  - `NumberCell` and `TextCell` are gone
hints:
  - "`pub enum Cell<T>` declares `T`. `Value(T)` uses it; `Error(String)` doesn't."
  - "The methods go in `impl<T> Cell<T>`, with `T` where `f64` or `String` was: `value` returns `Option<&T>`, and `value_or` takes and returns a `T`."
  - "Keep `#[derive(Debug, PartialEq)]` on the enum. A derive works on a generic type: it implements `Debug` for `Cell<T>` whenever `T` implements `Debug`."
folder: /home/learner/lab/crates/cells
setup: |
  @include shared/generic-types.sh
checks:
  - name: Cell passes the tests
    run: |
      sy-test /home/learner/lab/crates/cells <<'RS'
      use cells::Cell;

      #[test]
      fn numbers() {
          let price = Cell::Value(2.5);
          assert_eq!(price.value(), Some(&2.5));
          assert!(!price.is_error());
          assert_eq!(price.value_or(0.0), 2.5);

          let broken: Cell<f64> = Cell::Error(String::from("#DIV/0!"));
          assert!(broken.is_error());
          assert_eq!(broken.value(), None);
          assert_eq!(broken.value_or(0.0), 0.0);
      }

      #[test]
      fn text() {
          let name = Cell::Value(String::from("Ada"));
          assert_eq!(name.value(), Some(&String::from("Ada")));
          let empty: Cell<String> = Cell::Empty;
          assert_eq!(empty.value_or(String::from("-")), "-");
      }

      #[test]
      fn any_type() {
          let day = Cell::Value((2026, 10, 14));
          assert_eq!(day.value(), Some(&(2026, 10, 14)));
          assert_eq!(Cell::<bool>::Empty, Cell::Empty);
          let missing: Cell<u8> = Cell::Error(String::from("#REF!"));
          assert_eq!(format!("{missing:?}"), "Error(\"#REF!\")");
      }
      RS
    expect: ok
  - name: NumberCell and TextCell are gone
    run: grep -c -E 'enum (NumberCell|TextCell)' /home/learner/lab/crates/cells/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/cells
    expect: ok
solution: |
  cd /home/learner/lab/crates/cells
  cat > src/lib.rs <<'RS'
  /// A spreadsheet cell that holds a `T`.
  #[derive(Debug, PartialEq)]
  pub enum Cell<T> {
      Empty,
      Value(T),
      Error(String),
  }

  impl<T> Cell<T> {
      /// The value, if the cell has one.
      pub fn value(&self) -> Option<&T> {
          match self {
              Cell::Value(value) => Some(value),
              _ => None,
          }
      }

      /// Whether the cell holds an error.
      pub fn is_error(&self) -> bool {
          matches!(self, Cell::Error(_))
      }

      /// The value, or `default` for an empty cell or an error.
      pub fn value_or(self, default: T) -> T {
          match self {
              Cell::Value(value) => value,
              _ => default,
          }
      }
  }
  RS
  cargo build
```
