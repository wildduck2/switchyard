---
id: conversions-in-depth
title: "Conversions in depth"
summary: "Rust converts between types in three ways, and this lesson takes each in turn: coercions, which the compiler makes on its own at a few kinds of places, from `&mut T` to `&T` to deref and unsizing coercions; `as` casts, which never fail, so a number that doesn't fit is truncated, wrapped or saturated; and `From` and `TryFrom`, which convert only where nothing is lost, or say when something would be. It ends with `transmute`, which reinterprets bits, and the safe functions that do what it's usually wanted for."
minutes: 45
objectives:
  - "Name the coercion sites, and the coercions the compiler makes there"
  - "Say why a coercion doesn't happen where a trait bound is matched, and convert explicitly there"
  - "Predict what `as` does to an integer or a float that doesn't fit, and which casts it refuses"
  - "Convert with `From` where nothing can be lost, and with `TryFrom` where something can"
  - "Explain what `transmute` does and requires, and use `to_bits`, `from_le_bytes` and the like in its place"
sources:
  - title: "The Rust Reference, Type coercions"
    url: https://doc.rust-lang.org/reference/type-coercions.html
  - title: "The Rust Reference, Type cast expressions"
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#type-cast-expressions
  - title: "The Rustonomicon, Casts"
    url: https://doc.rust-lang.org/nomicon/casts.html
  - title: "The Rustonomicon, Transmutes"
    url: https://doc.rust-lang.org/nomicon/transmutes.html
  - title: "std::convert::TryFrom"
    url: https://doc.rust-lang.org/std/convert/trait.TryFrom.html
  - title: "std::mem::transmute"
    url: https://doc.rust-lang.org/std/mem/fn.transmute.html
resources:
  - title: "Clippy, cast_possible_truncation"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#cast_possible_truncation
    kind: tool
    note: "A pedantic lint, off by default, that flags every `as` cast that can cut a number short. Its neighbours, `cast_sign_loss` and `cast_possible_wrap`, flag the others."
---

## Three kinds of conversion

A value of one type becomes a value of another in three ways in Rust:

- **Coercions**, which the compiler makes on its own, at a few kinds of places, and only between certain types: `&mut T` to `&T`, `&String` to `&str`, `&[u8; 3]` to `&[u8]`.
- **Casts** with `as`, which you write, between numbers, and between a few other kinds of types. A cast never fails: a number that doesn't fit becomes some other number.
- **Conversion traits**, `From` and `TryFrom`, which a type implements: `From` where nothing can be lost, and `TryFrom` where it can, with an error when it is.

And one more, `transmute`, which reinterprets a value's bits as another type, and is `unsafe`.

## Coercion sites

The Reference: "Type coercions are implicit operations that change the type of a value. They happen automatically at specific locations and are highly restricted in what types actually coerce." The locations are **coercion sites**, "typically places where the desired type is explicit or can be derived by propagation from explicit types (without type inference)". `~/lab/conversions` is a binary that makes a coercion at each kind of site:

```console runnable
$ cargo new conversions
    Creating binary (application) `conversions` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt::Display;

struct Label<'a> {
    text: &'a str,
}

fn length(text: &str) -> usize {
    text.len()
}

fn as_display(n: &u32) -> &dyn Display {
    n
}

fn main() {
    let mut number = 5;
    let shared: &i32 = &mut number;
    println!("let with a type:    {shared}");

    let owned = String::from("hello");
    println!("function argument:  {}", length(&owned));

    let label = Label { text: &owned };
    println!("struct field:       {}", label.text);

    println!("function result:    {}", as_display(&7));

    let mut current: &str = "start";
    println!("before assignment:  {current}");
    current = &owned;
    println!("assignment:         {current}");

    let items: [&dyn Display; 3] = [&1, &"two", &3.5];
    let joined: Vec<String> = items.iter().map(|item| item.to_string()).collect();
    println!("array literal:      {}", joined.join(", "));

    let boxed: Box<[u8]> = Box::new([1, 2, 3]);
    println!("Box<[u8; 3]> to Box<[u8]>: {boxed:?}");
}
$ cargo run -q
let with a type:    5
function argument:  5
struct field:       hello
function result:    7
before assignment:  start
assignment:         hello
array literal:      1, two, 3.5
Box<[u8; 3]> to Box<[u8]>: [1, 2, 3]
```

- **A `let` with a type**: `let shared: &i32 = &mut number;` coerces `&mut i32` to `&i32`. Without the `: &i32`, `shared` would be a `&mut i32`: the coercion needs the type written.
- **A function argument**: `length(&owned)` passes a `&String` where the parameter is a `&str`, a **deref coercion**: `String` implements `Deref<Target = str>`, so `&String` coerces to `&str`.
- **A struct field**: `Label { text: &owned }` makes the same coercion into the field's type.
- **A function's result**: `as_display` returns `n`, a `&u32`, as a `&dyn Display`, an **unsizing coercion** from a sized type to a trait object.
- **An assignment**: `current = &owned;` coerces `&String` to `current`'s type, `&str`.
- **An array literal** of a known type: each element of `[&1, &"two", &3.5]` coerces to `&dyn Display`, though the three are a `&i32`, a `&&str` and a `&f64`.
- **`Box<[u8; 3]>` to `Box<[u8]>`**: the unsizing coercion of lesson 4, at a `let` with a type, inside a `Box`.

The coercions themselves are a short list in the Reference. Among them: "&mut T to &T", "&T or &mut T to &U if T implements Deref<Target = U>", "[T; n] to [T]", "T to dyn U, when T implements U + Sized, and U is dyn compatible", and "Function item types to fn pointers". "Any conversions allowed by coercion can also be explicitly performed by the type cast operator, as."

## Not when a trait is matched

A function that takes any `T: Shout`, and an `impl Shout for &str`:

```console runnable
$ cat src/main.rs
trait Shout {
    fn shout(&self) -> String;
}

impl Shout for &str {
    fn shout(&self) -> String {
        self.to_uppercase()
    }
}

fn loud<T: Shout>(value: T) -> String {
    value.shout()
}

fn main() {
    let name = String::from("ferris");
    println!("{}", loud(name.as_str()));
    println!("{}", loud(&name));
}
$ cargo build -q
error[E0277]: the trait bound `&String: Shout` is not satisfied
  --> src/main.rs:18:25
   |
18 |     println!("{}", loud(&name));
   |                    ---- ^^^^^ the trait `Shout` is not implemented for `&String`
   |                    |
   |                    required by a bound introduced by this call
   |
note: required by a bound in `loud`
  --> src/main.rs:11:12
   |
11 | fn loud<T: Shout>(value: T) -> String {
   |            ^^^^^ required by this bound in `loud`
help: consider dereferencing here
   |
18 |     println!("{}", loud(&*name));
   |                          +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `conversions` (bin "conversions") due to 1 previous error
```

- `loud(name.as_str())` compiles: the argument is a `&str`, which implements `Shout`.
- `loud(&name)` doesn't: E0277, `&String` doesn't implement `Shout`. A function argument is a coercion site, but the parameter's type is `T`, which isn't known until the argument is: there's no target type to coerce to, so `T` is `&String`, and the bound fails.
- The Rustonomicon: "Note that we do not perform coercions when matching traits (except for receivers, see the next page). If there is an impl for some type U and T coerces to U, that does not constitute an implementation for T."

The fix is to convert yourself: `name.as_str()`, `&*name` or `&name[..]`, each a `&str`.

## Functions and closures

Each function has a type of its own, a **function item** type, and it coerces to a function pointer:

```console runnable
$ cat src/main.rs
fn add_one(x: i32) -> i32 {
    x + 1
}

fn double(x: i32) -> i32 {
    x * 2
}

fn main() {
    let item = add_one;
    println!("add_one, a function item: {} bytes", size_of_val(&item));
    let pointer: fn(i32) -> i32 = add_one;
    println!("as a fn pointer:          {} bytes", size_of_val(&pointer));

    let up = std::env::args().count() > 1;
    let chosen = if up { add_one } else { double };
    println!(
        "if/else of the two:       {} bytes, chosen(10) = {}",
        size_of_val(&chosen),
        chosen(10)
    );

    let offset = 3;
    let closure = |x: i32| x + 3;
    let capturing = |x: i32| x + offset;
    let from_closure: fn(i32) -> i32 = closure;
    println!(
        "closure: {} bytes, capturing closure: {} bytes, from_closure(1) = {}",
        size_of_val(&closure),
        size_of_val(&capturing),
        from_closure(1)
    );
}
$ cargo run -q
add_one, a function item: 0 bytes
as a fn pointer:          8 bytes
if/else of the two:       8 bytes, chosen(10) = 20
closure: 0 bytes, capturing closure: 8 bytes, from_closure(1) = 4
```

- `let item = add_one;` is 0 bytes: the type is `add_one` itself, so there's nothing to store. Calling it calls `add_one` directly.
- `fn(i32) -> i32`, a function pointer, is 8 bytes, the function's address. Any function with that signature fits.
- `if up { add_one } else { double }` has two different function item types in its branches, so the compiler coerces both to `fn(i32) -> i32`, the type they share. The Reference calls it a "Least Upper Bound" coercion, used "To find the common type for a series of if branches", and for `match` arms and array elements. `up` is false with no arguments, so `chosen` is `double`, and `chosen(10)` is 20.
- A closure that captures nothing is 0 bytes too, and it coerces to a function pointer: `from_closure(1)` is 4.
- A closure that captures `offset` holds a reference to it, 8 bytes: it only reads `offset`, so it borrows it. It can't be a `fn` pointer, which has nowhere to keep the reference.

## The dot operator

A method call is the one place where coercions are part of finding what to call. The Rustonomicon: "The dot operator will perform a lot of magic to convert types. It will perform auto-referencing, auto-dereferencing, and coercion until types match."

```console runnable
$ cat src/main.rs
use std::rc::Rc;

struct Foo {}

trait Bar {
    fn bar(&self);
}

impl Foo {
    fn bar(&mut self) {
        println!("In struct impl!")
    }
}

impl Bar for Foo {
    fn bar(&self) {
        println!("In trait impl!")
    }
}

fn main() {
    let array: Rc<Box<[i32; 3]>> = Rc::new(Box::new([10, 20, 30]));
    println!(
        "array[0] = {}, len {}, first {:?}",
        array[0],
        array.len(),
        array.first()
    );

    let mut f = Foo {};
    f.bar();
    Foo::bar(&mut f);
}
$ cargo run -q
array[0] = 10, len 3, first Some(10)
In trait impl!
In struct impl!
```

- `array` is an `Rc<Box<[i32; 3]>>`, and `array[0]`, `array.len()` and `array.first()` all work. `Rc` has no `len`, nor does `Box`, nor does the array: `len` and `first` are slice methods.
- For a call, the compiler makes a list of receiver types: the value's type, then each `Deref` target in turn, and, at the end, the unsized form. The Reference's example: for `Box<[i32;2]>` they are "Box<[i32;2]>, &Box<[i32;2]>, &mut Box<[i32;2]>, [i32; 2] (by dereferencing), &[i32; 2], &mut [i32; 2], [i32] (by unsized coercion), &[i32], and finally &mut [i32]." Here, after `Rc` and `Box`, `[i32; 3]` unsizes to `[i32]`, where `len` is found.
- `f.bar()` printed "In trait impl!", though `Foo` has an inherent `bar`. The list is tried in order, and each type is tried with `&T` before `&mut T`. `Bar::bar` takes `&self`, so it's found at `&Foo`, before `Foo::bar`, which takes `&mut self`, would be at `&mut Foo`. The Reference: "The lookup is done for each type in order, which can occasionally lead to surprising results."
- `Foo::bar(&mut f)` names the inherent method, and that's "In struct impl!".

## as with numbers

`as` converts between any two number types, and never fails. The Reference lists what it does:

```console runnable
$ cat src/main.rs
fn main() {
    println!("-1i8 as u8         = {}", -1i8 as u8);
    println!("255u8 as i8        = {}", 255u8 as i8);
    println!("1234u16 as u8      = {}", 1234u16 as u8);
    println!("0xabcdu16 as u8    = {:#x}", 0xabcdu16 as u8);
    println!("-17i8 as i16       = {}", -17i8 as i16);
    println!(
        "0b1000_1010u8 as i8 as i16 = {:#018b}",
        0b1000_1010u8 as i8 as i16
    );
    println!("42.9f32 as i32     = {}", 42.9f32 as i32);
    println!("-42.9f32 as i32    = {}", -42.9f32 as i32);
    println!("f32::NAN as i32    = {}", f32::NAN as i32);
    println!("1e15f32 as i32     = {}", 1e15f32 as i32);
    println!("-1.0f64 as u8      = {}", -1.0f64 as u8);
    println!("123_456_789i32 as f32 = {}", 123_456_789i32 as f32);
    println!(
        "u64::MAX as f64 as u64 == u64::MAX: {}",
        u64::MAX as f64 as u64 == u64::MAX
    );
    println!(
        "16_777_217i32 as f32 as i32 = {}",
        16_777_217i32 as f32 as i32
    );
}
$ cargo run -q
-1i8 as u8         = 255
255u8 as i8        = -1
1234u16 as u8      = 210
0xabcdu16 as u8    = 0xcd
-17i8 as i16       = -17
0b1000_1010u8 as i8 as i16 = 0b1111111110001010
42.9f32 as i32     = 42
-42.9f32 as i32    = -42
f32::NAN as i32    = 0
1e15f32 as i32     = 2147483647
-1.0f64 as u8      = 0
123_456_789i32 as f32 = 123456790
u64::MAX as f64 as u64 == u64::MAX: true
16_777_217i32 as f32 as i32 = 16777216
```

- **Same size**: "Casting between two integers of the same size (e.g. i32 -> u32) is a no-op (Rust uses 2's complement for negative values of fixed integers)". The bits stay, and are read as the other type: `-1i8` is `0xff`, which as a `u8` is 255, and back as an `i8` is -1. Lesson 7 is about two's complement.
- **Larger to smaller**: "will truncate". `1234u16` is `0x04d2`, and the `u8` keeps the low byte, `0xd2`, 210. `0xabcd` keeps `0xcd`.
- **Smaller to larger**: "zero-extend if the source is unsigned", "sign-extend if the source is signed". `-17i8 as i16` is still -17: the new high bits are copies of the sign bit. `0b1000_1010u8 as i8` is negative, so `as i16` fills the top byte with 1s.
- **Float to integer**: "will round the float towards zero": 42.9 is 42 and -42.9 is -42. "NaN will return 0", and a value out of range saturates: `1e15` becomes `i32::MAX`, 2147483647, and `-1.0 as u8` is 0.
- **Integer to float**: "will produce the closest possible float". An `f32` has 24 bits of precision, so above 16,777,216 not every integer is a float. 123,456,789 becomes 123,456,792, which prints as `123456790`, the shortest decimal that's still that float. 16,777,217 becomes 16,777,216, and the round trip loses the 1.
- `u64::MAX as f64` rounds up to 2⁶⁴, one more than any `u64`, and `as u64` saturates it back to `u64::MAX`: the round trip compares equal, by luck.

Every one of these compiles without a warning. `as` is how you say "truncate" or "wrap", when you mean it; when you don't, it's a bug that the compiler won't point at. Clippy has lints that do, `cast_possible_truncation` among them, this lesson's resource.

## as with other types

```console runnable
$ cat src/main.rs
#[derive(Clone, Copy)]
enum Color {
    Red,
    Green = 10,
    Blue,
}

fn main() {
    println!("true as i32    = {}", true as i32);
    println!("'A' as u8      = {}", 'A' as u8);
    println!("'é' as u32     = {}", 'é' as u32);
    println!(
        "'€' as u32     = {:#x}, '€' as u8 = {:#x}",
        '€' as u32, '€' as u8
    );
    println!("97u8 as char   = {:?}", 97u8 as char);
    println!(
        "Color::Red as i32 = {}, Green {}, Blue {}",
        Color::Red as i32,
        Color::Green as i32,
        Color::Blue as i32
    );

    let x = 42i32;
    let pointer = &x as *const i32;
    let address = pointer as usize;
    let bytes = pointer as *const u8;
    println!("pointer {pointer:p}, address {address:#x}, as *const u8 {bytes:p}");

    let slice: &[u16] = &[1, 2, 3];
    let wide = slice as *const [u16];
    let narrow = wide as *const [u8];
    println!(
        "*const [u16] len {}, as *const [u8] len {}",
        wide.len(),
        narrow.len()
    );
}
$ cargo run -q
true as i32    = 1
'A' as u8      = 65
'é' as u32     = 233
'€' as u32     = 0x20ac, '€' as u8 = 0xac
97u8 as char   = 'a'
Color::Red as i32 = 0, Green 10, Blue 11
pointer 0xfffffc04b10c, address 0xfffffc04b10c, as *const u8 0xfffffc04b10c
*const [u16] len 3, as *const [u8] len 3
```

- `true as i32` is 1: "false casts to 0, true casts to 1".
- A `char` casts to its code point: `'A'` is 65 and `'é'` is 233. "char casts to the value of the code point, then uses a numeric cast if needed": `'€'` is `0x20ac`, and `as u8` truncates that to `0xac`, which isn't `€` or anything to do with it.
- Only a `u8` casts to a `char`: `97u8 as char` is `'a'`. Every `u8` is a code point, `0` to `255`; a `u32` might not be.
- A fieldless enum casts to its discriminant: `Red` is 0, `Green` was set to 10, and `Blue` follows it, 11.
- `&x as *const i32` is a raw pointer, `as usize` its address, and `as *const u8` the same address as another pointer type.
- `*const [u16]` to `*const [u8]` keeps the metadata as it is: the length is 3, in elements of the new type, so `narrow` covers 3 bytes of the 6. A pointer cast doesn't convert lengths.

Some casts aren't allowed at all:

```console runnable
$ cat src/main.rs
fn main() {
    let a = 65u32 as char;
    let b = 3.7f64 as bool;
    let c = "12" as i32;
    println!("{a} {b} {c}");
}
$ cargo build -q
error[E0604]: only `u8` can be cast as `char`, not `u32`
 --> src/main.rs:2:13
  |
2 |     let a = 65u32 as char;
  |             ^^^^^^^^^^^^^ invalid cast
  |
help: consider using `char::from_u32` instead
  |
2 -     let a = 65u32 as char;
2 +     let a = char::from_u32(65u32);
  |

error[E0054]: cannot cast `f64` as `bool`
 --> src/main.rs:3:13
  |
3 |     let b = 3.7f64 as bool;
  |             ^^^^^^^^^^^^^^
  |
help: compare with zero instead
  |
3 -     let b = 3.7f64 as bool;
3 +     let b = 3.7f64 != 0;
  |

error[E0606]: casting `&'static str` as `i32` is invalid
 --> src/main.rs:4:13
  |
4 |     let c = "12" as i32;
  |             ^^^^^^^^^^^
  |
  = help: cast through a raw pointer first

Some errors have detailed explanations: E0054, E0604, E0606.
For more information about an error, try `rustc --explain E0054`.
error: could not compile `conversions` (bin "conversions") due to 3 previous errors
```

- E0604: "only `u8` can be cast as `char`, not `u32`". `char::from_u32` is the conversion that can say no.
- E0054: there's no cast to `bool`. `x != 0.0` says what's meant.
- E0606: a `&str` isn't a number. Parsing is `"12".parse::<i32>()`, which returns a `Result`.

## From and TryFrom

`From` is for conversions that can't fail and lose nothing. Its documentation lists when to implement it: "The conversion is infallible", "The conversion is lossless", "The conversion is value-preserving", and "The conversion is obvious". `i64: From<i32>` exists; `u8: From<i32>` doesn't, since most `i32`s aren't `u8`s. For those there's `TryFrom`: "Simple and safe type conversions that may fail in a controlled way under some circumstances."

```console runnable
$ cat src/main.rs
fn main() {
    let big = 300i32;
    println!("big as u8:          {}", big as u8);
    println!("u8::try_from(big):  {:?}", u8::try_from(big));
    println!("u8::try_from(200):  {:?}", u8::try_from(200i32));
    println!("i64::from(big):     {}", i64::from(big));
    println!("char::from_u32(0x20ac): {:?}", char::from_u32(0x20ac));
    println!("char::from_u32(0xd800): {:?}", char::from_u32(0xd800));
    let wide: u64 = 70_000;
    let narrow: Result<u16, _> = wide.try_into();
    println!("70_000u64 into u16: {narrow:?}");
}
$ cargo run -q
big as u8:          44
u8::try_from(big):  Err(TryFromIntError(PosOverflow))
u8::try_from(200):  Ok(200)
i64::from(big):     300
char::from_u32(0x20ac): Some('€')
char::from_u32(0xd800): None
70_000u64 into u16: Err(TryFromIntError(PosOverflow))
```

- `big as u8` is 44, 300 truncated. `u8::try_from(big)` is `Err(TryFromIntError(PosOverflow))`: 300 isn't a `u8`, and the error says why, too big for it. `u8::try_from(200i32)` is `Ok(200)`.
- `i64::from(big)` is 300: every `i32` is an `i64`.
- `char::from_u32(0x20ac)` is `Some('€')`, and `0xd800` is `None`: the code points from `0xd800` to `0xdfff` are reserved for UTF-16, and aren't `char`s.
- `wide.try_into()` is `TryFrom` the other way round: `TryInto<u16>` for `u64`. `TryFrom<T> for U` gives `TryInto<U> for T`, as `From` gives `Into`.

`-1i8 as u8` is lossless, as the `From` documentation points out, since `as i8` gets the -1 back. But there's no `u8: From<i8>`: "-1 and 255 are different conceptual values (despite being identical bit patterns technically)". Value-preserving is the stricter rule.

This lesson's first task replaces casts with `From` and `TryFrom`, and the second writes them for a type of its own.

## transmute

`std::mem::transmute` "Reinterprets the bits of a value of one type as another type":

```console runnable
$ cat src/main.rs
fn main() {
    let x = 1.5f32;
    let bits: u32 = unsafe { std::mem::transmute(x) };
    println!("transmute 1.5f32: {bits:#010x}");
    println!("1.5f32.to_bits(): {:#010x}", x.to_bits());
    println!("f32::from_bits:   {}", f32::from_bits(0x3fc0_0000));

    let bytes = [0x78u8, 0x56, 0x34, 0x12];
    let n: u32 = unsafe { std::mem::transmute(bytes) };
    println!("transmute [78 56 34 12]: {n:#x}");
    println!("u32::from_le_bytes:      {:#x}", u32::from_le_bytes(bytes));
}
$ cargo run -q
warning: unnecessary transmute
 --> src/main.rs:3:30
  |
3 |     let bits: u32 = unsafe { std::mem::transmute(x) };
  |                              ^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unnecessary_transmutes)]` on by default
help: replace this with
  |
3 -     let bits: u32 = unsafe { std::mem::transmute(x) };
3 +     let bits: u32 = unsafe { f32::to_bits(x) };
  |

warning: unnecessary transmute
 --> src/main.rs:9:27
  |
9 |     let n: u32 = unsafe { std::mem::transmute(bytes) };
  |                           ^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = help: there's also `from_le_bytes` and `from_be_bytes` if you expect a particular byte order
help: replace this with
  |
9 -     let n: u32 = unsafe { std::mem::transmute(bytes) };
9 +     let n: u32 = unsafe { u32::from_ne_bytes(bytes) };
  |

transmute 1.5f32: 0x3fc00000
1.5f32.to_bits(): 0x3fc00000
f32::from_bits:   1.5
transmute [78 56 34 12]: 0x12345678
u32::from_le_bytes:      0x12345678
```

- `transmute(1.5f32)` as a `u32` is `0x3fc00000`, the float's bits. `1.5f32.to_bits()` is the same, and safe: lesson 7 reads these bits.
- `transmute` of the bytes `[0x78, 0x56, 0x34, 0x12]` is `0x12345678`: this processor keeps the low byte first. `u32::from_le_bytes` gives the same, safely, and on every processor, since it says which byte comes first.
- The compiler warns about both: `unnecessary_transmutes`, with the safe function to call instead, `f32::to_bits` and `u32::from_ne_bytes`, and a reminder that `from_le_bytes` and `from_be_bytes` name the byte order.

The sizes must match, and the compiler checks:

```console runnable
$ cat src/main.rs
fn main() {
    let small = 7u16;
    let big: u32 = unsafe { std::mem::transmute(small) };
    println!("{big}");
}
$ cargo build -q
error[E0512]: cannot transmute between types of different sizes, or dependently-sized types
 --> src/main.rs:3:29
  |
3 |     let big: u32 = unsafe { std::mem::transmute(small) };
  |                             ^^^^^^^^^^^^^^^^^^^
  |
  = note: source type: `u16` (16 bits)
  = note: target type: `u32` (32 bits)

For more information about this error, try `rustc --explain E0512`.
error: could not compile `conversions` (bin "conversions") due to 1 previous error
```

- E0512: a `u16` is 16 bits and a `u32` 32. "Both types must have the same size. Compilation will fail if this is not guaranteed."

The size is the only thing it checks. "Both the argument and the result must be valid at their given type. Violating this condition leads to undefined behavior." A `bool` from a byte that's 2, a `char` from `0xd800`, a reference from 0, an enum from a number that's no variant: each compiles, and each is undefined behavior. `transmute`'s documentation has a section of "Alternatives", and most uses have one: `to_bits` and `from_bits` for floats, `from_le_bytes` and its siblings for bytes, `as` for pointers, and `TryFrom` for enums.

## Check yourself

```quiz
id: site
question: "`let shared = &mut number;` makes `shared` a `&mut i32`. What makes it a `&i32` instead?"
options:
  - text: "Writing the type: `let shared: &i32 = &mut number;`, a coercion site"
    correct: true
  - text: "Nothing: `&mut` never coerces to `&`"
    why: "\"&mut T to &T\" is the first coercion in the Reference's list. It needs a site with a type to coerce to."
  - text: "Using `shared` only to read"
    why: "Coercions don't come from how a value is used later. A `let` is a site only \"where an explicit type is given\"."
explain: "The sites are places where the type is written, or follows from one that is, without inference."
```

```quiz
id: trait-match
question: "`impl Shout for &str` exists, and `fn loud<T: Shout>(value: T)`. Why does `loud(&name)`, with `name: String`, fail?"
options:
  - text: "`T` is inferred as `&String`, and coercions aren't made to satisfy a trait bound"
    correct: true
  - text: "`&String` can't coerce to `&str`"
    why: "It can, by deref: `length(&owned)` did it. Here there's no target type, since `T` is whatever the argument is."
  - text: "A `String` can't be borrowed in a call to a generic function"
    why: "It can. The bound fails: `&String` doesn't implement `Shout`."
explain: "The Rustonomicon: \"we do not perform coercions when matching traits\". `loud(name.as_str())` compiled."
```

```quiz
id: fn-item
question: "`let item = add_one;` measured 0 bytes, and `let pointer: fn(i32) -> i32 = add_one;` 8. Why?"
options:
  - text: "`item`'s type is `add_one`'s own function item type, which names the function; a `fn` pointer stores its address"
    correct: true
  - text: "The compiler optimized `item` away because it was never called"
    why: "Sizes are about types, not use. Every function item type is zero-sized."
  - text: "A function item is inlined, and a pointer isn't"
    why: "Either may be inlined. The difference is the type: one function, or any function with that signature."
explain: "The coercion \"Function item types to fn pointers\" is what turns one into the other."
```

```quiz
id: closure-pointer
question: "Which closure can coerce to `fn(i32) -> i32`?"
options:
  - text: "`|x: i32| x + 3`"
    correct: true
  - text: "`|x: i32| x + offset`, where `offset` is a local `i32`"
    why: "It captures `offset`, by reference: 8 bytes, which a function pointer has nowhere to keep."
  - text: "Both: closures always coerce to function pointers"
    why: "Only those that capture nothing."
explain: "`from_closure(1)` was 4."
```

```quiz
id: dot
question: "`Foo` has an inherent `fn bar(&mut self)`, and implements a trait with `fn bar(&self)`. What does `f.bar()` call, with `let mut f = Foo {};`?"
options:
  - text: "The trait's `bar`: receivers are tried as `&Foo` before `&mut Foo`, and it's found first"
    correct: true
  - text: "The inherent `bar`: inherent methods always win"
    why: "They win at the same receiver type. Here the trait's method is found at `&Foo`, an earlier step than `&mut Foo`."
  - text: "It's an error: two methods named `bar`"
    why: "It compiled and printed \"In trait impl!\". The lookup stops at the first receiver type that has a `bar`."
explain: "`Foo::bar(&mut f)` calls the inherent method."
```

```quiz
id: truncate
question: "What's `1234u16 as u8`?"
options:
  - text: "210, the low byte of `0x04d2`"
    correct: true
  - text: "255, the largest `u8`"
    why: "Integer casts don't saturate; float-to-integer casts do. \"Casting from a larger integer to a smaller integer (e.g. u32 -> u8) will truncate\"."
  - text: "A panic in debug builds"
    why: "`as` never panics, in any build."
explain: "`u8::try_from(1234u16)` is the conversion that says it doesn't fit."
```

```quiz
id: float-cast
question: "What's `f32::NAN as i32`, and `1e15f32 as i32`?"
options:
  - text: "0, and `i32::MAX`"
    correct: true
  - text: "A panic for both"
    why: "Casts never fail. \"NaN will return 0\", and values too large \"saturate to the maximum value of the integer type\"."
  - text: "Whatever the low 32 bits of the float are"
    why: "That's an integer cast's truncation. A float cast rounds toward zero, and saturates."
explain: "`-1.0f64 as u8` saturated to 0 the same way."
```

```quiz
id: char-cast
question: "What's `'€' as u8`?"
options:
  - text: "`0xac`, the low byte of the code point `0x20ac`"
    correct: true
  - text: "A compile error: `€` doesn't fit in a `u8`"
    why: "It compiled. A `char` casts to its code point, \"then uses a numeric cast if needed\", which truncates."
  - text: "`0xe2`, the first byte of `€` in UTF-8"
    why: "A cast works on the code point, not on the UTF-8 bytes."
explain: "`u8::try_from('€')` is the conversion that refuses."
```

```quiz
id: from-rule
question: "`-1i8 as u8` is lossless: `as i8` gets the -1 back. Why is there no `u8: From<i8>`?"
options:
  - text: "`From` must be value-preserving, and -1 and 255 are different values"
    correct: true
  - text: "`From` can't be implemented between primitive types"
    why: "`i64: From<i32>` is one."
  - text: "It would need `unsafe`"
    why: "The bits don't change, so it wouldn't. The rule is about meaning: \"-1 and 255 are different conceptual values\"."
explain: "`u8::try_from(-1i8)` is an error, which is the honest answer."
```

```quiz
id: transmute
question: "Which is undefined behavior?"
options:
  - text: "`transmute::<u8, bool>(2)`"
    correct: true
  - text: "`transmute::<f32, u32>(1.5)`"
    why: "Every bit pattern is a valid `u32`, so it's defined, and `1.5f32.to_bits()` does it safely."
  - text: "`transmute::<u16, u32>(7)`"
    why: "That doesn't compile at all: E0512, different sizes."
explain: "\"Both the argument and the result must be valid at their given type.\" A `bool` is 0 or 1."
```

## Practice

```task
id: no-silent-casts
title: Casts that can't lose a value
goal: |
  `~/lab/no-silent-casts` is a library of three functions written with `as`, and each gives a wrong answer, or panics, for some inputs:

  - `to_port(n)` is to give the port number `n`, or `None` when `n` isn't one: ports are 0 to 65535. `to_port(65_536)` gives `Some(0)`.
  - `percent(part, whole)` is to give `part` as a whole percentage of `whole`, rounded down, or `None` when `whole` is 0 or the percentage doesn't fit a `u8`. `percent(300, 100)` gives `Some(44)`, and `percent(u64::MAX, u64::MAX)` panics on an overflow.
  - `average(values)` is to give the average of the values, rounded toward zero, or `None` for no values. The average of `[i32::MAX, i32::MAX]` panics on an overflow, and of `[]` on a division by zero.

  Rewrite them with no `as` casts between integers: use `From` where a conversion can't fail, and `TryFrom` where it can.
hints:
  - "`u16::try_from(n).ok()` is `Some` when `n` fits a `u16`, and `None` when it doesn't."
  - "`part * 100` overflows a `u64`. `u128::from(part) * 100` can't, and `checked_div` gives `None` for a division by 0."
  - "Sum the `i32`s as `i64`s: `values.iter().map(|&v| i64::from(v)).sum::<i64>()`. A slice's `len()` is a `usize`, which `i64::try_from` converts."
folder: /home/learner/lab/no-silent-casts
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/no-silent-casts/Cargo.toml ]; then
    pkg /home/learner/lab/no-silent-casts
    cat > /home/learner/lab/no-silent-casts/src/lib.rs <<'RS'
  /// The port number `n`, or `None` when `n` isn't one: ports are 0 to 65535.
  pub fn to_port(n: i64) -> Option<u16> {
      Some(n as u16)
  }

  /// `part` as a whole percentage of `whole`, rounded down, or `None` when `whole` is 0 or the
  /// percentage doesn't fit a `u8`.
  pub fn percent(part: u64, whole: u64) -> Option<u8> {
      Some((part * 100 / whole) as u8)
  }

  /// The average of `values`, rounded toward zero, or `None` for no values.
  pub fn average(values: &[i32]) -> Option<i32> {
      let sum: i32 = values.iter().sum();
      Some(sum / values.len() as i32)
  }
  RS
  fi
checks:
  - name: to_port, percent and average are right at the edges
    run: |
      sy-test /home/learner/lab/no-silent-casts <<'RS'
      use no_silent_casts::{average, percent, to_port};

      #[test]
      fn ports() {
          assert_eq!(to_port(80), Some(80));
          assert_eq!(to_port(0), Some(0));
          assert_eq!(to_port(65_535), Some(65_535));
          assert_eq!(to_port(65_536), None);
          assert_eq!(to_port(-1), None);
          assert_eq!(to_port(i64::MIN), None);
      }

      #[test]
      fn percents() {
          assert_eq!(percent(1, 3), Some(33));
          assert_eq!(percent(255, 100), Some(255));
          assert_eq!(percent(256, 100), None);
          assert_eq!(percent(300, 100), None);
          assert_eq!(percent(5, 0), None);
          assert_eq!(percent(u64::MAX, u64::MAX), Some(100));
      }

      #[test]
      fn averages() {
          assert_eq!(average(&[]), None);
          assert_eq!(average(&[4, 6, 11]), Some(7));
          assert_eq!(average(&[-3, 2]), Some(0));
          assert_eq!(average(&[-7, -2]), Some(-4));
          assert_eq!(average(&[i32::MAX, i32::MAX]), Some(i32::MAX));
          assert_eq!(average(&[i32::MIN, i32::MIN, i32::MIN]), Some(i32::MIN));
      }
      RS
    expect: ok
    timeout: 120
  - name: No as casts between integers
    run: |
      grep -c -E '\bas (u|i)(8|16|32|64|128|size)\b' /home/learner/lab/no-silent-casts/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/no-silent-casts
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/no-silent-casts
  cat > src/lib.rs <<'RS'
  /// The port number `n`, or `None` when `n` isn't one: ports are 0 to 65535.
  pub fn to_port(n: i64) -> Option<u16> {
      u16::try_from(n).ok()
  }

  /// `part` as a whole percentage of `whole`, rounded down, or `None` when `whole` is 0 or the
  /// percentage doesn't fit a `u8`.
  pub fn percent(part: u64, whole: u64) -> Option<u8> {
      let percent = (u128::from(part) * 100).checked_div(u128::from(whole))?;
      u8::try_from(percent).ok()
  }

  /// The average of `values`, rounded toward zero, or `None` for no values.
  pub fn average(values: &[i32]) -> Option<i32> {
      let sum: i64 = values.iter().map(|&v| i64::from(v)).sum();
      let len = i64::try_from(values.len()).ok()?;
      i32::try_from(sum.checked_div(len)?).ok()
  }
  RS
  cargo build
```

```task
id: rgb
title: From and TryFrom for a color
goal: |
  `~/lab/rgb` is a library with `Rgb`, a color of three bytes, and the conversions it's to have, as `todo!()`s:

  - `From<[u8; 3]>`: `[r, g, b]` is that color;
  - `From<Rgb>` for `u32`: the color as `0xRRGGBB`, so `Rgb { r: 0x12, g: 0x34, b: 0x56 }` is `0x123456`;
  - `TryFrom<u32>`: back from `0xRRGGBB`, or the number itself as the error when it's over `0xFFFFFF`.

  Write them. A `From` gives `Into` for free, so `let n: u32 = color.into();` works too, and so does `try_into` for `TryFrom`.
hints:
  - "`u32::from(color.r) << 16` puts the red byte in bits 16 to 23. Combine the three with `|`."
  - "`(n >> 8) as u8` keeps the lowest 8 bits of `n >> 8`: a truncating cast is what's wanted here. `u8::try_from((n >> 8) & 0xff).unwrap()` says the same without `as`."
  - "`u32::to_be_bytes` gives `[0, r, g, b]` for `0x00RRGGBB`, and `u32::from_be_bytes([0, r, g, b])` goes back."
folder: /home/learner/lab/rgb
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/rgb/Cargo.toml ]; then
    pkg /home/learner/lab/rgb
    cat > /home/learner/lab/rgb/src/lib.rs <<'RS'
  /// A color, as its red, green and blue bytes.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Rgb {
      pub r: u8,
      pub g: u8,
      pub b: u8,
  }

  impl From<[u8; 3]> for Rgb {
      /// `[r, g, b]`.
      fn from(bytes: [u8; 3]) -> Rgb {
          todo!("the color {bytes:?}")
      }
  }

  impl From<Rgb> for u32 {
      /// The color as `0xRRGGBB`.
      fn from(color: Rgb) -> u32 {
          todo!("{color:?} as a number")
      }
  }

  impl TryFrom<u32> for Rgb {
      type Error = u32;

      /// The color `0xRRGGBB`, or `n` back when it's over `0xFFFFFF`.
      fn try_from(n: u32) -> Result<Rgb, u32> {
          todo!("the color {n:#x}")
      }
  }
  RS
  fi
checks:
  - name: The three conversions, and back
    run: |
      sy-test /home/learner/lab/rgb <<'RS'
      use rgb::Rgb;

      #[test]
      fn from_bytes() {
          assert_eq!(Rgb::from([0x12, 0x34, 0x56]), Rgb { r: 0x12, g: 0x34, b: 0x56 });
          let white: Rgb = [255, 255, 255].into();
          assert_eq!(white, Rgb { r: 255, g: 255, b: 255 });
      }

      #[test]
      fn to_number() {
          assert_eq!(u32::from(Rgb { r: 0x12, g: 0x34, b: 0x56 }), 0x12_3456);
          let n: u32 = Rgb { r: 0xff, g: 0, b: 1 }.into();
          assert_eq!(n, 0xff_0001);
      }

      #[test]
      fn from_number() {
          assert_eq!(Rgb::try_from(0xab_cdef), Ok(Rgb { r: 0xab, g: 0xcd, b: 0xef }));
          assert_eq!(Rgb::try_from(0x100_0000), Err(0x100_0000));
          assert_eq!(Rgb::try_from(u32::MAX), Err(u32::MAX));
          let black: Result<Rgb, u32> = 0.try_into();
          assert_eq!(black, Ok(Rgb { r: 0, g: 0, b: 0 }));
      }

      #[test]
      fn round_trips() {
          for n in (0..=0xff_ffffu32).step_by(4_093) {
              let color = Rgb::try_from(n).unwrap();
              assert_eq!(u32::from(color), n);
              assert_eq!(Rgb::from([color.r, color.g, color.b]), color);
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/rgb
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/rgb
  cat > src/lib.rs <<'RS'
  /// A color, as its red, green and blue bytes.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Rgb {
      pub r: u8,
      pub g: u8,
      pub b: u8,
  }

  impl From<[u8; 3]> for Rgb {
      /// `[r, g, b]`.
      fn from(bytes: [u8; 3]) -> Rgb {
          let [r, g, b] = bytes;
          Rgb { r, g, b }
      }
  }

  impl From<Rgb> for u32 {
      /// The color as `0xRRGGBB`.
      fn from(color: Rgb) -> u32 {
          u32::from_be_bytes([0, color.r, color.g, color.b])
      }
  }

  impl TryFrom<u32> for Rgb {
      type Error = u32;

      /// The color `0xRRGGBB`, or `n` back when it's over `0xFFFFFF`.
      fn try_from(n: u32) -> Result<Rgb, u32> {
          match n.to_be_bytes() {
              [0, r, g, b] => Ok(Rgb { r, g, b }),
              _ => Err(n),
          }
      }
  }
  RS
  cargo build
```
