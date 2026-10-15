---
id: dsts-and-fat-pointers
title: "DSTs and fat pointers"
summary: "A `str`, a slice or a `dyn Trait` has no size the compiler knows, so it's only ever used behind a pointer, and that pointer is twice as wide: a fat pointer, with a length or a vtable beside the address. This lesson measures fat pointers, takes a slice's pointer and length apart, and finds the size of a value from its metadata with `size_of_val`. It meets the implicit `Sized` bound on every type parameter, removes it with `?Sized`, sees why a local can't be unsized, and makes a struct of its own that ends in a slice."
minutes: 40
objectives:
  - "Name the dynamically sized types, and say what a pointer to each holds besides the address"
  - "Measure thin and fat pointers, and a DST's size with `size_of_val`"
  - "Explain the implicit `Sized` bound, and write a generic function that takes unsized values with `?Sized`"
  - "Build a struct whose last field is unsized, and make one with an unsizing coercion"
  - "Choose between `String` and `Box<str>`, and `Vec<T>` and `Box<[T]>`"
sources:
  - title: "The Rust Reference, Dynamically sized types"
    url: https://doc.rust-lang.org/reference/dynamically-sized-types.html
  - title: "The Rustonomicon, Exotically Sized Types"
    url: https://doc.rust-lang.org/nomicon/exotic-sizes.html
  - title: "std::marker::Sized"
    url: https://doc.rust-lang.org/std/marker/trait.Sized.html
  - title: "std::mem::size_of_val"
    url: https://doc.rust-lang.org/std/mem/fn.size_of_val.html
resources:
  - title: "Unsafe Code Guidelines, Layout of pointers"
    url: https://rust-lang.github.io/unsafe-code-guidelines/layout/pointers.html
    kind: article
    note: "What's known about the layout of references, raw pointers and boxes, thin and fat, and what the metadata of each kind of DST is."
---

## Types without a size

Lesson 1 met types that `size_of` can't measure: `[u16]` and `str`. The Reference calls them **dynamically sized types**: "A type with a size that is known only at run-time is called a dynamically sized type (DST) or, informally, an unsized type. Slices, trait objects, and str are examples of DSTs."

- A slice `[T]` is any number of `T`s, one after another.
- A `str` is any number of bytes of UTF-8.
- A trait object `dyn Trait` is a value of some type that implements `Trait`, which type only the value knows.
- A struct whose last field is one of these is a DST too.

A DST can't be a local variable, a function parameter or a return value, all of which need a size the compiler knows. It's always behind a pointer: `&[T]`, `&str`, `Box<dyn Trait>`, `Rc<str>`.

## Fat pointers

`~/lab/fat` is a binary. The pointers first:

```console runnable
$ cargo new fat
    Creating binary (application) `fat` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt::Debug;
use std::rc::Rc;

/// Prints the size of a type.
macro_rules! size {
    ($t:ty) => {
        println!("{:<18} {:>2}", stringify!($t), size_of::<$t>())
    };
}

fn main() {
    size!(&u8);
    size!(&[u8; 4]);
    size!(&[u8]);
    size!(&str);
    size!(&dyn Debug);
    size!(*const [u8]);
    size!(Box<[u8]>);
    size!(Box<dyn Fn()>);
    size!(Rc<str>);
    size!(&&[u8]);
}
$ cargo run -q
&u8                 8
&[u8; 4]            8
&[u8]              16
&str               16
&dyn Debug         16
*const [u8]        16
Box<[u8]>          16
Box<dyn Fn()>      16
Rc<str>            16
&&[u8]              8
```

- `&u8` and `&[u8; 4]` are 8 bytes: an address. The array's length, 4, is in its type.
- `&[u8]`, `&str`, `&dyn Debug`, `*const [u8]`, `Box<[u8]>`, `Box<dyn Fn()>` and `Rc<str>` are 16 bytes: an address and 8 more. A pointer to a DST is called a **fat pointer**, or a wide pointer; one to a sized type is thin.
- `&&[u8]` is 8 again: a reference to a fat pointer is a thin pointer, since the fat pointer is a sized value.

The Reference says what the extra half holds: "Pointer types to DSTs are sized but have twice the size of pointers to sized types, since they also store metadata":

- "Pointers to slices store the number of elements; pointers to str store the length in bytes."
- "Pointers to trait objects store a pointer to a vtable."
- "Pointers to a struct or tuple with an unsized tail store the same metadata as a pointer to that tail."

The type layout chapter adds that twice the size is how it is, not a promise: "Though you should not rely on this, all pointers to DSTs are currently twice the size of the size of usize and have the same alignment."

## A slice's two halves

A slice reference's two halves are its `as_ptr` and its `len`:

```console runnable
$ cat src/main.rs
fn main() {
    let numbers = [10u32, 20, 30, 40, 50];
    let all: &[u32] = &numbers;
    let middle = &numbers[1..4];
    for (name, slice) in [("all", all), ("middle", middle)] {
        println!(
            "{name:<6} ptr {:p}, len {}, {:?}",
            slice.as_ptr(),
            slice.len(),
            slice
        );
    }
    let rebuilt = std::ptr::slice_from_raw_parts(middle.as_ptr(), 2);
    let rebuilt = unsafe { &*rebuilt };
    println!("rebuilt from ptr and len 2: {rebuilt:?}");

    let text = "grüße";
    println!(
        "text: ptr {:p}, len {} bytes, {} chars",
        text.as_ptr(),
        text.len(),
        text.chars().count()
    );
}
$ cargo run -q
all    ptr 0xffffe436855c, len 5, [10, 20, 30, 40, 50]
middle ptr 0xffffe4368560, len 3, [20, 30, 40]
rebuilt from ptr and len 2: [20, 30]
text: ptr 0xaaaad566e16a, len 7 bytes, 5 chars
```

- `all` is the whole array: the array's address and 5.
- `middle`, `&numbers[1..4]`, points 4 bytes further, at `20`, with length 3. Slicing makes a new fat pointer into the same memory: nothing is copied.
- `std::ptr::slice_from_raw_parts(pointer, 2)` builds a `*const [u32]` from an address and a length, and `&*` turns it into a reference: `[20, 30]`. It's `unsafe`, since the compiler can't check that 2 elements are there.
- `text`'s length is 7, in bytes: `ü` and `ß` take 2 each. A `&str`'s metadata counts bytes, as the Reference said.

## The size of a value

A `Box<dyn Debug>` can hold a value of any type that implements `Debug`. The vtable, the table of the type's methods that a trait object's pointer carries, also holds the type's size and alignment. The Rustonomicon: "The runtime size of the pointee can be dynamically requested from the vtable." `size_of_val` and `align_of_val` read them:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

fn main() {
    let values: Vec<Box<dyn Debug>> = vec![
        Box::new(7u8),
        Box::new([1u64, 2, 3, 4]),
        Box::new(String::from("hi")),
        Box::new(()),
    ];
    for value in &values {
        println!(
            "{:<16} size_of_val {:>2}, align_of_val {}",
            format!("{value:?}"),
            size_of_val(&**value),
            align_of_val(&**value)
        );
    }
}
$ cargo run -q
7                size_of_val  1, align_of_val 1
[1, 2, 3, 4]     size_of_val 32, align_of_val 8
"hi"             size_of_val 24, align_of_val 8
()               size_of_val  0, align_of_val 1
```

- `&**value`: `*value` is the `Box`, `**value` the `dyn Debug` inside it, and `&**value` a `&dyn Debug`, the value itself rather than its box.
- `7u8` is 1 byte, the array of four `u64`s 32, the `String` 24, its pointer, capacity and length, and `()` 0.
- Each `Box` is 16 bytes, whatever it holds.
- `format!("{value:?}")` makes the `Debug` text a `String` first, so that `{:<16}` can pad it.

## The implicit Sized bound

A generic function that measures what it's given:

```console runnable
$ cat src/main.rs
fn bytes<T>(value: &T) -> usize {
    size_of_val(value)
}

fn main() {
    println!("{}", bytes(&5u64));
    println!("{}", bytes("hello"));
}
$ cargo build -q
error[E0277]: the size for values of type `str` cannot be known at compilation time
 --> src/main.rs:7:26
  |
7 |     println!("{}", bytes("hello"));
  |                    ----- ^^^^^^^ doesn't have a size known at compile-time
  |                    |
  |                    required by a bound introduced by this call
  |
  = help: the trait `Sized` is not implemented for `str`
note: required by an implicit `Sized` bound in `bytes`
 --> src/main.rs:1:10
  |
1 | fn bytes<T>(value: &T) -> usize {
  |          ^ required by the implicit `Sized` requirement on this type parameter in `bytes`
help: consider relaxing the implicit `Sized` restriction
  |
1 | fn bytes<T: ?Sized>(value: &T) -> usize {
  |           ++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `fat` (bin "fat") due to 1 previous error
```

- E0277 for `bytes("hello")`: "the size for values of type `str` cannot be known at compilation time". `T` would be `str`, and it can't.
- `T` was never declared `Sized`, but every type parameter is. `Sized`'s documentation: "All type parameters have an implicit bound of Sized. The special syntax ?Sized can be used to remove this bound if it's not appropriate."
- The compiler's help says the same: relax the implicit `Sized` restriction with `T: ?Sized`.

`?Sized` reads as "maybe sized": `T` may be sized or not.

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

fn bytes<T: ?Sized>(value: &T) -> usize {
    size_of_val(value)
}

fn main() {
    println!("u64:       {}", bytes(&5u64));
    println!("str:       {}", bytes("hello"));
    println!("[u16]:     {}", bytes(&[1u16, 2, 3][..]));
    let debug: &dyn Debug = &1.5f64;
    println!("dyn Debug: {}", bytes(debug));
}
$ cargo run -q
u64:       8
str:       5
[u16]:     6
dyn Debug: 8
```

- `bytes` takes a `&T`, and a reference to an unsized `T` is a fat pointer, so the function can take a `&str`, a `&[u16]` and a `&dyn Debug`.
- `size_of_val` is declared with `T: ?Sized` itself, which is why it could be called with this `T`.
- 5 for `"hello"`, 6 for three `u16`s, 8 for the `f64` behind the `dyn Debug`.
- `?Sized` only works where `T` stays behind a pointer: a function with `T: ?Sized` can't take a `T` by value.

Traits are the other way around: "Unlike with generic type parameters, Self: ?Sized is the default in trait definitions." That's why `impl Debug for str` exists, and `dyn Debug` can be used at all.

## Locals must be sized

Without a pointer, a DST can't be a value:

```console runnable
$ cat src/main.rs
fn main() {
    let text: str = *"hello";
    println!("{}", text.len());
}
$ cargo build -q
error[E0277]: the size for values of type `str` cannot be known at compilation time
 --> src/main.rs:2:9
  |
2 |     let text: str = *"hello";
  |         ^^^^ doesn't have a size known at compile-time
  |
  = help: the trait `Sized` is not implemented for `str`
  = note: all local variables must have a statically known size
help: consider borrowing here
  |
2 |     let text: &str = *"hello";
  |               +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `fat` (bin "fat") due to 1 previous error
```

- `*"hello"` is the `str` itself, and `let text: str` would put it in a local variable: E0277, with the note "all local variables must have a statically known size".
- The Reference: "Variables, function parameters, const items, and static items must be Sized." A local's space on the stack is set as the function is compiled.

## A struct that ends in a slice

"Structs may contain a DST as the last field; this makes the struct itself a DST." A header followed by data:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

/// A header followed by data of any size: `Packet<[u8]>` is a DST.
struct Packet<T: ?Sized> {
    kind: u8,
    data: T,
}

fn main() {
    let sized: Packet<[u8; 5]> = Packet {
        kind: 1,
        data: [1, 2, 3, 4, 5],
    };
    let packet: &Packet<[u8]> = &sized;
    println!("&Packet<[u8; 5]>: {} bytes", size_of::<&Packet<[u8; 5]>>());
    println!("&Packet<[u8]>:    {} bytes", size_of_val(&packet));
    println!(
        "kind {}, data {:?}, len {}",
        packet.kind,
        &packet.data,
        packet.data.len()
    );
    println!("the value: {} bytes", size_of_val(packet));

    let boxed: Box<Packet<dyn Debug>> = Box::new(Packet {
        kind: 2,
        data: String::from("hello"),
    });
    println!(
        "Box<Packet<dyn Debug>>: {} bytes, data {:?}",
        size_of_val(&boxed),
        &boxed.data
    );
}
$ cargo run -q
&Packet<[u8; 5]>: 8 bytes
&Packet<[u8]>:    16 bytes
kind 1, data [1, 2, 3, 4, 5], len 5
the value: 6 bytes
Box<Packet<dyn Debug>>: 16 bytes, data "hello"
```

- `Packet<T: ?Sized>` allows an unsized last field. Only the last field can be unsized: the others need offsets the compiler knows.
- There's no way to build a `Packet<[u8]>` directly. The Rustonomicon: "Currently the only properly supported way to create a custom DST is by making your type generic and performing an unsizing coercion". So `sized` is a `Packet<[u8; 5]>`, a sized type, and `&sized` coerces to `&Packet<[u8]>`, an **unsizing coercion**: the array's length, 5, moves from the type into the pointer.
- `&Packet<[u8; 5]>` is 8 bytes, a thin pointer, and `&Packet<[u8]>` 16, fat. Its metadata is the slice's length: "Pointers to a struct or tuple with an unsized tail store the same metadata as a pointer to that tail."
- `packet.data.len()` is 5, read from the pointer.
- The value is 6 bytes: `kind` and 5 bytes of data.
- `Box<Packet<dyn Debug>>` works the same way with a trait object: the `Box<Packet<String>>` coerces, and the box's metadata is `String`'s vtable.

This lesson's second task boxes records of different lengths this way, and keeps them in one `Vec`.

## Box<str> and String

A `String` can grow: it holds a pointer, a capacity and a length. A `Box<str>` can't, and holds a pointer and a length:

```console runnable
$ cat src/main.rs
fn main() {
    let mut name = String::with_capacity(16);
    name.push_str("ferris");
    println!(
        "String:   {} bytes, len {}, capacity {}",
        size_of_val(&name),
        name.len(),
        name.capacity()
    );
    let boxed: Box<str> = name.into_boxed_str();
    println!(
        "Box<str>: {} bytes, len {}",
        size_of_val(&boxed),
        boxed.len()
    );
}
$ cargo run -q
String:   24 bytes, len 6, capacity 16
Box<str>: 16 bytes, len 6
```

- The `String` is 24 bytes, with room for 16 bytes of text and 6 used.
- `into_boxed_str` gives a `Box<str>` of 16 bytes, and drops the spare capacity: the text is the 6 bytes and no more.
- `Box<[T]>` is to `Vec<T>` as `Box<str>` is to `String`. For text or data that's built once and never changes, the boxed form is 8 bytes smaller and holds no spare room, which matters when there are many of them.
- `Rc<str>` and `Arc<str>` are shared versions: one allocation for the text, with the counts beside it, behind a fat pointer.

## Check yourself

```quiz
id: which-dst
question: "Which of these is a dynamically sized type?"
options:
  - text: "`[u8]`"
    correct: true
  - text: "`[u8; 1024]`"
    why: "An array's length is part of its type, so its size is known: 1024 bytes."
  - text: "`&str`"
    why: "`&str` is a pointer, 16 bytes, and sized. The `str` it points to is the DST."
explain: "Slices, `str` and `dyn Trait` are the DSTs, and structs whose last field is one."
```

```quiz
id: metadata
question: "What does the second half of a `&dyn Debug` hold?"
options:
  - text: "A pointer to the vtable of the value's type"
    correct: true
  - text: "The value's size"
    why: "The size is in the vtable, where `size_of_val` reads it. The pointer holds the vtable's address."
  - text: "The number of elements"
    why: "That's a slice's metadata. A trait object's is a vtable pointer."
explain: "The Reference: \"Pointers to trait objects store a pointer to a vtable.\""
```

```quiz
id: str-len
question: "A `&str` points to \"grüße\". What's its length, the number in its metadata?"
options:
  - text: "7, the length in bytes"
    correct: true
  - text: "5, the number of characters"
    why: "`chars().count()` gave 5. The metadata of a pointer to `str` is \"the length in bytes\"."
  - text: "16, the size of the pointer"
    why: "That's the size of the `&str` itself, not the length it holds."
explain: "`ü` and `ß` each take 2 bytes in UTF-8."
```

```quiz
id: thin
question: "How big is a `&&[u8]` on a 64-bit machine?"
options:
  - text: "8 bytes: it points to a `&[u8]`, which is sized"
    correct: true
  - text: "16 bytes, like `&[u8]`"
    why: "Only a pointer to a DST is fat. A `&[u8]` is a sized value, 16 bytes, so a pointer to it is thin."
  - text: "32 bytes, a fat pointer to a fat pointer"
    why: "It measured 8."
explain: "Fat or thin depends on what's pointed to."
```

```quiz
id: implicit-sized
question: "`fn bytes<T>(value: &T) -> usize` rejects `bytes(\"hello\")`. Why?"
options:
  - text: "`T` has an implicit `Sized` bound, and `str` isn't `Sized`"
    correct: true
  - text: "A string literal can't be passed to a generic function"
    why: "With `T: ?Sized`, the same call compiled and returned 5."
  - text: "`size_of_val` can't measure a `str`"
    why: "It can: `size_of_val` takes `T: ?Sized`. The bound that failed was `bytes`'s own."
explain: "\"All type parameters have an implicit bound of Sized.\""
```

```quiz
id: maybe-sized-by-value
question: "Which signature compiles?"
options:
  - text: "`fn show<T: Debug + ?Sized>(value: &T)`"
    correct: true
  - text: "`fn show<T: Debug + ?Sized>(value: T)`"
    why: "A parameter must be sized, and `T` might not be. With `?Sized`, `T` has to stay behind a pointer."
  - text: "`fn show(value: str)`"
    why: "\"Variables, function parameters, const items, and static items must be Sized.\""
explain: "This lesson's first task takes `&T` with `T: Debug + ?Sized`."
```

```quiz
id: trait-self
question: "Why can `impl Debug for str` exist, when a type parameter can't be `str` without `?Sized`?"
options:
  - text: "In a trait, `Self` is `?Sized` by default"
    correct: true
  - text: "`str` is special-cased by the compiler"
    why: "Any DST can implement a trait. The Reference: \"Unlike with generic type parameters, Self: ?Sized is the default in trait definitions.\""
  - text: "`Debug` is implemented for `&str`, not `str`"
    why: "`format!(\"{:?}\", *\"x\")` would need the `str` itself, and `impl Debug for str` is in std."
explain: "That's also what lets `dyn Debug` exist."
```

```quiz
id: custom-dst
question: "How is a `&Packet<[u8]>` made, where `struct Packet<T: ?Sized> { kind: u8, data: T }`?"
options:
  - text: "Build a `Packet<[u8; 5]>`, and let `&` of it coerce to `&Packet<[u8]>`, moving the length into the pointer"
    correct: true
  - text: "`Packet { kind: 1, data: [1, 2, 3][..] }`"
    why: "That would put an unsized value in a struct expression: a field's value must be sized."
  - text: "It can't be: structs can't hold DSTs"
    why: "\"Structs may contain a DST as the last field; this makes the struct itself a DST.\""
explain: "The Rustonomicon: the only supported way is \"making your type generic and performing an unsizing coercion\"."
```

```quiz
id: boxed-str
question: "Why might a program keep a million names as `Box<str>` rather than `String`?"
options:
  - text: "Each is 8 bytes smaller, a pointer and a length with no capacity, and holds no spare room"
    correct: true
  - text: "A `Box<str>` can grow faster"
    why: "It can't grow at all: there's no capacity to grow into."
  - text: "`Box<str>` keeps the text on the stack"
    why: "The text is on the heap either way. The `Box<str>` itself is 16 bytes; a `String` is 24."
explain: "`into_boxed_str` drops the spare capacity, so the allocation holds the text and nothing else."
```

## Practice

```task
id: any-size
title: Functions for values of any size
goal: |
  `~/lab/any-size` is a library of two functions:

  - `describe(label, value)` gives a line with the label, the value's `Debug` text and the bytes the value takes, such as `list: [1, 2, 3] (6 bytes)` for `&[1u16, 2, 3][..]`. It gives the wrong size, and it doesn't take a `str`, a slice or a `dyn Debug` at all.
  - `largest(values)` is to give the value of `values` that takes the most bytes, the first of them on a tie, or `None` for no values. It's a `todo!()`.

  Make `describe` take values of any size, with the bytes each one takes, and write `largest`.
hints:
  - "A type parameter is `Sized` unless it says `?Sized`. `&T` with `T: ?Sized` is a fat pointer for a `str`, a slice or a `dyn`."
  - "`size_of::<T>()` needs a sized `T`. `size_of_val(value)` reads the size from the value, or from its pointer's metadata: the length or the vtable."
  - "`Iterator::max_by_key` gives the last of the largest on a tie. A loop that only replaces the best value when a size is strictly larger keeps the first."
folder: /home/learner/lab/any-size
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/any-size/Cargo.toml ]; then
    pkg /home/learner/lab/any-size
    cat > /home/learner/lab/any-size/src/lib.rs <<'RS'
  use std::fmt::Debug;

  /// A line describing `value`: its label, its `Debug` text and the bytes it takes.
  pub fn describe<T: Debug>(label: &str, value: &T) -> String {
      format!("{label}: {value:?} ({} bytes)", size_of::<&T>())
  }

  /// The value of `values` that takes the most bytes, the first of them on a tie, or `None` for no
  /// values.
  pub fn largest<'a>(values: &[&'a dyn Debug]) -> Option<&'a dyn Debug> {
      todo!("the largest of {} values", values.len())
  }
  RS
  fi
checks:
  - name: describe takes sized and unsized values
    run: |
      sy-test /home/learner/lab/any-size <<'RS'
      use any_size::describe;
      use std::fmt::Debug;

      #[test]
      fn sized() {
          assert_eq!(describe("n", &7u64), "n: 7 (8 bytes)");
          assert_eq!(describe("pair", &[1u8, 2]), "pair: [1, 2] (2 bytes)");
      }

      #[test]
      fn not_sized() {
          assert_eq!(describe("name", "héllo"), "name: \"héllo\" (6 bytes)");
          assert_eq!(describe("list", &[1u16, 2, 3][..]), "list: [1, 2, 3] (6 bytes)");
          let value: &dyn Debug = &5u32;
          assert_eq!(describe("dyn", value), "dyn: 5 (4 bytes)");
      }
      RS
    expect: ok
    timeout: 120
  - name: largest gives the first of the largest values
    run: |
      sy-test /home/learner/lab/any-size <<'RS'
      use any_size::largest;
      use std::fmt::Debug;

      #[test]
      fn largest_values() {
          let values: [&dyn Debug; 5] = [&[1u8, 2, 3], &4u16, &5u64, &[6u32, 7], &8u8];
          assert_eq!(format!("{:?}", largest(&values)), "Some(5)");
          assert_eq!(format!("{:?}", largest(&values[3..])), "Some([6, 7])");
          assert_eq!(format!("{:?}", largest(&values[4..])), "Some(8)");
          assert!(largest(&[]).is_none());
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/any-size
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/any-size
  cat > src/lib.rs <<'RS'
  use std::fmt::Debug;

  /// A line describing `value`: its label, its `Debug` text and the bytes it takes.
  pub fn describe<T: Debug + ?Sized>(label: &str, value: &T) -> String {
      format!("{label}: {value:?} ({} bytes)", size_of_val(value))
  }

  /// The value of `values` that takes the most bytes, the first of them on a tie, or `None` for no
  /// values.
  pub fn largest<'a>(values: &[&'a dyn Debug]) -> Option<&'a dyn Debug> {
      let mut best: Option<&'a dyn Debug> = None;
      for &value in values {
          if best.is_none_or(|b| size_of_val(value) > size_of_val(b)) {
              best = Some(value);
          }
      }
      best
  }
  RS
  cargo build
```

```task
id: records
title: A struct that ends in a slice
goal: |
  `~/lab/records` is a library with `Record`, an id followed by data. `Record<[u8]>` is a record whose data is a slice of bytes, so records of every length can be boxed and kept in one `Vec<Box<Record<[u8]>>>`: `record(id, data)` makes one from an array of any length. It doesn't build yet.

  Make it build, and write `checksum`: the id plus the sum of the data's bytes, as a `u32`.
hints:
  - "Read the error: `Record<T>` asks for a sized `T`, and `[u8]` isn't one. A struct's last field may be unsized when its parameter says `?Sized`."
  - "`Box::new(Record { id, data })` is a `Box<Record<[u8; N]>>`, and it coerces to `Box<Record<[u8]>>` as the function returns it: the length goes into the pointer."
  - "Sum the bytes as `u32`s, with `u32::from(b)`: their sum overflows a `u8`."
folder: /home/learner/lab/records
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/records/Cargo.toml ]; then
    pkg /home/learner/lab/records
    cat > /home/learner/lab/records/src/lib.rs <<'RS'
  /// A record: an id, followed by data. A `Record<[u8]>`'s data is a slice of bytes, whose length
  /// is only known at run time.
  pub struct Record<T> {
      pub id: u32,
      pub data: T,
  }

  /// A boxed record of `data`, whatever its length.
  pub fn record<const N: usize>(id: u32, data: [u8; N]) -> Box<Record<[u8]>> {
      Box::new(Record { id, data })
  }

  impl Record<[u8]> {
      /// The id plus the sum of the data's bytes.
      pub fn checksum(&self) -> u32 {
          todo!("the checksum of record {}", self.id)
      }
  }
  RS
  fi
checks:
  - name: Records of every length, and their checksums
    run: |
      sy-test /home/learner/lab/records <<'RS'
      use records::{Record, record};

      #[test]
      fn records() {
          let all: Vec<Box<Record<[u8]>>> = vec![record(1, [1, 2, 3]), record(2, []), record(3, [255; 10])];
          let lengths: Vec<usize> = all.iter().map(|r| r.data.len()).collect();
          assert_eq!(lengths, [3, 0, 10]);
          let sums: Vec<u32> = all.iter().map(|r| r.checksum()).collect();
          assert_eq!(sums, [7, 2, 2553]);
          assert_eq!(all[2].id, 3);
          assert_eq!(&all[0].data, &[1, 2, 3]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/records
  cat > src/lib.rs <<'RS'
  /// A record: an id, followed by data. A `Record<[u8]>`'s data is a slice of bytes, whose length
  /// is only known at run time.
  pub struct Record<T: ?Sized> {
      pub id: u32,
      pub data: T,
  }

  /// A boxed record of `data`, whatever its length.
  pub fn record<const N: usize>(id: u32, data: [u8; N]) -> Box<Record<[u8]>> {
      Box::new(Record { id, data })
  }

  impl Record<[u8]> {
      /// The id plus the sum of the data's bytes.
      pub fn checksum(&self) -> u32 {
          self.id + self.data.iter().map(|&b| u32::from(b)).sum::<u32>()
      }
  }
  RS
  cargo build
```
