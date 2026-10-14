---
id: conversion-traits
title: "Conversion traits"
summary: "The standard library has a trait for each kind of conversion. `From` converts a value into another type and can't fail, and `Into` comes with it through a blanket impl. `TryFrom` converts when it can and returns an error when it can't, such as 300 into a `u8`. `AsRef` and `AsMut` lend a value out as a reference to another type, `Borrow` does so with stricter rules, and `ToOwned` makes an owned copy of borrowed data. This lesson implements `From` and `TryFrom` for types of its own, and uses the traits as bounds that let a function take its argument in several forms."
minutes: 50
objectives:
  - Implement `From` for your own types, and use the `Into` that std's blanket impl derives from it, with a type annotation where the target isn't known
  - Take parameters as `impl Into<String>` or `impl AsRef<str>`, so callers can pass several types
  - Implement `TryFrom` with its `Error` type for a conversion that can fail, and use it with `?` and `try_into`
  - Tell `AsRef`, `AsMut`, `Borrow` and `ToOwned` apart, and read E0277 for `AsRef<T>` on a `T`
  - Read E0283 for an `into` with no target, and E0308 for a `clone` that copies a reference instead of the data
sources:
  - title: The standard library, std::convert
    url: https://doc.rust-lang.org/std/convert/index.html
  - title: The standard library, From
    url: https://doc.rust-lang.org/std/convert/trait.From.html
  - title: The standard library, Into
    url: https://doc.rust-lang.org/std/convert/trait.Into.html
  - title: The standard library, TryFrom
    url: https://doc.rust-lang.org/std/convert/trait.TryFrom.html
  - title: The standard library, AsRef
    url: https://doc.rust-lang.org/std/convert/trait.AsRef.html
  - title: The standard library, AsMut
    url: https://doc.rust-lang.org/std/convert/trait.AsMut.html
  - title: The standard library, Borrow
    url: https://doc.rust-lang.org/std/borrow/trait.Borrow.html
  - title: The standard library, ToOwned
    url: https://doc.rust-lang.org/std/borrow/trait.ToOwned.html
resources:
  - title: Rust By Example, From and Into
    url: https://doc.rust-lang.org/rust-by-example/conversion/from_into.html
    kind: guide
    note: "`From<i32>` for a `Number` struct, and the `into` that comes with it."
  - title: Rust By Example, TryFrom and TryInto
    url: https://doc.rust-lang.org/rust-by-example/conversion/try_from_try_into.html
    kind: guide
    note: "`TryFrom<i32>` for an `EvenNumber`, with `type Error = ()`, called both ways."
  - title: The Rust API Guidelines, Interoperability
    url: https://rust-lang.github.io/api-guidelines/interoperability.html
    kind: guide
    note: "C-CONV-TRAITS: which conversion traits a library's types should implement, and which never to implement by hand."
---

## From and Into

The standard library's `std::convert` module has a trait for each kind of conversion. Its first rule: "Implement the From trait for consuming value-to-value conversions that cannot fail. This automatically provides an implementation of Into". A package, `temperatures`, converts degrees Celsius into Fahrenheit:

```console runnable
$ cargo new temperatures
    Creating binary (application) `temperatures` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug)]
struct Celsius(f64);

#[derive(Debug)]
struct Fahrenheit(f64);

impl From<Celsius> for Fahrenheit {
    fn from(c: Celsius) -> Fahrenheit {
        Fahrenheit(c.0 * 9.0 / 5.0 + 32.0)
    }
}

fn main() {
    let boiling = Fahrenheit::from(Celsius(100.0));
    println!("{boiling:?}");
    let body: Fahrenheit = Celsius(37.0).into();
    println!("{body:?}");
}
$ cargo run -q
warning: field `0` is never read
 --> src/main.rs:5:19
  |
5 | struct Fahrenheit(f64);
  |        ---------- ^^^
  |        |
  |        field in this struct
  |
  = help: consider removing this field
  = note: `Fahrenheit` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Fahrenheit(212.0)
Fahrenheit(98.6)
```

- `impl From<Celsius> for Fahrenheit` converts a `Celsius` into a `Fahrenheit`. `From` has one method, `from`, which takes the value it converts, `c`, and returns the new one: the degrees times 9, divided by 5, plus 32.
- `Fahrenheit::from(Celsius(100.0))` calls it. `from` takes `c` by value, so the `Celsius` is moved into the conversion: "consuming", in the module's words.
- `Celsius(37.0).into()` is the same conversion, called on the value being converted, and `let body: Fahrenheit` names the type it converts into. `Celsius` has no `into` written for it; the next section shows where it comes from.
- The warning says that `Fahrenheit`'s field, `0`, is never read: only the derived `Debug` reads it, and the dead-code check ignores derived impls, as in lesson 1.
- Water boils at 212 °F, and 37 °C is 98.6 °F.

The `From` docs: "One should always prefer implementing From over Into because implementing From automatically provides one with an implementation of Into thanks to the blanket implementation in the standard library."

## Into comes free

The blanket impl is in `core`, the part of the standard library that `std` is built on. Its source:

```console runnable
$ grep -n -A16 '^// From implies Into' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/convert/mod.rs"
767:// From implies Into
768-#[stable(feature = "rust1", since = "1.0.0")]
769-#[rustc_const_unstable(feature = "const_convert", issue = "143773")]
770-const impl<T, U> Into<U> for T
771-where
772-    U: [const] From<T>,
773-{
774-    /// Calls `U::from(self)`.
775-    ///
776-    /// That is, this conversion is whatever the implementation of
777-    /// <code>[From]&lt;T&gt; for U</code> chooses to do.
778-    #[inline]
779-    #[track_caller]
780-    fn into(self) -> U {
781-        U::from(self)
782-    }
783-}
$ grep -n -A9 '^// From (and thus Into) is reflexive' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/convert/mod.rs"
785:// From (and thus Into) is reflexive
786-#[stable(feature = "rust1", since = "1.0.0")]
787-#[rustc_const_unstable(feature = "const_convert", issue = "143773")]
788-const impl<T> From<T> for T {
789-    /// Returns the argument unchanged.
790-    #[inline(always)]
791-    fn from(t: T) -> T {
792-        t
793-    }
794-}
```

- `const impl<T, U> Into<U> for T` gives `Into<U>` to every type `T`, `where U: [const] From<T>`: whenever `U` can be made from a `T`. The body calls `U::from(self)`, so `into` is `from`, called the other way round.
- The doc comment's `<code>[From]&lt;T&gt; for U</code>` is HTML, which rustdoc shows as `From<T> for U`: `into` does whatever that impl's `from` does.
- `#[inline]` and `#[track_caller]` are for the compiler: it may copy the body into the caller, and a panic inside `from` is reported at the caller's line.
- `const` and `[const]` let the impl run in constant expressions too, at compile time. `#[rustc_const_unstable(feature = "const_convert", …)]` says that part isn't stable yet, so a stable program can't call `into` in a constant. Everywhere else it's an ordinary impl, stable since Rust 1.0, as `#[stable(feature = "rust1", since = "1.0.0")]` records.
- The second impl is `From<T> for T`: every type converts from itself, and `from` returns its argument unchanged. The comment calls `From` reflexive. With the first impl, every type also has `Into` itself.

`?` in Module 8 used the same trait. It converts an error into the function's error type with `From`, which is why `impl From<io::Error> for CountError` let `?` work on an `io::Error`.

## into needs a target

`from` names its target in the call, `Fahrenheit::from`. `into` takes it from the context, and without one:

```console runnable
$ grep -n 'let body' src/main.rs
16:    let body = Celsius(37.0).into();
$ cargo build -q
error[E0283]: type annotations needed
  --> src/main.rs:16:9
   |
16 |     let body = Celsius(37.0).into();
   |         ^^^^                 ---- type must be known at this point
   |
   = note: the type must implement `From<Celsius>`
   = note: required for `Celsius` to implement `Into<_>`
help: consider giving `body` an explicit type, where the type for type parameter `T` is specified
   |
16 |     let body: /* Type */ = Celsius(37.0).into();
   |             ++++++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `temperatures` (bin "temperatures") due to 1 previous error
```

- [E0283](https://doc.rust-lang.org/error_codes/E0283.html): "type annotations needed". The `: Fahrenheit` is gone from `let body`, and nothing else says what `into` should return. The error's explanation: "type inference did not result in one unique possible type, and extra information is required."
- The notes give the reason. `into` needs `Celsius` to implement `Into<_>`, with `_` for the type the compiler can't work out, and "the type must implement `From<Celsius>`": more than one type does. `Celsius` converts into `Fahrenheit`, and into `Celsius` itself through the reflexive impl.
- The help shows where the annotation goes, with `/* Type */` in place of the type: `let body: /* Type */`.

A `From` impl converts one way. `Fahrenheit` into `Celsius` has no impl:

```console runnable
$ grep -n 'let body' src/main.rs
16:    let body: Celsius = Fahrenheit(98.6).into();
$ cargo build -q
error[E0277]: the trait bound `Celsius: From<Fahrenheit>` is not satisfied
  --> src/main.rs:16:42
   |
16 |     let body: Celsius = Fahrenheit(98.6).into();
   |                                          ^^^^ unsatisfied trait bound
   |
help: the trait `From<Fahrenheit>` is not implemented for `Celsius`
  --> src/main.rs:2:1
   |
 2 | struct Celsius(f64);
   | ^^^^^^^^^^^^^^
   = note: required for `Fahrenheit` to implement `Into<Celsius>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `temperatures` (bin "temperatures") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "the trait bound `Celsius: From<Fahrenheit>` is not satisfied". The note connects it to `into`: it's "required for `Fahrenheit` to implement `Into<Celsius>`", the `where` clause of the blanket impl.
- The other direction is a second impl, `impl From<Fahrenheit> for Celsius`.

## Into as a bound

A function that takes `impl Into<String>` takes any type that converts into a `String`. The docs: "Prefer using Into over From when specifying trait bounds on a generic function to ensure that types that only implement Into can be used as well."

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct User {
    name: String,
}

impl User {
    fn new(name: impl Into<String>) -> User {
        User { name: name.into() }
    }
}

fn main() {
    let ada = User::new("Ada");
    let grace = User::new(String::from("Grace"));
    let initial = User::new('K');
    println!("{ada:?} {grace:?} {initial:?}");
}
$ cargo run -q
warning: field `name` is never read
 --> src/main.rs:3:5
  |
2 | struct User {
  |        ---- field in this struct
3 |     name: String,
  |     ^^^^
  |
  = note: `User` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

User { name: "Ada" } User { name: "Grace" } User { name: "K" }
```

- `User::new(name: impl Into<String>)` calls `name.into()` to get the `String` the field needs.
- `"Ada"` is a `&str`, which converts by copying the text. `String::from("Grace")` is a `String` already: the reflexive `From<String> for String` returns it unchanged, with no copy. `'K'` is a `char`, which converts into a one-character `String`.
- The warning is the dead-code one again: the program reads `name` only through the derived `Debug`.

The caller passes what it has, and the function makes the `String` only when it needs to. The last practice task loosens a constructor the same way.

## The numbers again

Module 2 used these traits on numbers before it could name them. `u32::from(small)` was `From`, `small.into()` was the `Into` that comes with it, and `u8::from(big)` failed with E0277, because a value that might not fit has no `From`: the `From` docs say "This trait must not fail". The conversion that checks was `TryFrom`, and it works the same way as a trait:

```console runnable
$ cat src/main.rs
fn main() {
    let big: u16 = 300;
    let fits: u16 = 200;
    println!("{:?}", u8::try_from(big));
    println!("{:?}", u8::try_from(fits));
    let narrow: Result<u8, _> = big.try_into();
    match narrow {
        Ok(n) => println!("got {n}"),
        Err(e) => println!("error: {e}"),
    }
    println!("{}", big as u8);
}
$ cargo run -q
Err(TryFromIntError(PosOverflow))
Ok(200)
error: number too large to fit in target type
44
```

- `u8::try_from(big)` with 300 is `Err(TryFromIntError(PosOverflow))`, and with 200 it's `Ok(200)`. `TryFromIntError` is the error type the standard library chose for integer conversions.
- `big.try_into()` is the same conversion from the other side. A second blanket impl gives `U` a `TryInto<T>` wherever `T` has `TryFrom<U>`, as the first one gives `Into` for `From`. The annotation `Result<u8, _>` names the target, and `_` leaves the error type to the compiler.
- The `match` prints the error's `Display`: "number too large to fit in target type".
- `big as u8` is 44, with no error: the cast keeps the lowest 8 bits of 300, which is 256 + 44. The `TryFrom` docs give the reason the trait exists: it "informs the programmer when a type conversion could go bad and lets them decide how to handle it."

## TryFrom for your own type

A `Percent` holds a number from 0 to 100, and an `i32` outside that range isn't one:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Percent(u8);

impl TryFrom<i32> for Percent {
    type Error = String;

    fn try_from(value: i32) -> Result<Percent, String> {
        if (0..=100).contains(&value) {
            Ok(Percent(value as u8))
        } else {
            Err(format!("{value} is not a percentage"))
        }
    }
}

fn main() {
    println!("{:?}", Percent::try_from(42));
    println!("{:?}", Percent::try_from(250));
    let half: Result<Percent, _> = 50.try_into();
    println!("{half:?}");
}
$ cargo run -q
warning: field `0` is never read
 --> src/main.rs:2:16
  |
2 | struct Percent(u8);
  |        ------- ^^
  |        |
  |        field in this struct
  |
  = help: consider removing this field
  = note: `Percent` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Ok(Percent(42))
Err("250 is not a percentage")
Ok(Percent(50))
```

- `impl TryFrom<i32> for Percent` has two items. The trait declares `type Error;` and `fn try_from(value: T) -> Result<Self, Self::Error>;`, and each impl fills in both. `type Error = String;` picks the error type: `Self::Error` in the trait's signature is `String` in this impl. A type that a trait declares and each impl picks is an **associated type**, and [[trait-objects-and-advanced-traits]] covers them in full.
- `try_from` returns `Result<Percent, String>`, the trait's signature with `Self` as `Percent` and `Self::Error` as `String`.
- `(0..=100).contains(&value)` checks the range, both ends included. Inside it, `value as u8` can't lose data: every number from 0 to 100 fits in a `u8`.
- `Percent::try_from(42)` is `Ok(Percent(42))`, and `250` gives the error message. `50.try_into()` with the annotation `Result<Percent, _>` works too: `TryInto` comes with `TryFrom`.
- The warning is about `Percent`'s field, read only by the derived `Debug`.

A conversion that returns a `Result` works with `?`, as any other does:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Percent(u8);

impl TryFrom<i32> for Percent {
    type Error = String;

    fn try_from(value: i32) -> Result<Percent, String> {
        if (0..=100).contains(&value) {
            Ok(Percent(value as u8))
        } else {
            Err(format!("{value} is not a percentage"))
        }
    }
}

fn discount(price: u32, percent: i32) -> Result<u32, String> {
    let percent = Percent::try_from(percent)?;
    Ok(price * (100 - percent.0 as u32) / 100)
}

fn main() {
    println!("{:?}", discount(80, 25));
    println!("{:?}", discount(80, 125));
}
$ cargo run -q
Ok(60)
Err("125 is not a percentage")
```

- `discount` converts its `percent` with `Percent::try_from(percent)?`: a percentage out of range returns the `Err` from `discount` at once, and `?` needs no conversion, since both errors are `String`s.
- 25% off 80 is 60. 125% is refused, with the message from `try_from`.
- `price * (100 - percent.0 as u32) / 100` is what's left of the price. `percent.0 as u32` widens the `u8` to a `u32` for the arithmetic, which can't change it.
- The `0` field is read now, in `percent.0`, so there's no warning.

## AsRef: lend it as a reference

`AsRef` is a different kind of conversion. Its docs: "Used to do a cheap reference-to-reference conversion." It doesn't make a new value; it lends the one it has as a reference to another type. A new package, `flexible`:

```console runnable
$ cargo new flexible
    Creating binary (application) `flexible` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn word_count<S: AsRef<str>>(text: S) -> usize {
    text.as_ref().split_whitespace().count()
}

fn main() {
    let owned = String::from("the quick brown fox");
    println!("{}", word_count("hello world"));
    println!("{}", word_count(&owned));
    println!("{}", word_count(owned));
}
$ cargo run -q
2
4
4
```

- `word_count<S: AsRef<str>>(text: S)` takes any `S` that can lend itself out as a `&str`. `text.as_ref()` is that `&str`, and `split_whitespace().count()` counts its words.
- `"hello world"`, a `&str`, has two words. `&owned`, a `&String`, and `owned`, the `String` itself, have four each: `String` implements `AsRef<str>`, and a reference to a type with `AsRef` has it too. The docs: "AsRef auto-dereferences if the inner type is a reference or a mutable reference".
- `word_count(owned)` moves the `String` into the function, which is fine because it's the last use of `owned`.

The standard library uses `AsRef` for paths:

```console runnable
$ cat src/main.rs
use std::fs;
use std::path::PathBuf;

fn main() {
    let a = fs::read_to_string("Cargo.toml").unwrap();
    let b = fs::read_to_string(String::from("Cargo.toml")).unwrap();
    let c = fs::read_to_string(PathBuf::from("src").join("main.rs")).unwrap();
    println!(
        "{} {} {}",
        a.lines().count(),
        b.len() == a.len(),
        c.lines().count()
    );
}
$ cargo run -q
6 true 14
$ grep -n 'pub fn read_to_string<' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/std/src/fs.rs"
383:pub fn read_to_string<P: AsRef<Path>>(path: P) -> io::Result<String> {
```

- `fs::read_to_string` reads a whole file into a `String`, and `unwrap` stops the program if it can't. It's called with a `&str`, a `String`, and a `PathBuf`, a path built from parts: `src` joined with `main.rs`.
- The program prints the number of lines in `Cargo.toml`, 6, `true` because the first two calls read the same file, and the 14 lines of `src/main.rs`, the program itself.
- The `grep` finds the function's signature in std's source: `read_to_string<P: AsRef<Path>>(path: P)`. `Path` is std's type for a path, and `str`, `String` and `PathBuf` all implement `AsRef<Path>`.

A type doesn't have `AsRef` to itself:

```console runnable
$ cat src/main.rs
fn double<T: AsRef<i32>>(value: T) -> i32 {
    value.as_ref() * 2
}

fn main() {
    println!("{}", double(21));
}
$ cargo build -q
error[E0277]: the trait bound `{integer}: AsRef<i32>` is not satisfied
 --> src/main.rs:6:27
  |
6 |     println!("{}", double(21));
  |                    ------ ^^ the trait `AsRef<i32>` is not implemented for `{integer}`
  |                    |
  |                    required by a bound introduced by this call
  |
note: required by a bound in `double`
 --> src/main.rs:1:14
  |
1 | fn double<T: AsRef<i32>>(value: T) -> i32 {
  |              ^^^^^^^^^^ required by this bound in `double`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `flexible` (bin "flexible") due to 1 previous error
```

- E0277: "the trait `AsRef<i32>` is not implemented for `{integer}`". An `i32` can't lend itself out as an `&i32` through `AsRef`.
- The docs explain: "Ideally, AsRef would be reflexive, i.e. there would be an impl<T: ?Sized> AsRef<T> for T with as_ref simply returning its argument unchanged. Such a blanket implementation is currently not provided due to technical restrictions of Rust’s type system". It would overlap the impl that makes references work, the E0119 of lesson 4.

`AsMut` is the same for mutable references: "Used to do a cheap mutable-to-mutable reference conversion."

```console runnable
$ cat src/main.rs
fn shout<T: AsMut<[u8]>>(data: &mut T) {
    data.as_mut().make_ascii_uppercase();
}

fn main() {
    let mut vector = b"hello".to_vec();
    let mut array = *b"world";
    shout(&mut vector);
    shout(&mut array);
    println!(
        "{:?} {:?}",
        String::from_utf8(vector),
        String::from_utf8(array.to_vec())
    );
}
$ cargo run -q
Ok("HELLO") Ok("WORLD")
```

- `shout<T: AsMut<[u8]>>(data: &mut T)` takes anything that can lend itself out as a mutable slice of bytes, and `make_ascii_uppercase` changes the letters in it to capitals, in place.
- `b"hello"` is a byte string, a reference to an array of bytes, `&[u8; 5]`. `.to_vec()` copies it into a `Vec<u8>`, and `*b"world"` copies the array itself, a `[u8; 5]`. Both implement `AsMut<[u8]>`.
- `String::from_utf8` turns the bytes back into a `String`, checking that they're UTF-8: `Ok("HELLO")` and `Ok("WORLD")`. It takes a `Vec<u8>`, so the array is copied into one first, with `to_vec`.

## Borrow

`Borrow` has the same shape as `AsRef`: `borrow()` returns a reference. Module 7 used it without naming it: a `HashMap<String, _>` can be searched with a `&str`, because `String` implements `Borrow<str>`. The `AsRef` docs list two differences. First: "Unlike AsRef, Borrow has a blanket impl for any T, and can be used to accept either a reference or a value."

```console runnable
$ cat src/main.rs
use std::borrow::Borrow;

fn double<T: Borrow<i32>>(value: T) -> i32 {
    value.borrow() * 2
}

fn has_name<T: Borrow<str>>(names: &[T], name: &str) -> bool {
    for n in names {
        if n.borrow() == name {
            return true;
        }
    }
    false
}

fn main() {
    println!("{} {}", double(21), double(&21));
    let owned = vec![String::from("Ada"), String::from("Grace")];
    let borrowed = ["Ada", "Grace"];
    println!(
        "{} {}",
        has_name(&owned, "Grace"),
        has_name(&borrowed, "Linus")
    );
}
$ cargo run -q
42 42
true false
```

- `double<T: Borrow<i32>>` takes an `i32` and a `&i32` alike: `T` borrows as itself, and a `&T` as the `T` it points to. Both calls print `42`, where `AsRef<i32>` failed for `21`.
- `has_name<T: Borrow<str>>` takes a slice of `String`s and a slice of `&str`s, and compares each `n.borrow()`, a `&str`, with `name`.

The second difference: "Borrow also requires that Hash, Eq and Ord for a borrowed value are equivalent to those of the owned value." A `String` and the `str` it borrows as compare and hash the same, and that's what a `HashMap` relies on when it looks up a `String` key with a `&str`. A type that compares differently from its borrowed form, as Module 7's `Tag` did, must not implement `Borrow`. The `Borrow` docs: "If generic code merely needs to work for all types that can provide a reference to related type T, it is often better to use AsRef<T> as more types can safely implement it."

## ToOwned

The opposite of borrowing is owning a copy. The docs: "A generalization of Clone to borrowed data. Some types make it possible to go from borrowed to owned, usually by implementing the Clone trait. But Clone works only for going from &T to T."

```console runnable
$ cat src/main.rs
fn main() {
    let text: &str = "hello";
    let numbers: &[i32] = &[1, 2, 3];
    let owned_text: String = text.to_owned();
    let owned_numbers: Vec<i32> = numbers.to_owned();
    println!("{owned_text} {owned_numbers:?}");
}
$ cargo run -q
hello [1, 2, 3]
```

- `text.to_owned()` makes a `String` from a `&str`, and `numbers.to_owned()` a `Vec<i32>` from a `&[i32]`. The owned type is chosen by the borrowed one: `str` is owned as `String`, and `[i32]` as `Vec<i32>`.

`clone` on a reference doesn't do that:

```console runnable
$ cat src/main.rs
fn main() {
    let text: &str = "hello";
    let copy: String = text.clone();
    println!("{copy}");
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:3:24
  |
3 |     let copy: String = text.clone();
  |               ------   ^^^^^^^^^^^^ expected `String`, found `&str`
  |               |
  |               expected due to this
  |
help: try using a conversion method
  |
3 -     let copy: String = text.clone();
3 +     let copy: String = text.to_string();
  |

For more information about this error, try `rustc --explain E0308`.
error: could not compile `flexible` (bin "flexible") due to 1 previous error
```

- E0308: "expected `String`, found `&str`". `text` is a `&str`, and `clone` on it clones the reference, `&T` to `T` with `T` as `&str`, so the result is another `&str` to the same text.
- The help suggests `to_string`, which makes a `String`. `to_owned` and `String::from` would too.

## Check yourself

```quiz
id: from-or-into
question: "`Fahrenheit` should convert from `Celsius`, and callers should be able to write both `Fahrenheit::from(c)` and `c.into()`. What do you implement?"
options:
  - text: "`impl From<Celsius> for Fahrenheit`: std's blanket impl gives `Celsius` an `Into<Fahrenheit>`"
    correct: true
  - text: "Both `From<Celsius> for Fahrenheit` and `Into<Fahrenheit> for Celsius`"
    why: "The second would overlap the blanket impl, `impl<T, U> Into<U> for T where U: From<T>`: E0119."
  - text: "`impl Into<Fahrenheit> for Celsius`: `from` comes with it"
    why: "There's no blanket impl in that direction. `Fahrenheit::from` wouldn't exist, which is why the docs say to implement `From`."
explain: "The docs: \"One should always prefer implementing From over Into because implementing From automatically provides one with an implementation of Into\"."
```

```quiz
id: into-annotation
question: "`let body = Celsius(37.0).into();` fails with E0283. Why?"
options:
  - text: "`into` can return any type that implements `From<Celsius>`, and nothing says which one"
    correct: true
  - text: "`Celsius` doesn't implement `Into`"
    why: "It has `Into<Fahrenheit>` through the blanket impl, and `Into<Celsius>` through the reflexive one. That's the problem: more than one."
  - text: "`into` can only be called on references"
    why: "`into` takes `self`, the value: it consumes it, as `from` does."
explain: "`let body: Fahrenheit = …` gives the target. `Fahrenheit::from(Celsius(37.0))` names it in the call instead."
```

```quiz
id: reflexive-into
question: "`User::new(name: impl Into<String>)` calls `name.into()`. A caller passes a `String`. What does `into` do with it?"
options:
  - text: "Returns it unchanged: `From<String> for String` is the reflexive impl"
    correct: true
  - text: "Copies the text into a new `String`"
    why: "That's what happens to a `&str`. A `String` is already the target, and the reflexive `from` returns its argument as it is."
  - text: "Nothing: it doesn't compile, since `String` has no `Into<String>`"
    why: "Every type has `From` itself, so every type has `Into` itself too, through the blanket impl."
explain: "That's why `impl Into<String>` costs nothing for a caller who already has a `String`."
```

```quiz
id: which-conversion
question: "A `Percent` is made from an `i32`, which may be out of range. Which impl fits?"
options:
  - text: "`impl TryFrom<i32> for Percent`, with `type Error` for the out-of-range case"
    correct: true
  - text: "`impl From<i32> for Percent` that returns `Percent(100)` for anything over 100"
    why: "The `From` docs: \"The From trait is intended for perfect conversions.\" A conversion that changes the value without a word is what `as` does."
  - text: "`impl From<Percent> for i32`"
    why: "That converts a `Percent` into an `i32`: the other direction, which can't fail."
explain: "`TryFrom` returns a `Result`, so the caller decides what an out-of-range number means."
```

```quiz
id: try-from-items
question: "What must `impl TryFrom<i32> for Percent` contain?"
options:
  - text: "`type Error = …;` and `fn try_from(value: i32) -> Result<Percent, Self::Error>`"
    correct: true
  - text: "Only `try_from`: the error type is always `String`"
    why: "Each impl names its own error type with `type Error`, an associated type. `u8`'s is `TryFromIntError`."
  - text: "`try_from` and `try_into`"
    why: "`TryInto` comes from a blanket impl, as `Into` does from `From`. Writing it would overlap that impl."
explain: "`try_from` may name the error type as `String` or as `Self::Error`: they're the same type here."
```

```quiz
id: asref-or-into
question: "`fn has_digits(text: …) -> bool` only reads the text. Which parameter type takes a `&str`, a `String` and a `&String` without copying the text?"
options:
  - text: "`impl AsRef<str>`"
    correct: true
  - text: "`impl Into<String>`"
    why: "It takes all three, but a `&str` or a `&String` is copied into a new `String`, which the function would then drop."
  - text: "`&String`"
    why: "A `&str` isn't a `&String`, so a caller with a literal couldn't call it at all."
explain: "`AsRef` lends a reference, and `Into` makes a value. A function that keeps the text, like `User::new`, needs a `String`, and `Into` gives it one."
```

```quiz
id: borrow-vs-asref
question: "Why does `fn double<T: Borrow<i32>>(value: T)` accept `21`, while `fn double<T: AsRef<i32>>(value: T)` doesn't?"
options:
  - text: "`Borrow` has a blanket impl for every `T`, borrowing as itself; `AsRef` has none"
    correct: true
  - text: "`AsRef` only works for strings"
    why: "Any type can implement `AsRef`: `Vec<u8>` implements `AsRef<[u8]>`, and `String` implements `AsRef<Path>`."
  - text: "`Borrow` copies the value and `AsRef` doesn't"
    why: "Both return references. Neither copies."
explain: "The `AsRef` docs: a reflexive impl \"is currently not provided due to technical restrictions of Rust’s type system\". `Borrow`'s comes with its stricter rule: `Eq`, `Ord` and `Hash` must agree between the owned and borrowed forms."
```

```quiz
id: clone-ref
question: "`let text: &str = \"hello\";` Which line makes a `String`?"
options:
  - text: "`let s: String = text.to_owned();`"
    correct: true
  - text: "`let s: String = text.clone();`"
    why: "`clone` on a `&str` clones the reference, and gives a `&str`: E0308."
  - text: "`let s: String = *text;`"
    why: "`*text` is a `str`, which has no size known at compile time, and it isn't a `String` either."
explain: "`ToOwned` goes from a borrowed type to its owned form: `str` to `String`, `[T]` to `Vec<T>`. `to_string` and `String::from` work too."
```

```command
id: explain-e0283
question: Print rustc's full explanation of E0283, the error for a call like `into()` whose result type the compiler can't work out.
accept: [rustc --explain E0283]
pattern: '^rustc --explain E0283$'
placeholder: rustc …
```

## Practice

```task
id: from-for-your-types
title: From for your own type
goal: |
  `~/lab/crates/rgb` has a colour type, `Rgb`, with three `u8` fields, `r`, `g` and `b`, and no conversions. Give it three, with `From`, so that `into` works for each too:

  - from a tuple of three `u8`s: `Rgb::from((255, 136, 0))` is red 255, green 136 and blue 0
  - from an array of three `u8`s: `Rgb::from([0, 128, 128])`
  - from an `Rgb` to a `u32`, the colour as one number, `0xRRGGBB`: red times 65,536, plus green times 256, plus blue, so `u32::from(Rgb::from((255, 136, 0)))` is `0xFF8800`
  - implement `From` for each, and `Into` for none: `into` comes with each `From`
hints:
  - "`impl From<(u8, u8, u8)> for Rgb` and `impl From<[u8; 3]> for Rgb`. A parameter can be a pattern, which takes the value apart: `fn from((r, g, b): (u8, u8, u8)) -> Rgb { Rgb { r, g, b } }`."
  - "The number is `impl From<Rgb> for u32`. Widen each field first, with `u32::from(colour.r)`: a `u8` times 65,536 doesn't fit in a `u8`."
  - "`let n: u32 = colour.into();` works once `From<Rgb> for u32` exists, through std's blanket impl of `Into`."
folder: /home/learner/lab/crates/rgb
setup: |
  @include shared/conversion-traits.sh
checks:
  - name: The conversions pass the tests
    run: |
      sy-test /home/learner/lab/crates/rgb <<'RS'
      use rgb::Rgb;

      #[test]
      fn from_a_tuple_and_an_array() {
          assert_eq!(Rgb::from((255, 136, 0)), Rgb { r: 255, g: 136, b: 0 });
          let teal: Rgb = [0, 128, 128].into();
          assert_eq!(teal, Rgb { r: 0, g: 128, b: 128 });
      }

      #[test]
      fn into_a_number() {
          assert_eq!(u32::from(Rgb { r: 255, g: 136, b: 0 }), 0xFF8800);
          let white: u32 = Rgb::from((255, 255, 255)).into();
          assert_eq!(white, 0xFFFFFF);
          let black: u32 = Rgb::from([0, 0, 0]).into();
          assert_eq!(black, 0);
      }

      fn hex(colour: impl Into<Rgb>) -> String {
          let n: u32 = colour.into().into();
          format!("#{n:06x}")
      }

      #[test]
      fn generic_code_can_use_into() {
          assert_eq!(hex((255, 136, 0)), "#ff8800");
          assert_eq!(hex([1, 2, 3]), "#010203");
      }
      RS
    expect: ok
  - name: Every conversion is a From
    run: grep -c -E '^impl.*Into<' /home/learner/lab/crates/rgb/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rgb
    expect: ok
solution: |
  cd /home/learner/lab/crates/rgb
  cat > src/lib.rs <<'RS'
  /// A colour, as amounts of red, green and blue.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Rgb {
      pub r: u8,
      pub g: u8,
      pub b: u8,
  }

  impl From<(u8, u8, u8)> for Rgb {
      fn from((r, g, b): (u8, u8, u8)) -> Rgb {
          Rgb { r, g, b }
      }
  }

  impl From<[u8; 3]> for Rgb {
      fn from([r, g, b]: [u8; 3]) -> Rgb {
          Rgb { r, g, b }
      }
  }

  /// The colour as one number, `0xRRGGBB`.
  impl From<Rgb> for u32 {
      fn from(colour: Rgb) -> u32 {
          u32::from(colour.r) * 65_536 + u32::from(colour.g) * 256 + u32::from(colour.b)
      }
  }
  RS
  cargo build
```

```task
id: a-conversion-that-can-fail
title: A conversion that can fail
goal: |
  `~/lab/crates/weekday` has a `Weekday` enum, Monday to Sunday, and an error type, `NotADay`, that holds a number and displays as `8 is not a day of the week: days are 1 to 7`. ISO 8601 numbers the days from 1, Monday, to 7, Sunday. Convert both ways:

  - from a `u8` to a `Weekday`, with `TryFrom`: 1 to 7 give the day, and any other number fails with a `NotADay` holding it, so `Weekday::try_from(8u8)` is `Err(NotADay(8))`
  - from a `Weekday` to a `u8`, with `From`, which can't fail: `u8::from(Weekday::Sunday)` is `7`
  - `try_into` and `into` work too, through std's blanket impls
hints:
  - "`impl TryFrom<u8> for Weekday` has an associated type and a method: `type Error = NotADay;` and `fn try_from(n: u8) -> Result<Weekday, NotADay>`."
  - "A `match` on the number, with an arm for each of 1 to 7 and `_ => Err(NotADay(n))` for the rest."
  - "`impl From<Weekday> for u8` is a `match` on the day, one arm per variant. It's the other half of the round trip: `u8::from(Weekday::try_from(n)?)` is `n` again."
folder: /home/learner/lab/crates/weekday
setup: |
  @include shared/conversion-traits.sh
checks:
  - name: The conversions pass the tests
    run: |
      sy-test /home/learner/lab/crates/weekday <<'RS'
      use weekday::{NotADay, Weekday};

      #[test]
      fn numbers_to_days() {
          assert_eq!(Weekday::try_from(1u8), Ok(Weekday::Monday));
          assert_eq!(Weekday::try_from(7u8), Ok(Weekday::Sunday));
          let friday: Result<Weekday, NotADay> = 5u8.try_into();
          assert_eq!(friday, Ok(Weekday::Friday));
      }

      #[test]
      fn numbers_that_are_not_days() {
          assert_eq!(Weekday::try_from(0u8), Err(NotADay(0)));
          assert_eq!(Weekday::try_from(8u8), Err(NotADay(8)));
          let error = Weekday::try_from(255u8).unwrap_err();
          assert_eq!(error.to_string(), "255 is not a day of the week: days are 1 to 7");
      }

      #[test]
      fn days_to_numbers_and_back() {
          for n in 1..=7u8 {
              let day = Weekday::try_from(n).unwrap();
              assert_eq!(u8::from(day), n);
          }
          let sunday: u8 = Weekday::Sunday.into();
          assert_eq!(sunday, 7);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/weekday
    expect: ok
solution: |
  cd /home/learner/lab/crates/weekday
  cat > src/lib.rs <<'RS'
  use std::fmt;

  /// A day of the week. ISO 8601 numbers the days from 1, Monday, to 7, Sunday.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub enum Weekday {
      Monday,
      Tuesday,
      Wednesday,
      Thursday,
      Friday,
      Saturday,
      Sunday,
  }

  /// The error for a number that isn't a day: anything but 1 to 7.
  #[derive(Debug, PartialEq)]
  pub struct NotADay(pub u8);

  impl fmt::Display for NotADay {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{} is not a day of the week: days are 1 to 7", self.0)
      }
  }

  impl TryFrom<u8> for Weekday {
      type Error = NotADay;

      fn try_from(n: u8) -> Result<Weekday, NotADay> {
          match n {
              1 => Ok(Weekday::Monday),
              2 => Ok(Weekday::Tuesday),
              3 => Ok(Weekday::Wednesday),
              4 => Ok(Weekday::Thursday),
              5 => Ok(Weekday::Friday),
              6 => Ok(Weekday::Saturday),
              7 => Ok(Weekday::Sunday),
              _ => Err(NotADay(n)),
          }
      }
  }

  impl From<Weekday> for u8 {
      fn from(day: Weekday) -> u8 {
          match day {
              Weekday::Monday => 1,
              Weekday::Tuesday => 2,
              Weekday::Wednesday => 3,
              Weekday::Thursday => 4,
              Weekday::Friday => 5,
              Weekday::Saturday => 6,
              Weekday::Sunday => 7,
          }
      }
  }
  RS
  cargo build
```

```task
id: flexible-parameters
title: Parameters that take any text
goal: |
  `~/lab/crates/contacts` has a `Contact`, a name and an email address, and a function that checks an address. Their parameters are too strict: `Contact::new` takes two `String`s, so a caller with a literal writes `String::from` twice, and `looks_like_email` takes a `&String`, so a caller with a `&str` can't call it at all. Loosen them, so that both take text in any form, without a copy that isn't needed:

  - `Contact::new(name, email)` takes anything that converts into a `String`: a `&str`, a `String`, which it keeps without copying, or a `char`
  - `looks_like_email(text)` takes anything that can lend out a `&str`: a `&str`, a `String` or a `&String`
  - both work as before: `looks_like_email` is `true` for one `@` with text before it and after it
hints:
  - "`Contact::new` keeps its arguments, so it needs owned `String`s: `name: impl Into<String>`, and `name.into()` in the body. A `String` converts into itself, with no copy."
  - "`looks_like_email` only reads the text, so it only needs a `&str` for a moment: `text: impl AsRef<str>`, and `text.as_ref()` in the body."
folder: /home/learner/lab/crates/contacts
setup: |
  @include shared/conversion-traits.sh
checks:
  - name: Contact and looks_like_email pass the tests
    run: |
      sy-test /home/learner/lab/crates/contacts <<'RS'
      use contacts::{Contact, looks_like_email};

      #[test]
      fn new_takes_any_text() {
          let ada = Contact::new("Ada", "ada@example.com");
          let expected = Contact { name: String::from("Ada"), email: String::from("ada@example.com") };
          assert_eq!(ada, expected);
          let name = String::from("Grace");
          assert_eq!(Contact::new(name, "grace@example.com").name, "Grace");
          let email = String::from("k@example.com");
          assert_eq!(Contact::new('K', email).name, "K");
      }

      #[test]
      fn looks_like_email_takes_any_text() {
          assert!(looks_like_email("ada@example.com"));
          assert!(!looks_like_email("ada.example.com"));
          assert!(!looks_like_email(String::from("@example.com")));
          assert!(!looks_like_email("ada@"));
          assert!(!looks_like_email("a@b@c"));
          let contact = Contact::new("Ada", "ada@example.com");
          assert!(looks_like_email(&contact.email));
          assert!(looks_like_email(contact.email));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/contacts
    expect: ok
solution: |
  cd /home/learner/lab/crates/contacts
  cat > src/lib.rs <<'RS'
  /// A name and an email address.
  #[derive(Debug, PartialEq)]
  pub struct Contact {
      pub name: String,
      pub email: String,
  }

  impl Contact {
      pub fn new(name: impl Into<String>, email: impl Into<String>) -> Contact {
          Contact {
              name: name.into(),
              email: email.into(),
          }
      }
  }

  /// Whether `text` looks like an email address: one `@`, with text before it and after it.
  pub fn looks_like_email(text: impl AsRef<str>) -> bool {
      match text.as_ref().split_once('@') {
          Some((user, host)) => !user.is_empty() && !host.is_empty() && !host.contains('@'),
          None => false,
      }
  }
  RS
  cargo build
```
