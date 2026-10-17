---
id: derivable-traits
title: Derivable traits
summary: "`#[derive(…)]` writes trait implementations from a struct's fields. Derive `Clone` and `Copy` to duplicate values, `PartialEq` and `Eq` to compare them, `PartialOrd` and `Ord` to order and sort them, `Hash` to use them as set and map keys, and `Default` to build them from defaults. Each derive needs the same trait on every field, and some traits need others first; read the errors when a derive is refused."
minutes: 40
objectives:
  - Say what each of the nine standard derivable traits gives a type, and what the derived code does with the fields
  - Choose between `Clone` and `Copy`, and read E0204 when a field cannot be copied
  - Compare and sort values with the derived `PartialEq`, `Eq`, `PartialOrd` and `Ord`, and predict a derived ordering from the field order
  - Read the errors for a refused derive, a field that lacks the trait, a missing supertrait, `Display` and a derive on a function
sources:
  - title: The Rust Programming Language, Appendix C, Derivable Traits
    url: https://doc.rust-lang.org/book/appendix-03-derivable-traits.html
  - title: Rust API Guidelines, Interoperability
    url: https://rust-lang.github.io/api-guidelines/interoperability.html
resources:
  - title: Module std::cmp
    url: https://doc.rust-lang.org/std/cmp/index.html
    kind: reference
    note: "`PartialEq`, `Eq`, `PartialOrd`, `Ord` and `Ordering`, with the rules a hand-written implementation must keep."
  - title: Trait std::marker::Copy
    url: https://doc.rust-lang.org/std/marker/trait.Copy.html
    kind: reference
    note: When a type can be `Copy`, when it should be, and how `Copy` relates to `Clone`.
---

## What a derive writes

`#[derive(Debug)]` gave `Rectangle` a `Debug` implementation without a line of formatting code. Appendix C of the Book: "The `derive` attribute generates code that will implement a trait with its own default implementation on the type you've annotated with the `derive` syntax." The standard library has nine derivable traits: "The traits listed here are the only ones defined by the standard library that can be implemented on your types using `derive`."

| Trait | Gives the type | The derived code |
| --- | --- | --- |
| `Debug` | `{:?}` and `{:#?}` | prints the name, then each field with its own `Debug` |
| `Clone` | `.clone()` | clones each field |
| `Copy` | copies instead of moves | copies the bytes; no code runs |
| `PartialEq` | `==` and `!=` | equal when every field is equal |
| `Eq` | a promise: every value equals itself | nothing to run; checks each field is `Eq` |
| `PartialOrd` | `<`, `>`, `<=`, `>=`, `partial_cmp` | compares fields in declaration order |
| `Ord` | `cmp`, `max`, `min`, sorting | the same order, always defined |
| `Hash` | use as a `HashSet` or `HashMap` key | hashes each field |
| `Default` | `Type::default()` | each field's own default |

The pattern in the last column: a derive works field by field, so every field must have the trait too. The examples run in the `structs` package: `cd ~/lab/structs`, or `cargo new structs` in `~/lab` if it is not there.

## Clone

`Clone` makes an independent copy of a value, heap data and all:

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone)]
struct Ticket {
    id: u32,
    title: String,
}

fn main() {
    let first = Ticket {
        id: 7,
        title: String::from("Fix the login page"),
    };
    let mut second = first.clone();
    second.title.push_str(" again");

    println!("{first:?}");
    println!("{second:?}");
    println!("both are ticket {}", first.id);
    println!("first.title at {:p}", first.title.as_ptr());
    println!("second.title at {:p}", second.title.as_ptr());
}
$ cargo run -q
Ticket { id: 7, title: "Fix the login page" }
Ticket { id: 7, title: "Fix the login page again" }
both are ticket 7
first.title at 0xaaaafbcd2d50
second.title at 0xaaaafbcd2d70
```

`second` started as a copy of `first`, and changing its title left `first`'s alone. The two titles live at different addresses: `clone` made a new heap buffer for the new `String`. The Book: "Deriving `Clone` implements the `clone` method, which when implemented for the whole type, calls `clone` on each of the parts of the type. This means all the fields or values in the type must also implement `Clone` to derive `Clone`." A field without it stops the derive:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Owner {
    name: String,
}

#[derive(Debug, Clone)]
struct Ticket {
    id: u32,
    owner: Owner,
}

fn main() {
    let first = Ticket {
        id: 7,
        owner: Owner {
            name: String::from("Ada"),
        },
    };
    let second = first.clone();
    println!("{first:?} {second:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0277]: the trait bound `Owner: Clone` is not satisfied
 --> src/main.rs:9:5
  |
6 | #[derive(Debug, Clone)]
  |                 ----- in this derive macro expansion
...
9 |     owner: Owner,
  |     ^^^^^^^^^^^^ the trait `Clone` is not implemented for `Owner`
  |
help: consider annotating `Owner` with `#[derive(Clone)]`
  |
2 + #[derive(Clone)]
3 | struct Owner {
  |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0277](https://doc.rust-lang.org/error_codes/E0277.html), "the trait bound `Owner: Clone` is not satisfied", pointing at the field and at the derive that needs it, "in this derive macro expansion". The help line writes the fix: derive `Clone` for `Owner` too.

## Copy

A `Copy` type is copied where other types move: on assignment, on a call, on a return. The Book: "The `Copy` trait allows you to duplicate a value by only copying bits stored on the stack; no arbitrary code is necessary."

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone, Copy)]
struct Point {
    x: i32,
    y: i32,
}

fn shift(mut p: Point, dx: i32) -> Point {
    p.x += dx;
    p
}

fn main() {
    let a = Point { x: 1, y: 2 };
    let b = a;
    let c = shift(a, 10);
    println!("a {a:?}, a.y is {}", a.y);
    println!("b {b:?}");
    println!("c {c:?}");
}
$ cargo run -q
a Point { x: 1, y: 2 }, a.y is 2
b Point { x: 1, y: 2 }
c Point { x: 11, y: 2 }
```

`let b = a;` and `shift(a, 10)` each copied `a`, so `a` is still usable afterwards, unchanged. `shift` changed its own copy, `p`. Without `Copy`, the first line would have moved `a` and the second would be E0382.

`Copy` needs `Clone`:

```console runnable
$ cat src/main.rs
#[derive(Debug, Copy)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let a = Point { x: 1, y: 2 };
    let b = a;
    println!("{a:?} {b:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0277]: the trait bound `Point: Clone` is not satisfied
   --> src/main.rs:2:8
    |
  1 | #[derive(Debug, Copy)]
    |                 ---- in this derive macro expansion
  2 | struct Point {
    |        ^^^^^ the trait `Clone` is not implemented for `Point`
    |
note: required by a bound in `Copy`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/marker.rs:454:17
    |
454 | pub trait Copy: Clone {
    |                 ^^^^^ required by this bound in `Copy`
help: consider annotating `Point` with `#[derive(Clone)]`
    |
  2 + #[derive(Clone)]
  3 | struct Point {
    |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

E0277, "the trait bound `Point: Clone` is not satisfied", and the note shows why from the standard library's source: `pub trait Copy: Clone`. `Clone` is a **supertrait** of `Copy`: a type must be `Clone` to be `Copy`. The Book: "A type that implements `Copy` must also implement `Clone` because a type that implements `Copy` has a trivial implementation of `Clone` that performs the same task as `Copy`." Derive the two together, `#[derive(Clone, Copy)]`.

A `String` field rules `Copy` out:

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone, Copy)]
struct Ticket {
    id: u32,
    title: String,
}

fn main() {
    let first = Ticket {
        id: 7,
        title: String::from("Fix the login page"),
    };
    let second = first;
    println!("{first:?} {second:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0204]: the trait `Copy` cannot be implemented for this type
 --> src/main.rs:2:8
  |
1 | #[derive(Debug, Clone, Copy)]
  |                        ---- in this derive macro expansion
2 | struct Ticket {
  |        ^^^^^^
3 |     id: u32,
4 |     title: String,
  |     ------------- this field does not implement `Copy`

For more information about this error, try `rustc --explain E0204`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0204](https://doc.rust-lang.org/error_codes/E0204.html): "the trait `Copy` cannot be implemented for this type", and "this field does not implement `Copy`". The Book: "You can derive `Copy` on any type whose parts all implement `Copy`." A bit-for-bit copy of a `String` would give two owners of one heap buffer, and both would free it, as [[ownership]] showed. `Clone` is the way to copy a `Ticket`.

`Copy` suits small values made of numbers, `bool`s, `char`s and other `Copy` types, such as a `Point` or a `Rgb`. The Book: "The `Copy` trait is rarely required; types that implement `Copy` have optimizations available, meaning you don't have to call `clone`, which makes the code more concise."

## PartialEq and Eq

`==` on a struct needs `PartialEq`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let a = Point { x: 1, y: 2 };
    let b = Point { x: 1, y: 2 };
    println!("{}", a == b);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0369]: binary operation `==` cannot be applied to type `Point`
  --> src/main.rs:10:22
   |
10 |     println!("{}", a == b);
   |                    - ^^ - Point
   |                    |
   |                    Point
   |
note: an implementation of `PartialEq` might be missing for `Point`
  --> src/main.rs:2:1
   |
 2 | struct Point {
   | ^^^^^^^^^^^^ must implement `PartialEq`
help: consider annotating `Point` with `#[derive(PartialEq)]`
   |
 2 + #[derive(PartialEq)]
 3 | struct Point {
   |

For more information about this error, try `rustc --explain E0369`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0369](https://doc.rust-lang.org/error_codes/E0369.html): "binary operation `==` cannot be applied to type `Point`", with "an implementation of `PartialEq` might be missing for `Point`" and the derive to add. With it:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let a = Point { x: 1, y: 2 };
    let b = Point { x: 1, y: 2 };
    let c = Point { x: 1, y: 3 };
    println!("a == b: {}", a == b);
    println!("a == c: {}", a == c);
    println!("a != c: {}", a != c);
    assert_eq!(a, b);
    assert_eq!(a, c);
    println!("not printed");
}
$ cargo run -q
a == b: true
a == c: false
a != c: true

thread 'main' (1141) panicked at src/main.rs:15:5:
assertion `left == right` failed
  left: Point { x: 1, y: 2 }
 right: Point { x: 1, y: 3 }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The Book: "When `PartialEq` is derived on structs, two instances are equal only if all fields are equal, and the instances are not equal if any fields are not equal." `!=` comes with it. `assert_eq!` needs both `PartialEq`, to compare, and `Debug`, to print the two sides when they differ: "assertion `left == right` failed", then `left:` and `right:` in `Debug` format. The panic stops the program, so `not printed` is not printed. Tests use `assert_eq!` all the time, in [[testing]].

`Eq` adds no method. The Book: "Its purpose is to signal that for every value of the annotated type, the value is equal to itself." Most types keep that promise. Floating-point numbers do not:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq, Eq)]
struct Reading {
    sensor: u32,
    value: f64,
}

fn main() {
    let a = Reading {
        sensor: 1,
        value: 0.5,
    };
    println!("{}", a == a);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0277]: the trait bound `f64: Eq` is not satisfied
   --> src/main.rs:4:5
    |
  1 | #[derive(Debug, PartialEq, Eq)]
    |                            -- in this derive macro expansion
...
  4 |     value: f64,
    |     ^^^^^^^^^^ the trait `Eq` is not implemented for `f64`
    |
    = help: the following other types implement trait `Eq`:
              i128
              i16
              i32
              i64
              i8
              isize
              u128
              u16
            and 4 others
note: required by a bound in `std::cmp::AssertParamIsEq`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cmp.rs:392:31
    |
392 | pub struct AssertParamIsEq<T: Eq + PointeeSized> {
    |                               ^^ required by this bound in `AssertParamIsEq`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

E0277, "the trait bound `f64: Eq` is not satisfied", with a list of types that are `Eq`, the integers among them. The note names `AssertParamIsEq`, a helper the derived code uses to check each field's type. The reason is NaN, "not a number":

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq, PartialOrd)]
struct Reading {
    sensor: u32,
    value: f64,
}

fn main() {
    let a = Reading {
        sensor: 1,
        value: f64::NAN,
    };
    let b = Reading {
        sensor: 1,
        value: f64::NAN,
    };
    let low = Reading {
        sensor: 1,
        value: 0.5,
    };
    let high = Reading {
        sensor: 1,
        value: 2.0,
    };

    println!("a == b: {}", a == b);
    println!("low < high: {}", low < high);
    println!("low.partial_cmp(&high): {:?}", low.partial_cmp(&high));
    println!("a.partial_cmp(&low): {:?}", a.partial_cmp(&low));
}
$ cargo run -q
a == b: false
low < high: true
low.partial_cmp(&high): Some(Less)
a.partial_cmp(&low): None
```

The Book: "The implementation of floating-point numbers states that two instances of the not-a-number (NaN) value are not equal to each other." So two `Reading`s with NaN values are not equal, and a `Reading` would not even equal itself: `PartialEq` is all an `f64` field allows. The same NaN gives `partial_cmp` its `None`, below.

## PartialOrd and Ord

`PartialOrd` gives `<`, `>`, `<=` and `>=`. The Book: "When derived on structs, `PartialOrd` compares two instances by comparing the value in each field in the order in which the fields appear in the struct definition." The first field decides, unless it is equal; then the second decides, and so on. The order of the fields is the order of the comparison:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq, PartialOrd)]
struct Version {
    major: u32,
    minor: u32,
    patch: u32,
}

#[derive(Debug, PartialEq, PartialOrd)]
struct Backwards {
    patch: u32,
    minor: u32,
    major: u32,
}

fn main() {
    let old = Version {
        major: 1,
        minor: 9,
        patch: 4,
    };
    let new = Version {
        major: 1,
        minor: 10,
        patch: 0,
    };
    println!("{old:?} < {new:?}: {}", old < new);

    let old = Backwards {
        major: 1,
        minor: 9,
        patch: 4,
    };
    let new = Backwards {
        major: 1,
        minor: 10,
        patch: 0,
    };
    println!("{old:?} < {new:?}: {}", old < new);
}
$ cargo run -q
Version { major: 1, minor: 9, patch: 4 } < Version { major: 1, minor: 10, patch: 0 }: true
Backwards { patch: 4, minor: 9, major: 1 } < Backwards { patch: 0, minor: 10, major: 1 }: false
```

`Version` lists `major`, `minor`, `patch`, and 1.9.4 comes before 1.10.0: the majors are equal and minor 9 is less than 10. `Backwards` holds the same numbers with `patch` first, and compares 4 with 0 before it looks at anything else. When a struct derives an ordering, its field order is part of its meaning.

`partial_cmp` is the method behind the operators. In the NaN program above, it returned `Some(Less)` for two numbers and `None` when a NaN was involved: there is no answer. The Book: "Deriving `PartialOrd` implements the `partial_cmp` method, which returns an `Option<Ordering>` that will be `None` when the values given don't produce an ordering." `Option` and `Ordering` are enums, in [[enums-and-patterns]].

`Ord` promises an answer every time. Its method, `cmp`, returns an `Ordering` with no `Option` around it, and sorting and `max` need it:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Version {
    major: u32,
    minor: u32,
    patch: u32,
}

fn main() {
    let mut versions = vec![
        Version {
            major: 1,
            minor: 10,
            patch: 0,
        },
        Version {
            major: 0,
            minor: 9,
            patch: 3,
        },
        Version {
            major: 1,
            minor: 9,
            patch: 4,
        },
    ];
    versions.sort();
    println!("{versions:?}");
    println!("newest {:?}", versions.iter().max());
    println!("{:?}", versions[0].cmp(&versions[1]));
}
$ cargo run -q
[Version { major: 0, minor: 9, patch: 3 }, Version { major: 1, minor: 9, patch: 4 }, Version { major: 1, minor: 10, patch: 0 }]
newest Some(Version { major: 1, minor: 10, patch: 0 })
Less
```

`sort` put the versions in order, `max` found the newest, and `cmp` returned `Less`: 0.9.3 comes before 1.9.4. A struct with an `f64` field cannot be `Ord`, so it cannot be sorted with `sort`:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq, PartialOrd)]
struct Reading {
    sensor: u32,
    value: f64,
}

fn main() {
    let mut readings = vec![
        Reading {
            sensor: 2,
            value: 0.5,
        },
        Reading {
            sensor: 1,
            value: 2.0,
        },
    ];
    readings.sort();
    println!("{readings:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0277]: the trait bound `Reading: Ord` is not satisfied
   --> src/main.rs:18:14
    |
 18 |     readings.sort();
    |              ^^^^ unsatisfied trait bound
    |
help: the trait `Ord` is not implemented for `Reading`
   --> src/main.rs:2:1
    |
  2 | struct Reading {
    | ^^^^^^^^^^^^^^
note: required by a bound in `slice::<impl [T]>::sort`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/slice.rs:133:12
    |
131 |     pub fn sort(&mut self)
    |            ---- required by a bound in this associated function
132 |     where
133 |         T: Ord,
    |            ^^^ required by this bound in `slice::<impl [T]>::sort`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

E0277, "the trait bound `Reading: Ord` is not satisfied", and the note quotes `sort`'s signature in the standard library: `where T: Ord`. Floats are sorted with `sort_by` and a comparison you choose, once closures are in hand, in [[closures-and-iterators]].

The traits build on each other. The Book: "You can only apply the `Ord` trait to types that also implement `PartialOrd` and `Eq` (and `Eq` requires `PartialEq`)." Deriving `Ord` alone fails with E0277 for the missing `Eq`, as `Copy` did without `Clone`. The full chain is the one `Version` derives: `PartialEq, Eq, PartialOrd, Ord`.

## Hash

`Hash` turns a value into a fixed-size number, its hash. Hash sets and hash maps use it to find a value fast. The Book: "The derived implementation of the `hash` method combines the result of calling `hash` on each of the parts of the type, meaning all fields or values must also implement `Hash` to derive `Hash`."

```console runnable
$ cat src/main.rs
use std::collections::HashSet;

#[derive(Debug, PartialEq, Eq, Hash)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let mut visited = HashSet::new();
    visited.insert(Point { x: 0, y: 0 });
    visited.insert(Point { x: 1, y: 2 });
    visited.insert(Point { x: 0, y: 0 });

    println!("{} distinct points", visited.len());
    println!(
        "visited (1, 2)? {}",
        visited.contains(&Point { x: 1, y: 2 })
    );
    println!(
        "visited (5, 5)? {}",
        visited.contains(&Point { x: 5, y: 5 })
    );
}
$ cargo run -q
2 distinct points
visited (1, 2)? true
visited (5, 5)? false
```

A `HashSet` keeps one copy of each value, so the second `Point { x: 0, y: 0 }` was not added: 2 distinct points. Sets and maps need `Eq` as well as `Hash`, to tell two keys with the same hash apart, and the derived `Hash` and `PartialEq` agree with each other: equal values give equal hashes. Collections are in [[collections]].

## Default

`Default` gives a type a starting value, `Type::default()`:

```console runnable
$ cat src/main.rs
#[derive(Debug, Default)]
struct Settings {
    width: u32,
    title: String,
    verbose: bool,
    ratio: f64,
    tags: Vec<String>,
}

fn main() {
    let all_default = Settings::default();
    println!("{all_default:?}");
    let s = &all_default;
    println!(
        "width {}, title {:?}, verbose {}, ratio {}, {} tags",
        s.width,
        s.title,
        s.verbose,
        s.ratio,
        s.tags.len()
    );

    let wide = Settings {
        width: 120,
        title: String::from("report"),
        ..Default::default()
    };
    println!("{wide:#?}");
}
$ cargo run -q
Settings { width: 0, title: "", verbose: false, ratio: 0.0, tags: [] }
width 0, title "", verbose false, ratio 0, 0 tags
Settings {
    width: 120,
    title: "report",
    verbose: false,
    ratio: 0.0,
    tags: [],
}
```

Each field got its own type's default: 0 for numbers, `""` for a `String`, `false` for a `bool`, an empty `Vec`. `Debug` prints the `f64` as `0.0` and `{}` prints it as `0`. The Book: "The `Default::default` function is commonly used in combination with the struct update syntax", as `wide` does: give the fields you care about and take `..Default::default()` for the rest.

A field without a default stops the derive, like any other:

```console runnable
$ cat src/main.rs
struct Owner {
    name: String,
}

#[derive(Default)]
struct Ticket {
    id: u32,
    owner: Owner,
}

fn main() {
    let t = Ticket::default();
    println!("{} {}", t.id, t.owner.name);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0277]: the trait bound `Owner: Default` is not satisfied
 --> src/main.rs:8:5
  |
5 | #[derive(Default)]
  |          ------- in this derive macro expansion
...
8 |     owner: Owner,
  |     ^^^^^^^^^^^^ the trait `Default` is not implemented for `Owner`
  |
help: consider annotating `Owner` with `#[derive(Default)]`
  |
1 + #[derive(Default)]
2 | struct Owner {
  |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

## Derives the compiler refuses

Most refused derives are one of the errors above: a field without the trait (E0277), a missing supertrait (E0277 again, `Clone` for `Copy`, `Eq` for `Ord`), or a field that cannot be copied (E0204). Two more. `Display` has no derive:

```console runnable
$ cat src/main.rs
#[derive(Debug, Display)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let p = Point { x: 1, y: 2 };
    println!("{p}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error: cannot find derive macro `Display` in this scope
    --> src/main.rs:1:17
     |
   1 | #[derive(Debug, Display)]
     |                 ^^^^^^^
     |
note: `Display` is a trait, not a derive macro
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:1187:1
     |
1187 | pub trait Display: PointeeSized {
     | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
     = help: consider implementing `Display` for your type manually

error[E0277]: `Point` doesn't implement `std::fmt::Display`
 --> src/main.rs:9:15
  |
9 |     println!("{p}");
  |               ^^^ `Point` cannot be formatted with the default formatter
  |
help: the trait `std::fmt::Display` is not implemented for `Point`
 --> src/main.rs:2:1
  |
2 | struct Point {
  | ^^^^^^^^^^^^
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `structs` (bin "structs") due to 2 previous errors
```

"cannot find derive macro `Display` in this scope", and a note: "`Display` is a trait, not a derive macro", with "consider implementing `Display` for your type manually". Appendix C: "An example of a trait that can't be derived is `Display`, which handles formatting for end users. … The Rust compiler doesn't have this insight, so it can't provide appropriate default behavior for you." The `println!` then fails with the E0277 from before.

`derive` works only on type definitions:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
fn origin() -> (i32, i32) {
    (0, 0)
}

fn main() {
    println!("{:?}", origin());
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0774]: `derive` may only be applied to `struct`s, `enum`s and `union`s
 --> src/main.rs:1:1
  |
1 |   #[derive(Debug)]
  |   ^^^^^^^^^^^^^^^^ not applicable here
2 | / fn origin() -> (i32, i32) {
3 | |     (0, 0)
4 | | }
  | |_- not a `struct`, `enum` or `union`

For more information about this error, try `rustc --explain E0774`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0774](https://doc.rust-lang.org/error_codes/E0774.html): "`derive` may only be applied to `struct`s, `enum`s and `union`s".

The nine are only the standard library's. Appendix C: "Libraries can implement `derive` for their own traits, making the list of traits you can use `derive` with truly open ended." Such derives are procedural macros, in [[procedural-macros]].

## Which to derive

The API Guidelines ask libraries to derive generously, C-COMMON-TRAITS: "Rust's trait system does not allow orphans: roughly, every impl must live either in the crate that defines the trait or the implementing type. Consequently, crates that define new types should eagerly implement all applicable, common traits." A user of your type cannot add `Debug` or `Hash` to it later; only your crate can.

- `Debug` on nearly every type, so it can be printed and used in `assert_eq!`.
- `Clone` when callers may need copies. `Copy` as well when the type is small and every field is `Copy`.
- `PartialEq`, plus `Eq` unless a field is a float.
- `PartialOrd` and `Ord` when the type has a natural order, with the fields declared in that order.
- `Hash` with `Eq`, for types that may be set members or map keys.
- `Default` when an all-defaults value makes sense.

## Check yourself

```quiz
id: copy-string
question: "Why does `#[derive(Clone, Copy)] struct Ticket { id: u32, title: String }` fail with E0204?"
options:
  - text: "`String` is not `Copy`, and a type can be `Copy` only if all its fields are"
    correct: true
  - text: "`Clone` and `Copy` cannot be derived together"
    why: "They must be: `Copy` needs `Clone`. `#[derive(Clone, Copy)]` is the usual pair."
  - text: "Structs with more than one field cannot be `Copy`"
    why: "`Point { x: i32, y: i32 }` is `Copy` with two fields. What matters is each field's type."
explain: "Copying a `String`'s bytes would give two owners of one heap buffer. Derive `Clone` alone, and call `.clone()` where a copy is needed."
```

```quiz
id: derived-order
question: "`#[derive(PartialEq, PartialOrd)] struct Score { bonus: u32, points: u32 }`. Is `Score { bonus: 1, points: 10 } < Score { bonus: 2, points: 0 }`?"
options:
  - text: "Yes: `bonus` is declared first, and 1 is less than 2"
    correct: true
  - text: "No: 10 points is more than 0 points"
    why: "The derived comparison looks at `points` only when the `bonus` fields are equal."
  - text: "It does not compile: `PartialOrd` needs `Ord`"
    why: "It is the other way round: `Ord` needs `PartialOrd`. `PartialOrd` needs only `PartialEq`."
explain: "A derived ordering compares fields in declaration order. Put the field that should decide first."
```

```quiz
id: float-eq
question: "A struct has an `f64` field. Which derives can it have?"
options:
  - text: "`PartialEq` and `PartialOrd`, but not `Eq` or `Ord`"
    correct: true
  - text: "All four comparison traits"
    why: "`f64` is not `Eq` or `Ord`: NaN is not equal to itself and has no place in an order. The derive fails with E0277."
  - text: "None of them: floats cannot be compared"
    why: "`0.5 < 2.0` works. Only NaN breaks the rules, so the partial traits are there and the total ones are not."
explain: "Without `Ord` there is no `sort` or `max`. Sorting such values takes `sort_by` with a comparison you choose."
```

```quiz
id: assert-needs
question: "`assert_eq!(a, b)` with two `Point`s fails to compile. Which derives does `Point` need?"
options:
  - text: "`PartialEq` and `Debug`"
    correct: true
  - text: "`PartialEq` only"
    why: "`assert_eq!` prints both values when they differ, so it needs `Debug` too."
  - text: "`Eq` and `Display`"
    why: "`assert_eq!` compares with `==`, which is `PartialEq`, and prints with `{:?}`, which is `Debug`."
explain: "A failed `assert_eq!` panics with `left:` and `right:` printed in `Debug` format."
```

```quiz
id: why-eagerly
question: "Why do the API Guidelines ask a library to derive common traits like `Debug` and `Hash` for its public types?"
options:
  - text: "Only the crate that defines a type or the trait can implement the trait for it, so users cannot add it later"
    correct: true
  - text: "Derived traits make the type smaller in memory"
    why: "Derives add code, not data. A `Point` is 8 bytes with or without them."
  - text: "Types without `Debug` cannot be compiled"
    why: "They compile; they just cannot be printed with `{:?}` or used in `assert_eq!`."
explain: "Trait implementations follow the orphan rule. A user who needs `Hash` on your type can only wrap it in a newtype."
```

```quiz
id: default-and-update-syntax
question: "A settings struct derives `Default`. What does `Settings { width: 120, ..Default::default() }` give, and when does the derive stop working?"
options:
  - text: "That width with every other field at its own type's default — and the derive fails when a field's type has no `Default` of its own"
    correct: true
  - text: "That width and every other field left uninitialised, which the compiler then refuses"
    correct: false
  - text: "A clone of a hidden default instance, so the derive needs `Clone` as well"
    correct: false
  - text: "That width with the other fields zeroed, whatever their types"
    correct: false
explain: "Each field gets its own type's default: 0 for a number, the empty string, `false`, an empty vector. A field whose type derives nothing is E0277, with the help pointing at the type to annotate."
```

```command
id: explain-e0204
question: Every error above ends with a hint for the long explanation. Ask the compiler to explain E0204.
accept: [rustc --explain E0204]
pattern: '^rustc --explain E0204$'
placeholder: rustc …
```

## Practice

```task
id: derive-to-compare
title: Derive to compare
goal: |
  `~/lab/records/card` clones a `Card`, prints cards with `{:?}`, compares them with `==` and checks them with `assert_eq!`, and fails with E0599, E0277 and E0369. Add the one derive line that makes it compile and print both comparisons, with Clippy clean.
hints:
  - "Each error names a trait: `.clone()` needs one, `{:?}` another, `==` a third."
  - "`assert_eq!` needs nothing beyond those three: it compares with `PartialEq` and prints with `Debug`."
folder: /home/learner/lab/records/card
setup: |
  @include shared/derives.sh
checks:
  - name: cargo run prints both comparisons
    run: sy-run /home/learner/lab/records/card
    expect: |
      Card { rank: 1, suit: 'S' } == Card { rank: 1, suit: 'S' }: true
      Card { rank: 1, suit: 'S' } == Card { rank: 13, suit: 'S' }: false
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/card
    expect: ok
solution: |
  cd /home/learner/lab/records/card
  sed -i '1i #[derive(Debug, Clone, PartialEq)]' src/main.rs
  cargo run
```

```task
id: sort-versions
title: Sort versions
goal: |
  `~/lab/records/versions` sorts a list of versions, and `Version` has no ordering yet (E0277). Derive what `sort` needs, and make the derived order compare the major number first, then the minor, then the patch, so that the program prints `0.9.0`, `1.2.9`, `1.2.10` and `1.10.0`, one per line.
hints:
  - "`sort` needs `Ord`, and `Ord` needs `PartialOrd` and `Eq`, which need `PartialEq`."
  - "With the derives alone, the output starts `0.9.0`, `1.10.0`. A derived order compares fields in the order they are declared: which is declared first?"
folder: /home/learner/lab/records/versions
setup: |
  @include shared/derives.sh
checks:
  - name: cargo run prints the versions in order
    run: sy-run /home/learner/lab/records/versions
    expect: |
      0.9.0
      1.2.9
      1.2.10
      1.10.0
  - name: Version derives Ord
    run: grep -c -w Ord /home/learner/lab/records/versions/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/versions
    expect: ok
solution: |
  cd /home/learner/lab/records/versions
  cat > src/main.rs <<'RS'
  #[derive(PartialEq, Eq, PartialOrd, Ord)]
  struct Version {
      major: u32,
      minor: u32,
      patch: u32,
  }

  impl Version {
      fn new(major: u32, minor: u32, patch: u32) -> Self {
          Version {
              patch,
              minor,
              major,
          }
      }
  }

  fn main() {
      let mut versions = vec![
          Version::new(1, 2, 9),
          Version::new(0, 9, 0),
          Version::new(1, 10, 0),
          Version::new(1, 2, 10),
      ];
      versions.sort();
      for v in &versions {
          println!("{}.{}.{}", v.major, v.minor, v.patch);
      }
  }
  RS
  cargo run
```

```task
id: refused-derives
title: Refused derives
goal: |
  `~/lab/records/config` derives six traits for `Config`, and the compiler refuses two of them (E0204 and E0277). Remove exactly the derives that cannot apply to this struct, and keep the others, so the program prints both configs and `same: false`.
hints:
  - "E0204 names a trait and a field that rules it out. Which field is not `Copy`?"
  - "E0277 is about `f64`. Which of the comparison traits can a struct with an `f64` not have?"
folder: /home/learner/lab/records/config
setup: |
  @include shared/derives.sh
checks:
  - name: cargo run prints both configs and the comparison
    run: sy-run /home/learner/lab/records/config
    expect: |
      Config { name: "api", retries: 0, ratio: 0.0 }
      Config { name: "api", retries: 3, ratio: 0.0 }
      same: false
  - name: Copy is gone
    run: grep -c -w Copy /home/learner/lab/records/config/src/main.rs
    expect: "0"
  - name: Eq is gone, PartialEq stays
    run: grep -c -w Eq /home/learner/lab/records/config/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/records/config
  sed -i 's/#\[derive(Debug, Clone, Copy, PartialEq, Eq, Default)\]/#[derive(Debug, Clone, PartialEq, Default)]/' src/main.rs
  cargo run
```
