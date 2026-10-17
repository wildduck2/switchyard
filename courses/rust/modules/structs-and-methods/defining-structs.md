---
id: defining-structs
title: Defining structs
summary: "A struct groups named values into one type of your own. Define one, build instances with every field, read and change fields with a dot, write constructors with the field init shorthand, build one instance from another with struct update syntax and see which fields that moves, and meet tuple structs and unit-like structs. Then measure how the compiler lays the fields out in memory."
minutes: 40
objectives:
  - Define a struct, create instances of it, and read and assign its fields
  - Read E0063, E0560, E0594 and E0609, the errors for a missing field, an unknown field, an assignment through an immutable binding and a named field on a tuple struct
  - Write constructors with the field init shorthand, and say which fields struct update syntax moves, copies or leaves alone
  - Define tuple structs, newtypes and unit-like structs, and measure a struct's size and its fields' offsets
sources:
  - title: The Rust Programming Language, Using Structs to Structure Related Data
    url: https://doc.rust-lang.org/book/ch05-00-structs.html
  - title: The Rust Programming Language, Defining and Instantiating Structs
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html
  - title: The Rust Reference, Struct expressions
    url: https://doc.rust-lang.org/reference/expressions/struct-expr.html
  - title: The Rust Reference, Structs
    url: https://doc.rust-lang.org/reference/items/structs.html
resources:
  - title: Clippy lint redundant_field_names
    url: https://rust-lang.github.io/rust-clippy/master/index.html#redundant_field_names
    kind: reference
    note: "The lint that turns `username: username` into the shorthand `username`."
  - title: std::mem::offset_of
    url: https://doc.rust-lang.org/std/mem/macro.offset_of.html
    kind: reference
    note: The macro that gives a field's byte offset inside its struct, stable since Rust 1.77.0.
---

## Naming the parts

The Book: "A struct, or structure, is a custom data type that lets you package together and name multiple related values that make up a meaningful group." A tuple groups values too, but by position only. In a `(String, String, bool, u64)`, nothing says which `String` is the email address and which is the user name; every reader has to remember the order. The Book: "Unlike with tuples, in a struct you'll name each piece of data so it's clear what the values mean. Adding these names means that structs are more flexible than tuples: You don't have to rely on the order of the data to specify or access the values of an instance."

Make a package for this lesson's programs:

```console runnable
$ cd /home/learner/lab
$ cargo new structs
    Creating binary (application) `structs` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd structs
```

## Defining a struct and making an instance

A struct definition is the keyword `struct`, a name in UpperCamelCase, and its **fields** in braces, each a name, a colon and a type. This is the Book's `User`:

```rust
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}
```

The definition makes a new type and no value. A value of the type, an **instance**, is written as the struct's name and, in braces, `field: value` for each field:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        active: true,
        username: String::from("someusername123"),
        email: String::from("someone@example.com"),
        sign_in_count: 1,
    };
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
warning: unused variable: `user1`
 --> src/main.rs:9:9
  |
9 |     let user1 = User {
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_user1`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: fields `active`, `username`, `email`, and `sign_in_count` are never read
 --> src/main.rs:2:5
  |
1 | struct User {
  |        ---- fields in this struct
2 |     active: bool,
  |     ^^^^^^
3 |     username: String,
  |     ^^^^^^^^
4 |     email: String,
  |     ^^^^^
5 |     sign_in_count: u64,
  |     ^^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `structs` (bin "structs") generated 2 warnings (run `cargo fix --bin "structs" -p structs` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.33s
```

It builds, with two warnings:

- `user1` is never used, the warning from [[common-concepts]] for any unused variable.
- `` fields `active`, `username`, `email`, and `sign_in_count` are never read ``: the `dead_code` lint. Setting a field when the instance is made does not count as using it. A field nothing ever reads is extra weight in every instance, or a sign that some code forgot to look at it.

## Reading and changing fields

`user1.email` reads the `email` field, and `user1.email = …` assigns a new value to it, if `user1` is mutable:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let mut user1 = User {
        active: true,
        username: String::from("someusername123"),
        email: String::from("someone@example.com"),
        sign_in_count: 1,
    };

    user1.email = String::from("anotheremail@example.com");

    println!("{} <{}>", user1.username, user1.email);
    println!(
        "active {}, signed in {} times",
        user1.active, user1.sign_in_count
    );
}
$ cargo run -q
someusername123 <anotheremail@example.com>
active true, signed in 1 times
```

`println!` takes fields like any other expression: `{}` is filled with `user1.username`, then `user1.email`. The assignment drops the old email `String`, as any assignment to a `String` does.

The same program without `mut`:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        active: true,
        username: String::from("someusername123"),
        email: String::from("someone@example.com"),
        sign_in_count: 1,
    };

    user1.email = String::from("anotheremail@example.com");

    println!("{} <{}>", user1.username, user1.email);
    println!(
        "active {}, signed in {} times",
        user1.active, user1.sign_in_count
    );
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0594]: cannot assign to `user1.email`, as `user1` is not declared as mutable
  --> src/main.rs:16:5
   |
16 |     user1.email = String::from("anotheremail@example.com");
   |     ^^^^^^^^^^^ cannot assign
   |
help: consider changing this to be mutable
   |
 9 |     let mut user1 = User {
   |         +++

For more information about this error, try `rustc --explain E0594`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0594](https://doc.rust-lang.org/error_codes/E0594.html): "cannot assign to `user1.email`, as `user1` is not declared as mutable". The Book: "Note that the entire instance must be mutable; Rust doesn't allow us to mark only certain fields as mutable." Mutability belongs to the binding, `let mut user1`, and covers every field. There is no `mut` to write inside a struct definition.

## Every field, once

An instance must give every field a value. Leave one out:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        active: true,
        username: String::from("someusername123"),
        email: String::from("someone@example.com"),
    };

    println!("{} {} {}", user1.active, user1.username, user1.email);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0063]: missing field `sign_in_count` in initializer of `User`
 --> src/main.rs:9:17
  |
9 |     let user1 = User {
  |                 ^^^^ missing `sign_in_count`

For more information about this error, try `rustc --explain E0063`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0063](https://doc.rust-lang.org/error_codes/E0063.html): "missing field `sign_in_count` in initializer of `User`". Rust has no implicit zero or null for a field that was not given. A struct can offer default values, but only through code someone writes or derives for it, and only when it is asked for.

Misspell a field:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        active: true,
        user_name: String::from("someusername123"),
        email: String::from("someone@example.com"),
    };

    println!("{} {} {}", user1.active, user1.email, user1.sign_in_count);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0560]: struct `User` has no field named `user_name`
  --> src/main.rs:11:9
   |
11 |         user_name: String::from("someusername123"),
   |         ^^^^^^^^^ unknown field
   |
help: a field with a similar name exists
   |
11 -         user_name: String::from("someusername123"),
11 +         username: String::from("someusername123"),
   |

For more information about this error, try `rustc --explain E0560`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0560](https://doc.rust-lang.org/error_codes/E0560.html): "struct `User` has no field named `user_name`", with a suggestion of the field it was probably meant to be. This program also leaves out `sign_in_count`, and this run does not mention it: the unknown field is the only error reported. Fix the names and build again to see what else is missing.

The order of the fields in an instance does not matter. The definition lists `active` first; the struct update programs below give `email` first and `active` third, and build the same `User`.

## The field init shorthand

A function that makes an instance from its parameters, the Book's `build_user`, would write `username: username` and `email: email`: the parameter has the field's name. When a variable has the same name as a field, write the name once. The Book calls this the **field init shorthand**:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn build_user(email: String, username: String) -> User {
    User {
        active: true,
        username,
        email,
        sign_in_count: 1,
    }
}

fn main() {
    let user1 = build_user(String::from("ada@example.com"), String::from("ada"));
    println!(
        "{} <{}>, active {}, {} sign-ins",
        user1.username, user1.email, user1.active, user1.sign_in_count
    );
}
$ cargo run -q
ada <ada@example.com>, active true, 1 sign-ins
```

`username,` means `username: username,`: the field `username` takes the value of the variable `username`. The last expression of `build_user` is the struct expression, so the function returns the new instance, and the two `String`s move into it.

The long form compiles too, and Clippy flags it:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn build_user(email: String, username: String) -> User {
    User {
        active: true,
        username: username,
        email: email,
        sign_in_count: 1,
    }
}

fn main() {
    let user1 = build_user(String::from("ada@example.com"), String::from("ada"));
    println!(
        "{} <{}>, active {}, {} sign-ins",
        user1.username, user1.email, user1.active, user1.sign_in_count
    );
}
$ cargo clippy -q
warning: redundant field names in struct initialization
  --> src/main.rs:11:9
   |
11 |         username: username,
   |         ^^^^^^^^^^^^^^^^^^ help: replace it with: `username`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#redundant_field_names
   = note: `#[warn(clippy::redundant_field_names)]` on by default

warning: redundant field names in struct initialization
  --> src/main.rs:12:9
   |
12 |         email: email,
   |         ^^^^^^^^^^^^ help: replace it with: `email`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#redundant_field_names
```

`redundant_field_names` is on by default and suggests the shorthand for each field. It applies to any variable, not only parameters: `let email = …; User { email, … }` works the same way.

## Struct update syntax

The Book: "It's often useful to create a new instance of a struct that includes most of the values from another instance of the same type, but changes some of them. You can do this using struct update syntax." After the fields you give, `..user1` "specifies that the remaining fields not explicitly set should have the same value as the fields in the given instance":

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        email: String::from("someone@example.com"),
        username: String::from("someusername123"),
        active: true,
        sign_in_count: 1,
    };

    let user2 = User {
        email: String::from("another@example.com"),
        ..user1
    };

    println!(
        "user2: {} <{}> {} {}",
        user2.username, user2.email, user2.active, user2.sign_in_count
    );
    println!(
        "user1: <{}> {} {}",
        user1.email, user1.active, user1.sign_in_count
    );
}
$ cargo run -q
user2: someusername123 <another@example.com> true 1
user1: <someone@example.com> true 1
```

`user2` has its own `email` and takes `username`, `active` and `sign_in_count` from `user1`. What "take" means depends on the field's type. The Reference: "The entire expression uses the given values for the fields that were specified and moves or copies the remaining fields from the base expression." `active` is a `bool` and `sign_in_count` a `u64`, both `Copy`, so they are copied, and `user1` keeps them. `username` is a `String`, which is not `Copy`, so it moves. The program prints `user1.email`, `user1.active` and `user1.sign_in_count`, and not `user1.username`. Print that too:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        email: String::from("someone@example.com"),
        username: String::from("someusername123"),
        active: true,
        sign_in_count: 1,
    };

    let user2 = User {
        email: String::from("another@example.com"),
        ..user1
    };

    println!("user2: {} <{}>", user2.username, user2.email);
    println!("user1: {} <{}>", user1.username, user1.email);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0382]: borrow of moved value: `user1.username`
  --> src/main.rs:22:32
   |
16 |       let user2 = User {
   |  _________________-
17 | |         email: String::from("another@example.com"),
18 | |         ..user1
19 | |     };
   | |_____- value moved here
...
22 |       println!("user1: {} <{}>", user1.username, user1.email);
   |                                  ^^^^^^^^^^^^^^ value borrowed here after move
   |
   = note: move occurs because `user1.username` has type `String`, which does not implement the `Copy` trait

For more information about this error, try `rustc --explain E0382`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html) names the field: "borrow of moved value: `user1.username`", "value moved here" pointing at the whole struct expression. The Book: "Note that the struct update syntax uses `=` like an assignment; this is because it moves the data". `user1` is now **partially moved**: the fields that did not move can still be used, the one that moved cannot.

Give `user2` its own `username` as well, and the update takes only `Copy` fields. `user1` stays whole:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        email: String::from("someone@example.com"),
        username: String::from("someusername123"),
        active: true,
        sign_in_count: 1,
    };

    let user2 = User {
        email: String::from("another@example.com"),
        username: String::from("another"),
        ..user1
    };

    println!(
        "user2: {} <{}> {} {}",
        user2.username, user2.email, user2.active, user2.sign_in_count
    );
    println!(
        "user1: {} <{}> {} {}",
        user1.username, user1.email, user1.active, user1.sign_in_count
    );
}
$ cargo run -q
user2: another <another@example.com> true 1
user1: someusername123 <someone@example.com> true 1
```

For the two programs above:

| Field of `user2` | First program | Second program |
| --- | --- | --- |
| `email` | the new `String`; `user1.email` is untouched | the new `String`; `user1.email` is untouched |
| `username` | moved out of `user1` | the new `String`; `user1.username` is untouched |
| `active` | copied from `user1` | copied from `user1` |
| `sign_in_count` | copied from `user1` | copied from `user1` |

`..user1` comes last. The Book: "The `..user1` must come last to specify that any remaining fields should get their values from the corresponding fields in `user1`, but we can choose to specify values for as many fields as we want in any order". Put it first:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        email: String::from("someone@example.com"),
        username: String::from("someusername123"),
        active: true,
        sign_in_count: 1,
    };

    let user2 = User {
        ..user1,
        email: String::from("another@example.com"),
    };

    println!("{} {}", user2.username, user2.email);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error: cannot use a comma after the base struct
  --> src/main.rs:17:9
   |
17 |         ..user1,
   |         ^^^^^^^
   |
   = note: the base struct must always be the last field
help: remove this comma
   |
17 -         ..user1,
17 +         ..user1
   |

error: could not compile `structs` (bin "structs") due to 1 previous error
```

This is a syntax error, so it has no error code: "cannot use a comma after the base struct", and "the base struct must always be the last field". The Reference adds a rule on its type: "The expression following `..` (the base) must have the same struct type as the new struct type being formed." The base does not have to be a variable. Any expression of that type works, such as a function call that returns a `User`.

## Moving one field out

A field can be moved out on its own, with `let`:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn takes(user: User) -> u64 {
    user.sign_in_count
}

fn main() {
    let user1 = User {
        active: true,
        username: String::from("someusername123"),
        email: String::from("someone@example.com"),
        sign_in_count: 1,
    };
    let name = user1.username;
    println!("{name}, {}, {}", user1.email, user1.active);
    println!("{}", takes(user1));
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0382]: use of partially moved value: `user1`
  --> src/main.rs:21:26
   |
19 |     let name = user1.username;
   |                -------------- value partially moved here
20 |     println!("{name}, {}, {}", user1.email, user1.active);
21 |     println!("{}", takes(user1));
   |                          ^^^^^ value used here after partial move
   |
   = note: partial move occurs because `user1.username` has type `String`, which does not implement the `Copy` trait

For more information about this error, try `rustc --explain E0382`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

`let name = user1.username;` moves the `String` out of `user1` into `name`. Line 20 still compiles: `user1.email` and `user1.active` were not moved. Line 21 fails with E0382, "use of partially moved value: `user1`": passing `user1` to `takes` moves the whole struct, and one of its fields is gone. As in [[ownership]], borrow the field, `let name = &user1.username;`, or clone it, `user1.username.clone()`, to keep `user1` whole.

## Tuple structs

The Book: "Rust also supports structs that look similar to tuples, called tuple structs. Tuple structs have the added meaning the struct name provides but don't have names associated with their fields; rather, they just have the types of the fields."

```console runnable
$ cat src/main.rs
struct Color(i32, i32, i32);
struct Point(i32, i32, i32);

fn main() {
    let black = Color(0, 0, 0);
    let origin = Point(0, 0, 0);

    println!("black is {} {} {}", black.0, black.1, black.2);

    let Point(x, y, z) = origin;
    println!("origin is at {x}, {y}, {z}");
}
$ cargo run -q
black is 0 0 0
origin is at 0, 0, 0
```

The fields are read by position, `.0`, `.1` and `.2`, as in a tuple. A pattern takes them apart, and it has to name the struct: `let Point(x, y, z) = origin;`. The Book: "Unlike tuples, tuple structs require you to name the type of the struct when you destructure them."

`Color` and `Point` hold the same three `i32`s, and they are still two types:

```console runnable
$ cat src/main.rs
struct Color(i32, i32, i32);
struct Point(i32, i32, i32);

fn brightness(c: Color) -> i32 {
    (c.0 + c.1 + c.2) / 3
}

fn main() {
    let origin = Point(0, 0, 0);
    println!("{}", brightness(origin));
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0308]: mismatched types
  --> src/main.rs:10:31
   |
10 |     println!("{}", brightness(origin));
   |                    ---------- ^^^^^^ expected `Color`, found `Point`
   |                    |
   |                    arguments to this function are incorrect
   |
note: function defined here
  --> src/main.rs:4:4
   |
 4 | fn brightness(c: Color) -> i32 {
   |    ^^^^^^^^^^ --------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html): "expected `Color`, found `Point`". This is what tuple structs are for. A tuple struct with one field that wraps another type is called a **newtype**: `struct Meters(f64);` is an `f64` the compiler will not mix up with a plain `f64`, or with feet. A newtype costs nothing at run time:

```console runnable
$ cat src/main.rs
struct Meters(f64);
struct Color(u8, u8, u8);

fn main() {
    let height = Meters(8848.86);
    let red = Color(255, 0, 0);

    let Meters(m) = height;
    let Color(r, g, b) = red;
    println!("{m} m, a Meters is {} bytes", size_of::<Meters>());
    println!("{r} {g} {b}, a Color is {} bytes", size_of::<Color>());
}
$ cargo run -q
8848.86 m, a Meters is 8 bytes
255 0 0, a Color is 3 bytes
```

A `Meters` is 8 bytes, the size of the `f64` inside it, and a `Color` of three `u8`s is 3 bytes. The name exists only for the compiler.

A tuple struct has no field names to use:

```console runnable
$ cat src/main.rs
struct Point(i32, i32, i32);

fn main() {
    let p = Point(1, 2, 3);
    println!("{}", p.x);
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0609]: no field `x` on type `Point`
 --> src/main.rs:5:22
  |
5 |     println!("{}", p.x);
  |                      ^ unknown field
  |
help: a field with a similar name exists
  |
5 -     println!("{}", p.x);
5 +     println!("{}", p.0);
  |

For more information about this error, try `rustc --explain E0609`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0609](https://doc.rust-lang.org/error_codes/E0609.html): "no field `x` on type `Point`", and the compiler suggests `p.0`.

## Unit-like structs

A struct can have no fields at all:

```console runnable
$ cat src/main.rs
struct AlwaysEqual;

fn main() {
    let subject = AlwaysEqual;
    let _same = subject;
    println!("AlwaysEqual is {} bytes", size_of::<AlwaysEqual>());
}
$ cargo run -q
AlwaysEqual is 0 bytes
```

The Book calls these **unit-like structs**, "because they behave similarly to `()`, the unit type". `AlwaysEqual` is 0 bytes: there is nothing to store. The bare name is a value of the type. The Reference explains why: `struct Cookie;` is the same as `struct Cookie {}` together with a constant named `Cookie` that holds `Cookie {}`. The Book: "Unit-like structs can be useful when you need to implement a trait on some type but don't have any data that you want to store in the type itself." Traits are in [[generics-and-traits]].

## How the fields sit in memory

An instance is one block of memory, its fields side by side. `size_of` gives the block's size, `align_of` the address multiple it must start at, and `std::mem::offset_of!(Type, field)` where a field begins inside it:

```console runnable
$ cat src/main.rs
use std::mem::offset_of;

struct User {
    active: bool,
    username: String,
    email: String,
    sign_in_count: u64,
}

fn main() {
    println!(
        "User: {} bytes, aligned to {}",
        size_of::<User>(),
        align_of::<User>()
    );
    println!(
        "active        at {:2}, {} byte",
        offset_of!(User, active),
        size_of::<bool>()
    );
    println!(
        "username      at {:2}, {} bytes",
        offset_of!(User, username),
        size_of::<String>()
    );
    println!(
        "email         at {:2}, {} bytes",
        offset_of!(User, email),
        size_of::<String>()
    );
    println!(
        "sign_in_count at {:2}, {} bytes",
        offset_of!(User, sign_in_count),
        size_of::<u64>()
    );
}
$ cargo run -q
User: 64 bytes, aligned to 8
active        at 56, 1 byte
username      at  0, 24 bytes
email         at 24, 24 bytes
sign_in_count at 48, 8 bytes
```

The fields add up to 57 bytes: two `String`s of 24 bytes each (a pointer, a length and a capacity, as in [[ownership]]), a `u64` of 8 and a `bool` of 1. The struct is 64. It is aligned to 8, the largest alignment of its fields, and its size is a multiple of that, so that in an array of `User`s every `User`, and every pointer and `u64` in it, starts on a multiple of 8. The last 7 bytes are **padding**, there only to keep that alignment.

```diagram struct-layout
The `User` in memory, as the program above measured it. The compiler put `active`, declared first, at offset 56; the two `String`s' pointers lead to their bytes on the heap.
```

The order is not the one in the definition: `active` comes first in the source and sits at 56. The Reference: "The precise memory layout of a struct is not specified. One can specify a particular layout using the `repr` attribute." By default, the compiler is free to reorder fields, and it does so to waste less space on padding. `#[repr(C)]` asks for C's rules: fields in declaration order, each padded to its alignment:

```console runnable
$ cat src/main.rs
use std::mem::offset_of;

struct Packet {
    tag: u8,
    id: u64,
    flag: u8,
}

#[repr(C)]
struct PacketC {
    tag: u8,
    id: u64,
    flag: u8,
}

fn main() {
    println!(
        "Packet:  {} bytes, tag at {}, id at {}, flag at {}",
        size_of::<Packet>(),
        offset_of!(Packet, tag),
        offset_of!(Packet, id),
        offset_of!(Packet, flag)
    );
    println!(
        "PacketC: {} bytes, tag at {}, id at {}, flag at {}",
        size_of::<PacketC>(),
        offset_of!(PacketC, tag),
        offset_of!(PacketC, id),
        offset_of!(PacketC, flag)
    );
}
$ cargo run -q
Packet:  16 bytes, tag at 8, id at 0, flag at 9
PacketC: 24 bytes, tag at 0, id at 8, flag at 16
fmt-ok
```

`Packet` puts the `u64` first and packs both `u8`s after it: 10 bytes, padded to 16. `PacketC` keeps the declared order, so 7 bytes of padding follow `tag` to bring `id` to offset 8, and 7 more follow `flag`: 24 bytes. A program should not depend on the default order, since it is not specified and can change between compiler versions; `repr(C)` matters when a struct is shared with C code, in [[ffi]], and layout gets its own module, [[types-and-layout]].

## Fields that are references

Every field so far owns its data: `User` holds `String`s, not `&str`s. The Book chose that "because we want each instance of this struct to own all of its data and for that data to be valid for as long as the entire struct is valid." Try string slices:

```console runnable
$ cat src/main.rs
struct User {
    active: bool,
    username: &str,
    email: &str,
    sign_in_count: u64,
}

fn main() {
    let user1 = User {
        active: true,
        username: "someusername123",
        email: "someone@example.com",
        sign_in_count: 1,
    };
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0106]: missing lifetime specifier
 --> src/main.rs:3:15
  |
3 |     username: &str,
  |               ^ expected named lifetime parameter
  |
help: consider introducing a named lifetime parameter
  |
1 ~ struct User<'a> {
2 |     active: bool,
3 ~     username: &'a str,
  |

error[E0106]: missing lifetime specifier
 --> src/main.rs:4:12
  |
4 |     email: &str,
  |            ^ expected named lifetime parameter
  |
help: consider introducing a named lifetime parameter
  |
1 ~ struct User<'a> {
2 |     active: bool,
3 |     username: &str,
4 ~     email: &'a str,
  |

For more information about this error, try `rustc --explain E0106`.
error: could not compile `structs` (bin "structs") due to 2 previous errors
```

[E0106](https://doc.rust-lang.org/error_codes/E0106.html), once for each reference field: "missing lifetime specifier". The Book: "It's also possible for structs to store references to data owned by something else, but to do so requires the use of lifetimes". "Lifetimes ensure that the data referenced by a struct is valid for as long as the struct is." The `<'a>` the compiler suggests is a lifetime parameter, and [[lifetimes]] explains it. Until then, give structs owned fields.

## Check yourself

```quiz
id: update-moves
question: "`user1` is the Book's `User`, with `username` and `email` of type `String`. After `let user2 = User { email: String::from(\"b@example.com\"), ..user1 };`, which of `user1`'s fields can still be used?"
options:
  - text: "`email`, `active` and `sign_in_count`"
    correct: true
  - text: "None: `user1` was moved into `user2`"
    why: "Only the fields that `..user1` takes are moved or copied. `email` was given, so `user1.email` was not touched."
  - text: "All four: `..user1` copies the fields"
    why: "It copies `Copy` fields and moves the others. `username` is a `String`, so it moved, and reading it is E0382."
explain: "Struct update syntax moves or copies each field it takes, one by one. `user1` is partially moved: its other fields still work, but `user1` as a whole cannot be used."
```

```quiz
id: mutable-field
question: "How do you let a program change a `User`'s `email` but not its other fields?"
options:
  - text: "You cannot: mutability belongs to the binding, `let mut user1`, and covers every field"
    correct: true
  - text: "Write `mut email: String` in the struct definition"
    why: "That is not valid syntax. The Book: \"Rust doesn't allow us to mark only certain fields as mutable.\""
  - text: "Make the field `pub`"
    why: "`pub` says who may see a field, not whether it can change. An assignment through an immutable binding is E0594 either way."
explain: "A whole instance is mutable or not. Keeping some fields fixed is done another way: private fields that only the struct's own functions can change."
```

```quiz
id: newtype
question: "With `struct Celsius(f64);` and `struct Fahrenheit(f64);`, what happens when a `Celsius` is passed to `fn show(t: Fahrenheit)`?"
options:
  - text: "E0308: they are two different types"
    correct: true
  - text: "It compiles: both hold one `f64`"
    why: "Each struct is its own type, whatever its fields are. `Color` and `Point` both hold three `i32`s and still do not mix."
  - text: "It compiles, and the value is converted"
    why: "Rust never converts between your types by itself. A conversion is a function someone writes."
explain: "That is the point of a newtype: the compiler keeps the units apart, and at run time a `Celsius` is just its `f64`."
```

```quiz
id: shorthand
question: "Inside `fn build_user(email: String, username: String) -> User`, which expression means the same as `User { email: email, username: username, active: true, sign_in_count: 1 }`?"
options:
  - text: "`User { email, username, active: true, sign_in_count: 1 }`"
    correct: true
  - text: "`User { email, username, true, 1 }`"
    why: "The shorthand needs a variable with the field's name. `true` and `1` have no names, so those fields need `active:` and `sign_in_count:`."
  - text: "`User(email, username, true, 1)`"
    why: "That is how a tuple struct is built. `User` has named fields, so it is built with braces."
explain: "`email,` is short for `email: email,`. Clippy's `redundant_field_names` suggests it wherever the long form appears."
```

```quiz
id: padding
question: "`User`'s fields take 57 bytes, and `size_of::<User>()` is 64. Why?"
options:
  - text: "A struct's size is a multiple of its alignment, 8 here, so 7 bytes of padding follow the last field"
    correct: true
  - text: "The `bool` is stored in 8 bytes"
    why: "`offset_of!` puts `active` at 56 and `size_of::<bool>()` is 1. Bytes 57 to 63 belong to no field."
  - text: "The field names are stored in the instance"
    why: "Field names exist only in the source and the compiler. An instance holds the values alone."
explain: "Padding keeps every `User` in an array, and every pointer and `u64` inside it, on an 8-byte boundary. The compiler reorders fields by default to keep padding small; `#[repr(C)]` keeps the declared order."
```

```quiz
id: reference-fields-need-a-lifetime
question: "A struct's fields are changed from `String` to `&str`. What does the compiler say?"
options:
  - text: "E0106, missing lifetime specifier, once per reference field, with a suggestion to introduce `<'a>` on the struct"
    correct: true
  - text: "Nothing: a `&str` field borrows from wherever the value came from"
    correct: false
  - text: "E0382, because the struct would move out of the string it borrows"
    correct: false
  - text: "A warning that owned fields are preferred"
    correct: false
explain: "A struct may hold references, and saying so means naming a lifetime: the data has to be valid for as long as the struct is. Until lifetimes are introduced, give structs owned fields."
```

```command
id: new-package
question: Make a new binary package named `structs` in the current folder.
accept: [cargo new structs]
pattern: '^cargo new structs$'
placeholder: cargo …
```

## Practice

```task
id: shorthand-and-update
title: Shorthand and update
goal: |
  `~/lab/records/account` opens an account and closes it. Clippy flags `open_account`, and `close` writes out every field to change one. Use the field init shorthand in `open_account` and struct update syntax in `close`, so the program prints the same two lines with Clippy clean.
hints:
  - "`owner: owner,` can be written `owner,` when a variable has the field's name."
  - "`close` changes only `open`. Give that field, then end the expression with `..account` for the rest."
folder: /home/learner/lab/records/account
setup: |
  @include shared/structs.sh
checks:
  - name: cargo run prints the account, open and then closed
    run: sy-run /home/learner/lab/records/account
    expect: |
      ada <ada@example.com>: 0, open true
      ada <ada@example.com>: 0, open false
  - name: close uses struct update syntax
    run: grep -c -F '..account' /home/learner/lab/records/account/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/account
    expect: ok
solution: |
  cd /home/learner/lab/records/account
  cat > src/main.rs <<'RS'
  struct Account {
      owner: String,
      email: String,
      balance: i64,
      open: bool,
  }

  fn open_account(owner: String, email: String) -> Account {
      Account {
          owner,
          email,
          balance: 0,
          open: true,
      }
  }

  fn close(account: Account) -> Account {
      Account {
          open: false,
          ..account
      }
  }

  fn main() {
      let a = open_account(String::from("ada"), String::from("ada@example.com"));
      println!("{} <{}>: {}, open {}", a.owner, a.email, a.balance, a.open);
      let a = close(a);
      println!("{} <{}>: {}, open {}", a.owner, a.email, a.balance, a.open);
  }
  RS
  cargo clippy
  cargo run
```

```task
id: update-without-moving
title: Update without moving
goal: |
  `~/lab/records/profile` builds `second` from `first` with `..first`, and fails with E0382: the update moved `first`'s strings. Give `second` its own name, `Grace`, and city, `Arlington`, and keep `..first` for the rest, so the program prints both profiles. Do not clone.
hints:
  - "Which of `first`'s fields does `..first` take? Each `String` among them moves out of `first`."
  - "Give `second` a `name` and a `city` of its own, and `..first` takes only `verified`, a `bool`, which is copied."
folder: /home/learner/lab/records/profile
setup: |
  @include shared/structs.sh
checks:
  - name: cargo run prints both profiles
    run: sy-run /home/learner/lab/records/profile
    expect: |
      Ada from London, 36, true
      Grace from Arlington, 41, true
  - name: second is still built with ..first
    run: grep -c -F '..first' /home/learner/lab/records/profile/src/main.rs
    match: '^[1-9]'
  - name: nothing is cloned
    run: grep -c -F '.clone()' /home/learner/lab/records/profile/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/records/profile
  sed -i 's/let second = Profile { age: 41, ..first };/let second = Profile {\n        name: String::from("Grace"),\n        city: String::from("Arlington"),\n        age: 41,\n        ..first\n    };/' src/main.rs
  cargo run
```

```task
id: meters-to-feet
title: Meters to feet
goal: |
  `~/lab/records/units` has two newtypes, `Meters` and `Feet`, and `to_feet` is still `todo!()`. Write it: one meter is 3.28084 feet. The program should print `100 m = 328.1 ft`, `1 m = 3.3 ft` and `8848.86 m = 29031.7 ft`, with Clippy clean.
hints:
  - "`m.0` is the `f64` inside a `Meters`."
  - "`Feet(…)` wraps an `f64` back up as the return value."
folder: /home/learner/lab/records/units
setup: |
  @include shared/structs.sh
checks:
  - name: cargo run prints the three conversions
    run: sy-run /home/learner/lab/records/units
    expect: |
      100 m = 328.1 ft
      1 m = 3.3 ft
      8848.86 m = 29031.7 ft
  - name: to_feet still takes Meters and returns Feet
    run: "grep -c -F 'fn to_feet(m: Meters) -> Feet' /home/learner/lab/records/units/src/main.rs"
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/units
    expect: ok
solution: |
  cd /home/learner/lab/records/units
  sed -i 's/    todo!()/    Feet(m.0 * 3.28084)/' src/main.rs
  cargo run
```
