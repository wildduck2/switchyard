---
id: defining-enums
title: Defining enums
summary: "An enum is a type whose value is one of a fixed set of variants. Define unit, tuple and struct variants, let each variant carry the data it needs, and build values with the variant names, which double as constructor functions. Give an enum methods, read E0609, E0573 and E0599 when code treats a variant as a type, then set explicit discriminants, cast unit-only enums with `as`, and read E0605, E0081, E0370 and E0732. Last, see how big an enum is and where its tag lives."
minutes: 35
objectives:
  - Define an enum with unit, tuple and struct variants, and build values of each
  - Say why a variant is a value of its enum and not a type, and read E0609, E0573 and E0599
  - Give an enum methods and associated functions in an `impl` block
  - Set explicit discriminants, cast unit-only enums with `as`, and read E0605, E0081, E0370 and E0732
  - Say how big an enum is, and what its tag records
sources:
  - title: The Rust Programming Language, 6.1 Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: The Rust Reference, Enumerations
    url: https://doc.rust-lang.org/reference/items/enumerations.html
  - title: The Rust Reference, Type layout
    url: https://doc.rust-lang.org/reference/type-layout.html
resources:
  - title: std::mem::discriminant
    url: https://doc.rust-lang.org/std/mem/fn.discriminant.html
    kind: reference
    note: "Compares which variant two values hold, ignoring the data inside them."
  - title: Rust by Example, Enums
    url: https://doc.rust-lang.org/rust-by-example/custom_types/enum.html
    kind: reference
    note: "Short runnable examples of variants with data, `use` on variants, and C-like enums."
---

## One of a fixed set

A struct groups values that belong together: a `User` has a name **and** an email **and** a count. An enum says a value is **one of** a few possibilities: an IP address is version 4 **or** version 6, a message is quit **or** move **or** write. The Book puts it this way: "enums give you a way of saying a value is one of a possible set of values".

The examples run in a package named `enums`: `cd ~/lab` and `cargo new enums`, then `cd enums`. Each example replaces `src/main.rs`.

## Unit variants

The simplest enum lists names and nothing else:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum IpAddrKind {
    V4,
    V6,
}

fn route(kind: IpAddrKind) {
    println!("routing {kind:?}");
}

fn main() {
    let four = IpAddrKind::V4;
    let six = IpAddrKind::V6;
    route(four);
    route(six);
}
$ cargo run -q
routing V4
routing V6
```

- `enum IpAddrKind { V4, V6 }` defines a new type, `IpAddrKind`, with two **variants**, `V4` and `V6`. Variants carry no data here, so they are called **unit variants**, like the unit structs of [[structs-and-methods]].
- `IpAddrKind::V4` builds a value. The variant's name is namespaced under the enum's name with `::`, so two enums can both have a `V4` without a clash.
- `four` and `six` have the same type, `IpAddrKind`, so one function, `route(kind: IpAddrKind)`, takes either.
- `#[derive(Debug)]` works on enums as on structs, and `{kind:?}` prints the variant's name: `V4`, then `V6`.

## A kind beside the data

A unit enum says which kind an address is, but not the address itself. One way to keep both is a struct with a `kind` field next to the data:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum IpAddrKind {
    V4,
    V6,
}

struct IpAddr {
    kind: IpAddrKind,
    address: String,
}

fn main() {
    let home = IpAddr {
        kind: IpAddrKind::V4,
        address: String::from("127.0.0.1"),
    };
    let loopback = IpAddr {
        kind: IpAddrKind::V6,
        address: String::from("::1"),
    };
    let wrong = IpAddr {
        kind: IpAddrKind::V4,
        address: String::from("::1"),
    };
    for ip in [home, loopback, wrong] {
        println!("{:?} {}", ip.kind, ip.address);
    }
}
$ cargo run -q
V4 127.0.0.1
V6 ::1
V4 ::1
```

The first two values are right: `127.0.0.1` is a version 4 address, `::1` a version 6 one. The third, `wrong`, pairs `V4` with `::1`, and the compiler accepts it, because the struct says nothing about which `address` goes with which `kind`. Every function that reads an `IpAddr` has to trust that the two fields agree.

## Variants that carry data

The fix is to put the data inside the variant, so the kind and its data cannot disagree:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum IpAddr {
    V4(u8, u8, u8, u8),
    V6(String),
}

fn main() {
    let home = IpAddr::V4(127, 0, 0, 1);
    let loopback = IpAddr::V6(String::from("::1"));
    println!("{home:?}");
    println!("{loopback:?}");

    let make = IpAddr::V6;
    let other = make(String::from("fe80::1"));
    println!("{other:?}");
}
$ cargo run -q
warning: fields `0`, `1`, `2`, and `3` are never read
 --> src/main.rs:3:8
  |
3 |     V4(u8, u8, u8, u8),
  |     -- ^^  ^^  ^^  ^^
  |     |
  |     fields in this variant
  |
  = note: `IpAddr` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the fields to be of unit type to suppress this warning while preserving the field numbering, or remove the fields
  |
3 -     V4(u8, u8, u8, u8),
3 +     V4((), (), (), ()),
  |

warning: field `0` is never read
 --> src/main.rs:4:8
  |
4 |     V6(String),
  |     -- ^^^^^^
  |     |
  |     field in this variant
  |
  = note: `IpAddr` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
help: consider changing the field to be of unit type to suppress this warning while preserving the field numbering, or remove the field
  |
4 -     V6(String),
4 +     V6(()),
  |

V4(127, 0, 0, 1)
V6("::1")
V6("fe80::1")
```

- `V4(u8, u8, u8, u8)` is a **tuple variant**: it carries four `u8` values, by position, like a tuple struct. `V6(String)` carries one `String`. Each variant has its own types and its own number of fields; a struct cannot do that.
- `IpAddr::V4(127, 0, 0, 1)` builds a value by calling the variant with its data. A version 4 address with text in it is now a type error, so the `wrong` value from before cannot be written.
- `let make = IpAddr::V6;` and `make(String::from("fe80::1"))` show what the Book says in so many words: "the name of each enum variant that we define also becomes a function that constructs an instance of the enum". `IpAddr::V6` is a function from `String` to `IpAddr`, and it can be stored and called like one.

The program runs and prints the three values, but the build warns twice first. Read the first warning:

- ``fields `0`, `1`, `2`, and `3` are never read``: the compiler's dead-code check sees that no code ever reads the four numbers out of a `V4`. Tuple fields are named by position, `0` to `3`.
- `` `IpAddr` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis ``: printing with `{:?}` does read them, but a derived `Debug` does not count, so that a type that is only ever printed for debugging still gets flagged.
- The `help` suggests turning the fields into `()`, which keeps them numbered but holds nothing. That is not what this program wants: the data is the point.

Programs that use the data read it with `match`, as the methods section below does, and the warning goes away. Until then, `#[allow(dead_code)]` on the enum tells the compiler the unread fields are on purpose, which the next example uses.

## Four kinds of variant in one enum

Variants of one enum can each take a different shape. The Book's `Message` enum has all three:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
#[allow(dead_code)]
enum Message {
    Quit,
    Move { x: i32, y: i32 },
    Write(String),
    ChangeColor(i32, i32, i32),
}

fn main() {
    let messages = [
        Message::Quit,
        Message::Move { x: 10, y: -3 },
        Message::Write(String::from("hello")),
        Message::ChangeColor(255, 160, 0),
    ];
    for m in &messages {
        println!("{m:?}");
    }
    println!("{:#?}", messages[1]);
}
$ cargo run -q
Quit
Move { x: 10, y: -3 }
Write("hello")
ChangeColor(255, 160, 0)
Move {
    x: 10,
    y: -3,
}
```

| Variant | Kind | Carries | Built with |
| --- | --- | --- | --- |
| `Quit` | unit variant | nothing | `Message::Quit` |
| `Move { x: i32, y: i32 }` | struct variant | named fields, like a struct | `Message::Move { x: 10, y: -3 }` |
| `Write(String)` | tuple variant | one value, by position | `Message::Write(String::from("hello"))` |
| `ChangeColor(i32, i32, i32)` | tuple variant | three values, by position | `Message::ChangeColor(255, 160, 0)` |

- The array `messages` holds four values of one type, `Message`, even though each was built from a different variant. Four separate structs could not share an array.
- `{m:?}` prints each value in Rust syntax, its variant name and data, and `{:#?}` spreads `messages[1]` over several lines as it does for structs.
- `#[allow(dead_code)]` sits on the enum, next to the derive, and silences the warning above for this one type.

## A variant is not a type

The enum is the type. A variant is one way to build a value of it, and code that treats a variant like a type or a struct fails. Reading a field straight off a value:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Move { x: i32, y: i32 },
}

fn main() {
    let m = Message::Move { x: 10, y: -3 };
    println!("{}", m.x);
    let q = Message::Quit;
    println!("{q:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0609]: no field `x` on type `Message`
 --> src/main.rs:9:22
  |
9 |     println!("{}", m.x);
  |                      ^ unknown field

For more information about this error, try `rustc --explain E0609`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0609](https://doc.rust-lang.org/error_codes/E0609.html), "no field `x` on type `Message`". `m` is a `Message`, and a `Message` might be a `Quit`, which has no `x`. The compiler does not track which variant a variable holds, so the field is reachable only by first checking the variant, with `match`. Naming a variant where a type goes:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Write(String),
}

fn stop(m: Message::Quit) {
    println!("{m:?}");
}

fn main() {
    stop(Message::Quit);
    println!("{:?}", Message::Write(String::from("hi")));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0573]: expected type, found variant `Message::Quit`
 --> src/main.rs:7:12
  |
7 | fn stop(m: Message::Quit) {
  |            ^^^^^^^^^^^^^ not a type
  |
help: try using the variant's enum
  |
7 - fn stop(m: Message::Quit) {
7 + fn stop(m: crate::Message) {
  |

For more information about this error, try `rustc --explain E0573`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0573](https://doc.rust-lang.org/error_codes/E0573.html), "expected type, found variant `Message::Quit`". A parameter's type must be a type, and `Message::Quit` is a value. The help line names the fix, the variant's enum: `fn stop(m: Message)`, which then accepts any variant. A variant that is not there:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Write(String),
}

fn main() {
    let m = Message::Stop;
    let w = Message::Write;
    println!("{m:?} {:?} {:?}", w(String::from("x")), Message::Quit);
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0599]: no variant, associated function, or constant named `Stop` found for enum `Message` in the current scope
 --> src/main.rs:8:22
  |
2 | enum Message {
  | ------------ variant, associated function, or constant `Stop` not found for this enum
...
8 |     let m = Message::Stop;
  |                      ^^^^ variant, associated function, or constant not found in `Message`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0599](https://doc.rust-lang.org/error_codes/E0599.html), "no variant, associated function, or constant named `Stop` found for enum `Message`". The search covers more than variants, because `Message::` also leads to associated functions and constants, the next section's subject. Note that line 9, `let w = Message::Write;`, is not an error: it is the constructor function from earlier.

## Methods on an enum

`impl` works on enums as it does on structs: methods take `self` in one of its three forms, and associated functions build values.

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Move { x: i32, y: i32 },
    Write(String),
    ChangeColor(i32, i32, i32),
}

impl Message {
    fn describe(&self) -> String {
        match self {
            Message::Quit => String::from("quit"),
            Message::Move { x, y } => format!("move to {x}, {y}"),
            Message::Write(text) => format!("write {text:?}"),
            Message::ChangeColor(r, g, b) => format!("color #{r:02x}{g:02x}{b:02x}"),
        }
    }

    fn is_quit(&self) -> bool {
        matches!(self, Message::Quit)
    }

    fn origin() -> Self {
        Self::Move { x: 0, y: 0 }
    }
}

fn main() {
    let messages = [
        Message::Quit,
        Message::origin(),
        Message::Write(String::from("hello")),
        Message::ChangeColor(255, 160, 0),
    ];
    for m in &messages {
        println!("{:<22} quit? {}", m.describe(), m.is_quit());
    }
}
$ cargo run -q
quit                   quit? true
move to 0, 0           quit? false
write "hello"          quit? false
color #ffa000          quit? false
```

- `describe(&self)` borrows the message and builds a `String`. Inside, `match self` checks which variant `self` holds and runs that arm, and each arm's pattern names the variant's fields so the code can use them: `Message::Move { x, y }` binds `x` and `y`, and `Message::ChangeColor(r, g, b)` binds the three numbers. `match` gets a lesson of its own in this module; here it is the way to reach the data.
- `{r:02x}` prints a number in lowercase hexadecimal, two digits wide with a leading zero, so 255, 160, 0 becomes `ffa000`.
- `is_quit(&self)` uses `matches!(self, Message::Quit)`, a macro that is `true` when the value fits the pattern and `false` otherwise.
- `origin()` takes no `self`, so it is an associated function, called as `Message::origin()`. Inside the `impl`, `Self` stands for `Message`, so `Self::Move { x: 0, y: 0 }` builds a `Move`.
- In `main`, `{:<22}` pads each description to 22 characters so the `quit?` column lines up, and the output shows that only `Quit` answers `true`.

The fields are all read now, inside `describe`, so the program builds without a warning and without `#[allow(dead_code)]`.

## Discriminants

Every enum value records which variant it holds. The Reference calls that record the **discriminant**: "an integer logically associated to it that is used to determine which variant it holds". For an enum whose variants carry no data, the discriminant can be set, and read with `as`:

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone, Copy)]
enum Weekday {
    Monday,
    Tuesday,
    Wednesday,
}

#[derive(Debug, Clone, Copy)]
enum Status {
    Ok = 200,
    Created,
    NotFound = 404,
    Teapot = 418,
}

fn main() {
    for d in [Weekday::Monday, Weekday::Tuesday, Weekday::Wednesday] {
        println!("{d:?} is {}", d as i32);
    }
    for s in [
        Status::Ok,
        Status::Created,
        Status::NotFound,
        Status::Teapot,
    ] {
        println!("{s:?} is {}", s as u16);
    }
}
$ cargo run -q
Monday is 0
Tuesday is 1
Wednesday is 2
Ok is 200
Created is 201
NotFound is 404
Teapot is 418
```

- `Weekday` sets none, so the compiler counts from zero: `Monday` is 0, `Tuesday` 1 and `Wednesday` 2. In the Reference's words, an implicit discriminant is "set to one higher than the discriminant of the previous variant", and the first one is zero.
- `Status` sets `Ok = 200`. `Created` has no `=`, so it is one higher than `Ok`, 201. `NotFound = 404` and `Teapot = 418` are set explicitly.
- `d as i32` and `s as u16` read the discriminant as a number. `as` moves the value it casts, and the same line prints `d` too, so both enums derive `Clone` and `Copy`. Without them the cast moves `d` and the build fails with [E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value".

Casting is only for enums whose variants carry no data:

```console runnable
$ cat src/main.rs
enum Message {
    Quit,
    Write(String),
}

fn main() {
    let w = Message::Write(String::from("hi"));
    println!("{}", w as i32);
    println!("{}", Message::Quit as i32);
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0605]: non-primitive cast: `Message` as `i32`
 --> src/main.rs:8:20
  |
8 |     println!("{}", w as i32);
  |                    ^^^^^^^^ an `as` expression can be used to convert enum types to numeric types only if the enum type is unit-only or field-less
  |
  = note: see https://doc.rust-lang.org/reference/items/enumerations.html#casting for more information

error[E0605]: non-primitive cast: `Message` as `i32`
 --> src/main.rs:9:20
  |
9 |     println!("{}", Message::Quit as i32);
  |                    ^^^^^^^^^^^^^^^^^^^^ an `as` expression can be used to convert enum types to numeric types only if the enum type is unit-only or field-less
  |
  = note: see https://doc.rust-lang.org/reference/items/enumerations.html#casting for more information

For more information about this error, try `rustc --explain E0605`.
error: could not compile `enums` (bin "enums") due to 2 previous errors
```

[E0605](https://doc.rust-lang.org/error_codes/E0605.html), "non-primitive cast: `Message` as `i32`", with the rule in the label: "an `as` expression can be used to convert enum types to numeric types only if the enum type is unit-only or field-less". `Message` has a `Write(String)`, so neither line may cast, not even `Message::Quit as i32`, though `Quit` itself carries nothing. The rule is about the enum, not the value.

Two variants may not share a discriminant, since it is how the program tells them apart:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Status {
    Ok = 200,
    Fine = 200,
}

fn main() {
    println!("{:?} {:?}", Status::Ok, Status::Fine);
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0081]: discriminant value `200` assigned more than once
 --> src/main.rs:2:1
  |
2 | enum Status {
  | ^^^^^^^^^^^
3 |     Ok = 200,
  |          --- `200` assigned here
4 |     Fine = 200,
  |            --- `200` assigned here

For more information about this error, try `rustc --explain E0081`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0081](https://doc.rust-lang.org/error_codes/E0081.html), "discriminant value `200` assigned more than once", pointing at both. A discriminant must also fit its type. `#[repr(u8)]` stores it in a `u8`, which ends at 255:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
#[repr(u8)]
enum Level {
    Low = 254,
    High,
    Higher,
}

fn main() {
    println!("{:?} {:?} {:?}", Level::Low, Level::High, Level::Higher);
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0370]: enum discriminant overflowed
 --> src/main.rs:6:5
  |
6 |     Higher,
  |     ^^^^^^ overflowed on value after 255
  |
  = note: explicitly set `Higher = 0` if that is desired outcome

For more information about this error, try `rustc --explain E0370`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0370](https://doc.rust-lang.org/error_codes/E0370.html), "enum discriminant overflowed": `Low` is 254, `High` counts up to 255, and `Higher` would be 256. The note suggests `Higher = 0` in case wrapping around was meant. Without a `repr`, the Reference says, "the discriminant is interpreted as an `isize` value", although the compiler may store it in fewer bytes.

An enum whose variants carry data may set discriminants too, but only with a `repr` that names the integer type:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit = 0,
    Write(String) = 1,
}

fn main() {
    println!(
        "{:?} {:?}",
        Message::Quit,
        Message::Write(String::from("hi"))
    );
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0732]: `#[repr(inttype)]` must be specified for enums with explicit discriminants and non-unit variants
 --> src/main.rs:2:1
  |
2 | enum Message {
  | ^^^^^^^^^^^^
3 |     Quit = 0,
4 |     Write(String) = 1,
  |                     - explicit discriminant on non-unit variant specified here

For more information about this error, try `rustc --explain E0732`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0732](https://doc.rust-lang.org/error_codes/E0732.html), "`#[repr(inttype)]` must be specified for enums with explicit discriminants and non-unit variants". Such enums are rare outside code that shares memory layouts with C; plain enums with data leave the discriminant to the compiler.

## How big an enum is

A value of an enum holds one variant at a time, so it needs room for the biggest variant, plus a **tag**, the discriminant as stored in memory, to say which variant is there. `std::mem::size_of` measures it:

```console runnable
$ cat src/main.rs
use std::mem::{align_of, discriminant, size_of};

#[allow(dead_code)]
enum Weekday {
    Monday,
    Tuesday,
    Wednesday,
}

#[allow(dead_code)]
#[repr(u16)]
enum Status {
    Ok = 200,
    NotFound = 404,
}

#[allow(dead_code)]
enum Shape {
    Point,
    Circle { r: f32 },
    Rect { w: f32, h: f32 },
}

#[allow(dead_code)]
enum IpAddr {
    V4(u8, u8, u8, u8),
    V6(String),
}

fn main() {
    println!("Weekday {} byte", size_of::<Weekday>());
    println!("Status  {} bytes", size_of::<Status>());
    println!(
        "Shape   {} bytes, aligned to {}",
        size_of::<Shape>(),
        align_of::<Shape>()
    );
    println!("IpAddr  {} bytes", size_of::<IpAddr>());
    println!("String  {} bytes", size_of::<String>());

    let a = Shape::Circle { r: 1.0 };
    let b = Shape::Circle { r: 2.5 };
    let c = Shape::Rect { w: 1.0, h: 2.0 };
    println!(
        "a and b same variant? {}",
        discriminant(&a) == discriminant(&b)
    );
    println!(
        "a and c same variant? {}",
        discriminant(&a) == discriminant(&c)
    );
}
$ cargo run -q
Weekday 1 byte
Status  2 bytes
Shape   12 bytes, aligned to 4
IpAddr  24 bytes
String  24 bytes
a and b same variant? true
a and c same variant? false
```

- `Weekday` is 1 byte: three variants, no data, so a one-byte tag is all there is.
- `Status` is 2 bytes, because `#[repr(u16)]` makes its tag a `u16`. 404 does not fit in a byte anyway.
- `Shape` is 12 bytes, aligned to 4: the biggest variant, `Rect`, carries two `f32` of 4 bytes each, and the tag with its padding takes the first 4 bytes, since the `f32` fields after it must start at a multiple of 4.
- `IpAddr` is 24 bytes, the same as a `String`, though it also needs a tag. The compiler hides the tag in bit patterns that a `String`'s fields can never hold, so it costs no extra bytes. Which patterns, and where, is up to the compiler: the Reference leaves the layout of enums without a `repr` unspecified.

```diagram enum-layout
```

The diagram shows the three `Shape` values. Each is 12 bytes, whichever variant it holds: `Point` uses only its tag, `Circle` fills one `f32` slot, and `Rect` fills both. Every value of a type has that type's size, which is what lets an array of `Shape`, or the `messages` array earlier, hold any mix of variants.

`std::mem::discriminant` answers "do these two values hold the same variant?" without looking at the data: `a` and `b` are both `Circle`, with different radii, so the answer is `true`; `a` and `c` differ, so `false`. Its value is opaque: it can be compared, not printed as a number.

## Check yourself

```quiz
id: variant-kinds
question: "Which variant carries named fields, the way a struct does?"
options:
  - text: "`Move { x: i32, y: i32 }`"
    correct: true
  - text: "`Move(i32, i32)`"
    why: "That is a tuple variant: its two fields are reached by position, not by name."
  - text: "`Move = 2`"
    why: "That is a unit variant with an explicit discriminant. It carries no data."
explain: "A struct variant has braces and field names; a tuple variant has parentheses and types; a unit variant has neither."
```

```quiz
id: variant-type
question: "`fn stop(m: Message::Quit)` fails with E0573. Why?"
options:
  - text: "A variant is a value of the enum, not a type; the parameter's type must be `Message`"
    correct: true
  - text: "Unit variants cannot be passed to functions"
    why: "`stop(Message::Quit)` is fine once the parameter is a `Message`. Any value of the enum can be passed."
  - text: "`Message::Quit` needs `#[derive(Debug)]` first"
    why: "Derives add traits to the enum. They do not turn variants into types."
explain: "The enum is the type. `Message::Quit`, `Message::Write(…)` and the rest are all values of type `Message`."
```

```quiz
id: implicit-discriminant
question: "Given `enum Status { Ok = 200, Created, NotFound = 404 }`, what does `Status::Created as u16` give?"
options:
  - text: "201"
    correct: true
  - text: "1"
    why: "Counting from zero applies when no earlier variant sets a value. `Created` follows `Ok = 200`."
  - text: "It does not compile: every variant needs a value once one has one"
    why: "Variants without `=` are allowed; each is one higher than the variant before it."
explain: "An implicit discriminant is one higher than the previous variant's, and the first is zero."
```

```quiz
id: cast-data
question: "Which of these enums can be cast with `as i32`?"
options:
  - text: "`enum Light { Red, Yellow, Green }`"
    correct: true
  - text: "`enum Message { Quit, Write(String) }`, for `Message::Quit as i32`"
    why: "E0605: `as` works only on enums whose variants carry no data, and `Write` carries a `String`. The rule is about the enum, not the value."
  - text: "Neither: enums cannot be cast to integers"
    why: "Enums with no data in any variant cast to their discriminant, as the `Weekday` and `Status` examples did."
explain: "Casting reads the discriminant, and only unit-only or field-less enums allow it."
```

```quiz
id: enum-size
question: "`size_of::<Shape>()` is 12. How many bytes does a `Shape::Point`, which carries no data, take?"
options:
  - text: "12, like every `Shape`"
    correct: true
  - text: "1, just its tag"
    why: "Every value of a type has the type's size, so any `Shape` can be stored where another one was."
  - text: "4, the tag with its padding"
    why: "The f32 slots are still there, unused. The size belongs to the type, not to the variant."
explain: "An enum needs room for its largest variant plus the tag, and every value of it gets that much."
```

```quiz
id: debug-is-not-a-read
question: "An enum derives `Debug` and its tuple variant's values are printed with `{:?}`, and the build still warns that the fields are never read. Why?"
options:
  - text: "A derived impl is ignored by the dead-code check on purpose, so printing with the derive does not count as reading the fields"
    correct: true
  - text: "The warning is about the variant, not the fields, and a derive cannot silence it"
    correct: false
  - text: "`{:?}` prints the variant name only, so the fields really are unread"
    correct: false
  - text: "The check runs before the derive expands, so it cannot see the reads"
    correct: false
explain: "The warning goes away when a `match` reads the values, which is what a program that uses them does. Until then `#[allow(dead_code)]` on the enum says so deliberately."
```

```command
id: explain-e0081
question: Ask the compiler to explain E0081, the error for two variants with the same discriminant.
accept: [rustc --explain E0081]
pattern: '^rustc --explain E0081$'
placeholder: rustc …
```

## Practice

```task
id: define-the-commands
title: Define the commands
goal: |
  `~/lab/variants/commands` has a `describe` method and a `main` that use an enum `Command` which is not defined yet, so the package does not build. Read how the `match` in `describe` and the array in `main` use each variant, and define `Command` where the comment says, so that the program runs and prints each command's description. Change nothing else.
hints:
  - "Four variants: one carries a number by position, one has a named field, and two carry nothing."
  - "`Command::Push(n)` and `Command::Push(3)` make `Push` a tuple variant with one field, `Push(i64)`. `Command::Jump { to }` makes `Jump` a struct variant, `Jump { to: usize }`."
  - "`Add` and `Print` are unit variants: just their names, followed by commas."
folder: /home/learner/lab/variants/commands
setup: |
  @include shared/enums.sh
checks:
  - name: cargo run prints the five commands
    run: sy-run /home/learner/lab/variants/commands
    expect: |
      push 3
      push 4
      add
      jump to 0
      print
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/commands
    expect: ok
solution: |
  cd /home/learner/lab/variants/commands
  cat > src/main.rs <<'RS'
  enum Command {
      Push(i64),
      Add,
      Print,
      Jump { to: usize },
  }

  impl Command {
      fn describe(&self) -> String {
          match self {
              Command::Push(n) => format!("push {n}"),
              Command::Add => String::from("add"),
              Command::Print => String::from("print"),
              Command::Jump { to } => format!("jump to {to}"),
          }
      }
  }

  fn main() {
      let program = [
          Command::Push(3),
          Command::Push(4),
          Command::Add,
          Command::Jump { to: 0 },
          Command::Print,
      ];
      for c in &program {
          println!("{}", c.describe());
      }
  }
  RS
  cargo build
```

```task
id: status-codes
title: Number the status codes
goal: |
  `~/lab/variants/status` prints each `Status` with `as u16`, and gets 0, 1, 2 and 3. Give the variants explicit discriminants so that it prints the HTTP codes: `Ok` 200, `Created` 201, `NotFound` 404 and `Teapot` 418. Leave `Created` without an `=` of its own and let it follow `Ok`.
hints:
  - "A discriminant goes after the variant's name: `Ok = 200,`."
  - "A variant without `=` is one higher than the variant before it, so `Created` after `Ok = 200` is 201."
  - "`NotFound` and `Teapot` do not follow on from 201, so they need their own values."
folder: /home/learner/lab/variants/status
setup: |
  @include shared/enums.sh
checks:
  - name: cargo run prints the HTTP codes
    run: sy-run /home/learner/lab/variants/status
    expect: |
      Ok 200
      Created 201
      NotFound 404
      Teapot 418
  - name: Created has no discriminant of its own
    run: grep -c 'Created *=' /home/learner/lab/variants/status/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/status
    expect: ok
solution: |
  cd /home/learner/lab/variants/status
  sed -i 's/^    Ok,$/    Ok = 200,/; s/^    NotFound,$/    NotFound = 404,/; s/^    Teapot,$/    Teapot = 418,/' src/main.rs
  cargo build
```

```task
id: light-methods
title: Give the light its methods
goal: |
  `~/lab/variants/light` has a `Light` enum and two free functions, `next` and `seconds`, while `main` calls `Light::start()`, `light.seconds()` and `light.next()`, which do not exist (E0599). Move `next` and `seconds` into an `impl Light` block as methods that borrow `self`, and add an associated function `start` that returns `Light::Red`, so that `main` builds unchanged and only `main` is left outside the `impl`.
hints:
  - "A method's first parameter is `&self`; inside, `match self` replaces `match light`."
  - "`fn start() -> Self { Self::Red }` takes no `self`, so it is called as `Light::start()`."
  - "Delete the two free functions once their bodies are in the `impl`, so that `fn main` is the only `fn` at the start of a line."
folder: /home/learner/lab/variants/light
setup: |
  @include shared/enums.sh
checks:
  - name: cargo run cycles through the lights
    run: sy-run /home/learner/lab/variants/light
    expect: |
      Red for 30s
      Green for 25s
      Yellow for 3s
      Red for 30s
  - name: only main is a free function
    run: grep -c '^fn ' /home/learner/lab/variants/light/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/light
    expect: ok
solution: |
  cd /home/learner/lab/variants/light
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  enum Light {
      Red,
      Yellow,
      Green,
  }

  impl Light {
      fn start() -> Self {
          Self::Red
      }

      fn next(&self) -> Light {
          match self {
              Light::Red => Light::Green,
              Light::Green => Light::Yellow,
              Light::Yellow => Light::Red,
          }
      }

      fn seconds(&self) -> u32 {
          match self {
              Light::Red => 30,
              Light::Yellow => 3,
              Light::Green => 25,
          }
      }
  }

  fn main() {
      let mut light = Light::start();
      for _ in 0..4 {
          println!("{light:?} for {}s", light.seconds());
          light = light.next();
      }
  }
  RS
  cargo build
```
