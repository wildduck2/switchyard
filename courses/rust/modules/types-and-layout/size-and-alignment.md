---
id: size-and-alignment
title: "Size and alignment"
summary: "Every type has a size and an alignment, and this lesson measures them: `size_of` and `align_of` for types, `size_of_val` and `align_of_val` for values, including slices and `str`, whose size isn't known until there's a value. It finds the padding the compiler puts between fields to keep each one aligned, with `offset_of!`, and follows the Reference's algorithm for a `#[repr(C)]` struct, field by field. Then it sees a struct without `repr(C)` come out smaller, its fields reordered, and why the default representation guarantees almost nothing about where they go."
minutes: 40
objectives:
  - "Measure a type's size and alignment with `size_of` and `align_of`, and a value's with `size_of_val` and `align_of_val`"
  - "Say which sizes the language guarantees, which depend on the platform, and which it leaves unspecified"
  - "Find each field's offset with `offset_of!`, and the padding between and after the fields"
  - "Work out a `#[repr(C)]` struct's layout by hand, with the Reference's algorithm, and with `Layout::extend`"
  - "Explain why a struct without `repr(C)` can be smaller, and why its field order is the compiler's choice"
sources:
  - title: "The Rust Reference, Type layout"
    url: https://doc.rust-lang.org/reference/type-layout.html
  - title: "The Rustonomicon, repr(Rust)"
    url: https://doc.rust-lang.org/nomicon/repr-rust.html
  - title: "std::mem::size_of"
    url: https://doc.rust-lang.org/std/mem/fn.size_of.html
  - title: "std::mem::offset_of"
    url: https://doc.rust-lang.org/std/mem/macro.offset_of.html
  - title: "std::alloc::Layout"
    url: https://doc.rust-lang.org/std/alloc/struct.Layout.html
  - title: "std::prelude"
    url: https://doc.rust-lang.org/std/prelude/index.html
resources:
  - title: "The Rust Performance Book, Type Sizes"
    url: https://nnethercote.github.io/perf-book/type-sizes.html
    kind: article
    note: "Why the size of a type that's made often matters, how nightly rustc's `-Zprint-type-sizes` prints every type's layout with its padding, and ways to shrink a type."
---

## Two numbers for every type

Every value in a Rust program takes some bytes of memory, at some address. Two numbers describe this for a type, and the Reference defines both:

- The **alignment**: "A value of alignment n must only be stored at an address that is a multiple of n. For example, a value with an alignment of 2 must be stored at an even address, while a value with an alignment of 1 can be stored at any address. Alignment is measured in bytes, and must be at least 1, and always a power of 2."
- The **size**: "the offset in bytes between successive elements in an array with that item type including alignment padding. The size of a value is always a multiple of its alignment."

The processor is why alignment exists. Loading a 4-byte number from an address that's a multiple of 4 is one access, and many processors are slower at other addresses, or refuse them. So the compiler keeps every value at an address its alignment allows, and adds unused bytes, **padding**, where it has to.

This module is about how values sit in memory: this lesson measures sizes and alignments and finds the padding, and the next ones choose layouts with `repr`, put data in the bytes a type leaves unused, and look at types whose size isn't known until there's a value.

The lessons run on the sandbox's machine:

```console runnable
$ rustc -vV | grep host
host: aarch64-unknown-linux-gnu
```

- `aarch64-unknown-linux-gnu`: a 64-bit ARM processor, running Linux. Some of the numbers below depend on the platform, and the lesson says which.

## size_of and align_of

`~/lab/layout` is a binary that prints the size and alignment of a list of types:

```console runnable
$ cargo new layout
    Creating binary (application) `layout` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::any::type_name;

/// Prints T's name, size and alignment.
fn show<T>() {
    println!(
        "{:<10} size {:>2}  align {:>2}",
        type_name::<T>(),
        size_of::<T>(),
        align_of::<T>()
    );
}

fn main() {
    show::<bool>();
    show::<u8>();
    show::<u16>();
    show::<u32>();
    show::<u64>();
    show::<u128>();
    show::<usize>();
    show::<f32>();
    show::<f64>();
    show::<char>();
    show::<()>();
    show::<&u8>();
    show::<&u128>();
    show::<[u16; 3]>();
    show::<[u64; 0]>();
}
$ cargo run -q
bool       size  1  align  1
u8         size  1  align  1
u16        size  2  align  2
u32        size  4  align  4
u64        size  8  align  8
u128       size 16  align 16
usize      size  8  align  8
f32        size  4  align  4
f64        size  8  align  8
char       size  4  align  4
()         size  0  align  1
&u8        size  8  align  8
&u128      size  8  align  8
[u16; 3]   size  6  align  2
[u64; 0]   size  0  align  8
```

- `size_of::<T>()` and `align_of::<T>()` are in `std::mem`, and also in the prelude, so they need no `use`. The prelude's documentation lists "std::mem::{size_of, size_of_val}, to get the size of a type or value" and "std::mem::{align_of, align_of_val}, to get the alignment of a type or value".
- `type_name::<T>()`, from `std::any`, is the type's name as a string. Its documentation: "This is intended for diagnostic use. The exact contents and format of the string returned are not specified".
- `{:<10}` pads the name to 10 characters on the left, and `{:>2}` right-aligns a number in 2.

What the Reference guarantees, and what it leaves to the platform:

- `bool` and `u8` are 1 byte, `u16` 2, `u32` 4, `u64` 8 and `u128` 16, `f32` 4, `f64` 8 and `char` 4: these sizes are in the Reference's table, on every platform. `size_of`'s documentation says the same: "In general, the size of a type is not stable across compilations, but specific types such as primitives are."
- `usize` is 8 bytes here: the Reference says it's "big enough to contain every address on the target platform. For example, on a 32 bit target, this is 4 bytes, and on a 64 bit target, this is 8 bytes."
- Alignment is the platform's choice: "The alignment of primitives is platform-specific. In most cases, their alignment is equal to their size, but it may be less. In particular, i128 and u128 are often aligned to 4 or 8 bytes even though their size is 16, and on many 32-bit platforms, i64, u64, and f64 are only aligned to 4 bytes, not 8." Here every primitive's alignment is its size, `u128`'s 16 included.
- `()` has size 0: a value of it takes no bytes. Its alignment is still 1, since alignment is at least 1.
- `&u8` and `&u128` are both 8 bytes, the size of an address: "Pointers to sized types have the same size and alignment as usize." What a reference points to doesn't change its size.
- `[u16; 3]` is 6 bytes with alignment 2: "An array of [T; N] has a size of size_of::<T>() * N and the same alignment of T."
- `[u64; 0]` has size 0 and alignment 8. The Reference gives the same kind of example: "0 is considered a multiple of any alignment (for example, on some platforms, the type [u16; 0] has size 0 and alignment 2)."

## Types with no size

Some types have no size until there's a value. A slice `[u16]` is any number of `u16`s, and `str` is any number of bytes of UTF-8:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", size_of::<[u16]>());
    println!("{}", size_of::<str>());
}
$ cargo run -q
error[E0277]: the size for values of type `[u16]` cannot be known at compilation time
   --> src/main.rs:2:30
    |
  2 |     println!("{}", size_of::<[u16]>());
    |                              ^^^^^ doesn't have a size known at compile-time
    |
    = help: the trait `Sized` is not implemented for `[u16]`
note: required by an implicit `Sized` bound in `std::mem::size_of`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/mem/mod.rs:375:22
    |
375 | pub const fn size_of<T>() -> usize {
    |                      ^ required by the implicit `Sized` requirement on this type parameter in `size_of`

error[E0277]: the size for values of type `str` cannot be known at compilation time
   --> src/main.rs:3:30
    |
  3 |     println!("{}", size_of::<str>());
    |                              ^^^ doesn't have a size known at compile-time
    |
    = help: the trait `Sized` is not implemented for `str`
note: required by an implicit `Sized` bound in `std::mem::size_of`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/mem/mod.rs:375:22
    |
375 | pub const fn size_of<T>() -> usize {
    |                      ^ required by the implicit `Sized` requirement on this type parameter in `size_of`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `layout` (bin "layout") due to 2 previous errors
```

- E0277, "the size for values of type `[u16]` cannot be known at compilation time": `size_of` has a type parameter `T`, and a type parameter must be `Sized` unless it says otherwise.
- `size_of::<str>()` is the same error, for `str`. The Reference: "Types where all values have the same size and alignment, and both are known at compile time, implement the Sized trait and can be checked with the size_of and align_of functions. Types that are not Sized are known as dynamically sized types."

Lesson 4 of this module is about these types. To measure one, measure a value: `size_of_val` and `align_of_val` take a reference to a value, and work for slices and `str` too:

```console runnable
$ cat src/main.rs
fn main() {
    let numbers = [1u16, 2, 3];
    let tail: &[u16] = &numbers[1..];
    let text = "héllo";
    println!(
        "numbers: size {} align {}",
        size_of_val(&numbers),
        align_of_val(&numbers)
    );
    println!(
        "tail:    size {} align {}",
        size_of_val(tail),
        align_of_val(tail)
    );
    println!(
        "text:    size {} for {} chars",
        size_of_val(text),
        text.chars().count()
    );
    for (i, n) in numbers.iter().enumerate() {
        let address = (n as *const u16).addr();
        println!(
            "numbers[{i}] at {address:#x}, {address} % 2 = {}",
            address % 2
        );
    }
}
$ cargo run -q
numbers: size 6 align 2
tail:    size 4 align 2
text:    size 6 for 5 chars
numbers[0] at 0xffffd7e56a8a, 281474303879818 % 2 = 0
numbers[1] at 0xffffd7e56a8c, 281474303879820 % 2 = 0
numbers[2] at 0xffffd7e56a8e, 281474303879822 % 2 = 0
```

- `numbers` is a `[u16; 3]`, 6 bytes, as `size_of` said.
- `tail` is a `&[u16]` of the last two: `size_of_val` gives 4, the size of what it points to, which only the value knows. Its documentation: "when T has no statically-known size, e.g., a slice [T] or a trait object, then size_of_val can be used to get the dynamically-known size."
- `text` is 6 bytes for 5 characters: `é` takes 2 bytes in UTF-8, so a `str`'s size is its length in bytes, not in characters.
- Each element's address is even, as alignment 2 requires, and each is 2 more than the last: the size, the distance between successive elements. `.addr()` turns the pointer `n as *const u16` into its address, a `usize`.
- The addresses are on the stack, and they change from run to run. Only what's guaranteed, here that they're even, is worth checking.

## Padding between fields

A struct's fields are in its bytes, each at an **offset** from the start. `std::mem::offset_of!(Type, field)` gives a field's offset, and with the sizes it shows where the padding is. The same three fields, a `u8`, a `u32` and a `u16`, once with `#[repr(C)]` and once without:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::mem::offset_of;

#[repr(C)]
struct InOrder {
    a: u8,
    b: u32,
    c: u16,
}

struct Reordered {
    a: u8,
    b: u32,
    c: u16,
}

/// A map of `size` bytes: each field's letter on the bytes it takes, `.` on padding.
fn map(size: usize, fields: &[(char, usize, usize)]) -> String {
    let mut bytes = vec!['.'; size];
    for &(name, offset, len) in fields {
        bytes[offset..offset + len].fill(name);
    }
    bytes.into_iter().collect()
}

fn main() {
    let a = offset_of!(InOrder, a);
    let b = offset_of!(InOrder, b);
    let c = offset_of!(InOrder, c);
    let size = size_of::<InOrder>();
    let bytes = map(size, &[('a', a, 1), ('b', b, 4), ('c', c, 2)]);
    println!(
        "InOrder:   a at {a}, b at {b}, c at {c}; size {size:>2}, align {}  {bytes}",
        align_of::<InOrder>()
    );

    let a = offset_of!(Reordered, a);
    let b = offset_of!(Reordered, b);
    let c = offset_of!(Reordered, c);
    let size = size_of::<Reordered>();
    let bytes = map(size, &[('a', a, 1), ('b', b, 4), ('c', c, 2)]);
    println!(
        "Reordered: a at {a}, b at {b}, c at {c}; size {size:>2}, align {}  {bytes}",
        align_of::<Reordered>()
    );
}
$ cargo run -q
InOrder:   a at 0, b at 4, c at 8; size 12, align 4  a...bbbbcc..
Reordered: a at 6, b at 0, c at 4; size  8, align 4  bbbbcca.
```

- `#![allow(dead_code)]` keeps the compiler quiet: the program reads the fields' offsets but never their values.
- `map` draws the struct's bytes: each field's letter on the bytes it takes, and `.` on the padding.
- `InOrder` has `#[repr(C)]`, and its fields are in the order they're declared. `a` takes byte 0. `b` is a `u32`, with alignment 4, so it can't start at 1: it starts at 4, and bytes 1 to 3 are padding. `c` follows at 8.
- 10 bytes of fields would leave the struct at size 10, which isn't a multiple of its alignment, 4. So it's 12, with 2 bytes of padding at the end. A struct's alignment is its most-aligned field's.
- `Reordered` has the same fields without `#[repr(C)]`, and it's 8 bytes: the compiler put `b` first, then `c`, then `a`, and only 1 byte is padding.

```diagram padding-layout
`InOrder`'s 12 bytes, fields in declaration order with 5 bytes of padding, against the 8 bytes the compiler chose for the same fields without `repr(C)`.
```

The padding at the end is there for arrays. Three `InOrder`s in an array:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(C)]
struct InOrder {
    a: u8,
    b: u32,
    c: u16,
}

fn main() {
    let items = [
        InOrder { a: 1, b: 2, c: 3 },
        InOrder { a: 4, b: 5, c: 6 },
        InOrder { a: 7, b: 8, c: 9 },
    ];
    println!("[InOrder; 3]: size {}", size_of_val(&items));
    let start = items.as_ptr().addr();
    for (i, item) in items.iter().enumerate() {
        let address = (item as *const InOrder).addr();
        println!("items[{i}] at {address:#x}, start + {}", address - start);
    }
}
$ cargo run -q
[InOrder; 3]: size 36
items[0] at 0xffffc355bd00, start + 0
items[1] at 0xffffc355bd0c, start + 12
items[2] at 0xffffc355bd18, start + 24
```

- 36 bytes, 3 times 12, and each element 12 bytes after the last. If the size were 10, the second element would start at 10, and its `b`, at offset 4, would be at 14, which isn't a multiple of 4. The trailing padding keeps every element's fields aligned.
- The addresses change from run to run; the distances between them don't.

## The C representation, by hand

`#[repr(C)]` makes the layout something you can work out, and the Reference gives the algorithm:

> Start with a current offset of 0 bytes.
>
> For each field in declaration order in the struct, first determine the size and alignment of the field. If the current offset is not a multiple of the field's alignment, then add padding bytes to the current offset until it is a multiple of the field's alignment. The offset for the field is what the current offset is now. Then increase the current offset by the size of the field.
>
> Finally, the size of the struct is the current offset rounded up to the nearest multiple of the struct's alignment.

For `InOrder`, with `a: u8`, `b: u32`, `c: u16`:

| Field | Size, alignment | Offset before | Padding | Offset | Offset after |
|---|---|---|---|---|---|
| `a` | 1, 1 | 0 | 0 | 0 | 1 |
| `b` | 4, 4 | 1 | 3 | 4 | 8 |
| `c` | 2, 2 | 8 | 0 | 8 | 10 |

The struct's alignment is 4, its largest field's, so its size is 10 rounded up to a multiple of 4: 12. That's what `offset_of!` and `size_of` measured.

The standard library does the same steps with `std::alloc::Layout`, a size and an alignment together, for code that allocates memory itself:

```console runnable
$ cat src/main.rs
use std::alloc::Layout;

fn main() {
    let a = Layout::new::<u8>();
    let (layout, b) = a.extend(Layout::new::<u32>()).unwrap();
    println!("after b: b at {b}, {layout:?}");
    let (layout, c) = layout.extend(Layout::new::<u16>()).unwrap();
    println!("after c: c at {c}, {layout:?}");
    println!("padded:  {:?}", layout.pad_to_align());
}
$ cargo run -q
after b: b at 4, Layout { size: 8, align: 4 (1 << 2) }
after c: c at 8, Layout { size: 10, align: 4 (1 << 2) }
padded:  Layout { size: 12, align: 4 (1 << 2) }
```

- `Layout::new::<u8>()` is `a`'s layout. `extend` adds a field after it, and returns the new layout and the field's offset: `b` at 4, and the struct so far is 8 bytes with alignment 4.
- Adding `c` gives offset 8, and a layout of 10 bytes: `extend` adds the padding before a field, but none at the end. Its documentation: "including any necessary padding to ensure that next will be properly aligned, but no trailing padding."
- `pad_to_align` rounds the size up to the alignment: 12, the size of `InOrder`. The documentation says to: "In order to match C representation layout repr(C), you should call pad_to_align after extending the layout with all fields. (There is no way to match the default Rust representation layout repr(Rust), as it is unspecified.)"
- A `Layout` prints its alignment as a power of 2 too: `align: 4 (1 << 2)`.

With `repr(C)` the order of the fields is yours, so you can choose an order with less padding. Largest alignment first leaves none between the fields:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::mem::offset_of;

#[repr(C)]
struct Tight {
    b: u32,
    c: u16,
    a: u8,
}

fn main() {
    println!(
        "Tight: b at {}, c at {}, a at {}; size {}, align {}",
        offset_of!(Tight, b),
        offset_of!(Tight, c),
        offset_of!(Tight, a),
        size_of::<Tight>(),
        align_of::<Tight>()
    );
}
$ cargo run -q
Tight: b at 0, c at 4, a at 6; size 8, align 4
```

- `b` at 0, `c` at 4, `a` at 6: the offsets after each field are 4, 6 and 7, each already a multiple of the next field's alignment. The size is 7 rounded up to 4's multiple: 8, with 1 byte of padding at the end, the same size the compiler found for `Reordered`.

## The Rust representation

Without a `repr` attribute a struct has the Rust representation, and the Reference guarantees very little about it. "The only data layout guarantees made by this representation are those required for soundness":

- "The offset of a field is divisible by that field's alignment."
- "The alignment of the type is at least the maximum alignment of its fields."
- For structs, "the fields do not overlap", but "The ordering does not have to be the same as the order in which the fields are specified in the declaration of the type."

"There are no other guarantees of data layout made by this representation." The order the compiler chose for `Reordered` was its choice in this build, and the Reference says "Type layout can be changed with each compilation." A program that depends on where a field of a `repr(Rust)` struct is, or on its size, depends on something that can change.

The Rustonomicon gives a reason the compiler needs this freedom, with a generic struct:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::mem::offset_of;

struct Foo<T, U> {
    count: u16,
    data1: T,
    data2: U,
}

#[repr(C)]
struct FooC<T, U> {
    count: u16,
    data1: T,
    data2: U,
}

macro_rules! offsets {
    ($t:ty) => {
        println!(
            "{:<15} size {:>2}: count at {}, data1 at {}, data2 at {}",
            stringify!($t),
            size_of::<$t>(),
            offset_of!($t, count),
            offset_of!($t, data1),
            offset_of!($t, data2)
        )
    };
}

fn main() {
    offsets!(FooC<u16, u32>);
    offsets!(FooC<u32, u16>);
    offsets!(Foo<u16, u32>);
    offsets!(Foo<u32, u16>);
}
$ cargo run -q
FooC<u16, u32>  size  8: count at 0, data1 at 2, data2 at 4
FooC<u32, u16>  size 12: count at 0, data1 at 4, data2 at 8
Foo<u16, u32>   size  8: count at 4, data1 at 6, data2 at 0
Foo<u32, u16>   size  8: count at 4, data1 at 0, data2 at 6
```

- `FooC` has `repr(C)`, and its two copies differ. `FooC<u16, u32>` needs no padding: `count` at 0, `data1` at 2, `data2` at 4, 8 bytes. `FooC<u32, u16>` puts `data1`, a `u32`, at 4, after 2 bytes of padding, and needs 2 more at the end: 12 bytes.
- `Foo` has the Rust representation, and both copies are 8 bytes: in `Foo<u32, u16>` the compiler moved `data1`, the `u32`, to the front.
- In `Foo<u16, u32>` it moved `data2`, the `u32`, to the front, though the declared order needed no padding. The compiler doesn't keep the declared order where it could: here it put the most-aligned field first in both.
- Each type made from a generic struct is laid out on its own, so one generic definition can have a different field order in each copy. The Rustonomicon: "An optimal use of space requires different monomorphizations to have different field orderings."
- `stringify!($t)` turns the type the macro was given back into text, for the label.

So `repr(C)` is for when the layout matters to something outside the compiler: a C library, a file format, a network packet, or code that reads a value's bytes. The Reference names both: "One purpose is for creating types that are interoperable with the C Language. The second purpose is to create types that you can soundly perform operations on that rely on data layout such as reinterpreting values as a different type." Everywhere else, the default lets the compiler save the space.

## Check yourself

```quiz
id: alignment
question: "A type's alignment is 4. Where can a value of it be stored?"
options:
  - text: "At any address that's a multiple of 4"
    correct: true
  - text: "At any address, with 4 bytes of padding before it"
    why: "Alignment restricts the address itself: \"A value of alignment n must only be stored at an address that is a multiple of n.\""
  - text: "Only at the start of a 4-byte block of memory that nothing else uses"
    why: "Other values can share the block: `InOrder`'s `c`, alignment 2, was at offset 8, in the same 12 bytes as `b`."
explain: "Alignment is always a power of 2, at least 1."
```

```quiz
id: guaranteed-size
question: "Which of these sizes is the same on every platform Rust supports?"
options:
  - text: "`size_of::<u64>()`, 8"
    correct: true
  - text: "`size_of::<usize>()`, 8"
    why: "`usize` is as big as an address: 4 bytes on a 32-bit target."
  - text: "`align_of::<u64>()`, 8"
    why: "The Reference: \"on many 32-bit platforms, i64, u64, and f64 are only aligned to 4 bytes, not 8.\""
explain: "The primitives' sizes are in the Reference's table. Their alignments are the platform's choice."
```

```quiz
id: zero-size
question: "`size_of::<[u64; 0]>()` was 0. What was `align_of::<[u64; 0]>()`?"
options:
  - text: "8, the alignment of `u64`"
    correct: true
  - text: "0, since there's nothing to align"
    why: "Alignment is at least 1. An array has the alignment of its element type, with any number of elements."
  - text: "1, the smallest alignment"
    why: "`()` has alignment 1. `[u64; 0]` keeps `u64`'s, and 0 is a multiple of any alignment."
explain: "The Reference gives `[u16; 0]` as an example: size 0 and alignment 2."
```

```quiz
id: size-of-slice
question: "`size_of::<[u16]>()` doesn't compile. How does a program find the size of the slice a `&[u16]` points to?"
options:
  - text: "`size_of_val(slice)`, which reads it from the value"
    correct: true
  - text: "`size_of::<&[u16]>()`"
    why: "That's the size of the reference, the same for every slice. The slice `tail` was 4 bytes, and another slice is another size."
  - text: "It can't: a slice's size isn't known"
    why: "It's not known at compile time. Each value knows its own: `size_of_val` takes a `&T` with `T: ?Sized`."
explain: "For a `str`, `size_of_val` is the length in bytes: 6 for the 5 characters of \"héllo\"."
```

```quiz
id: trailing-padding
question: "`InOrder`'s fields end at byte 10, and `size_of` said 12. Why the 2 bytes at the end?"
options:
  - text: "So that the size is a multiple of the alignment, 4, and every element of an array of them is aligned"
    correct: true
  - text: "So that another field can be added later without changing the size"
    why: "The size is the last field's end, rounded up to the struct's alignment, and nothing more."
  - text: "The memory allocator works in blocks of 4"
    why: "The size is the type's, wherever the value lives. In an array, the second `InOrder` started 12 bytes after the first, so its `b` was at 16, a multiple of 4."
explain: "The Reference defines the size as the distance between successive elements in an array, padding included."
```

```quiz
id: repr-c-order
question: "A `#[repr(C)]` struct has the fields `a: u8`, `b: u64`, `c: u8`, on this machine. What's its size?"
options:
  - text: "24"
    correct: true
  - text: "10"
    why: "That's the fields' bytes. `b` needs an offset that's a multiple of 8, so it's at 8, after 7 bytes of padding."
  - text: "16"
    why: "That's the size with the fields reordered, `b` first. `repr(C)` keeps the order: `a` at 0, `b` at 8, `c` at 16, and 17 rounds up to 24."
explain: "Declared `b`, `a`, `c`, the same fields are 16 bytes: 8, 1 and 1, rounded up to 8's multiple."
```

```quiz
id: repr-rust
question: "`Reordered`, without a `repr`, had `b` at offset 0 in this build. What does the Reference guarantee about it?"
options:
  - text: "That each field's offset is a multiple of its alignment and the fields don't overlap, not where any field is"
    correct: true
  - text: "That it stays at 0 as long as the struct's definition doesn't change"
    why: "\"Type layout can be changed with each compilation.\" The order is the compiler's choice each time."
  - text: "That the largest field always comes first"
    why: "That's what this compiler did here. The Reference: \"There are no other guarantees of data layout made by this representation.\""
explain: "`Layout::extend`'s documentation: there is \"no way to match the default Rust representation layout repr(Rust), as it is unspecified.\""
```

```quiz
id: generic-order
question: "Why can `Foo<u16, u32>` and `Foo<u32, u16>` have their fields in different orders?"
options:
  - text: "Each type made from a generic struct is laid out on its own, and the Rust representation lets the compiler pick each one's order"
    correct: true
  - text: "Generic structs are always reordered, and other structs never are"
    why: "`Reordered` isn't generic, and it was reordered too."
  - text: "They can't: both copies of a generic struct have one layout"
    why: "`Foo<u32, u16>` put `data1` first, and `Foo<u16, u32>` didn't need to. With `repr(C)`, the copies were 8 and 12 bytes."
explain: "The Rustonomicon: \"An optimal use of space requires different monomorphizations to have different field orderings.\""
```

```quiz
id: extend
question: "After `extend` has added the last field, why call `pad_to_align` on the `Layout`?"
options:
  - text: "`extend` adds padding before each field but none at the end, and `pad_to_align` rounds the size up to the alignment, as `repr(C)` does"
    correct: true
  - text: "To check that each field's offset is aligned"
    why: "`extend` already put each field at an aligned offset: `b` at 4, `c` at 8."
  - text: "To put the fields in the order with the least padding"
    why: "`Layout` never reorders. It follows the order of the `extend` calls, like `repr(C)` follows the declaration."
explain: "The layout was 10 bytes before `pad_to_align` and 12 after: `InOrder`'s size."
```

```command
id: host
question: "Some sizes and alignments depend on the platform. Print the compiler's version in detail, with the `host:` line that names the platform it builds for."
accept: [rustc -vV]
pattern: '^rustc (-vV|-Vv|-v -V|-V -v|--version --verbose|--verbose --version)$'
placeholder: rustc …
```

## Practice

```task
id: c-layout
title: The repr(C) algorithm
goal: |
  `~/lab/c-layout` is a library with a type, `CLayout`, for a struct's layout: each field's offset, in declaration order, and the struct's size and alignment. Its function, `c_layout`, is to work out the layout a `#[repr(C)]` struct gets from its fields, each given as its `(size, alignment)`, in declaration order. It's a `todo!()`.

  Write it, with the Reference's algorithm:

  - the struct's alignment is its most-aligned field's, or 1 with no fields;
  - each field goes at the first offset after the one before it that's a multiple of its alignment;
  - the size is where the last field ends, rounded up to a multiple of the struct's alignment.

  `c_layout(&[(1, 1), (4, 4), (2, 2)])`, the fields of the lesson's `InOrder`, is offsets `[0, 4, 8]`, size 12 and alignment 4. The checks compare it with `offset_of!`, `size_of` and `align_of` on real `#[repr(C)]` structs.
hints:
  - "The padding before a field is `(align - offset % align) % align`: 0 when `offset` is a multiple of `align` already."
  - "`fields.iter().map(|&(_, align)| align).max().unwrap_or(1)` is the struct's alignment."
  - "Round the size up after the last field with the same padding, using the struct's alignment. A field of size 0, such as `[u16; 0]`, takes no bytes, but its alignment still counts."
folder: /home/learner/lab/c-layout
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/c-layout/Cargo.toml ]; then
    pkg /home/learner/lab/c-layout
    cat > /home/learner/lab/c-layout/src/lib.rs <<'RS'
  /// The layout of a struct: each field's offset, in declaration order, and the struct's size and
  /// alignment, in bytes.
  #[derive(Debug, PartialEq)]
  pub struct CLayout {
      pub offsets: Vec<usize>,
      pub size: usize,
      pub align: usize,
  }

  /// The layout a `#[repr(C)]` struct gets from its fields, each given as its `(size, alignment)`,
  /// in declaration order.
  pub fn c_layout(fields: &[(usize, usize)]) -> CLayout {
      todo!("lay out {} fields", fields.len())
  }
  RS
  fi
checks:
  - name: c_layout matches real repr(C) structs
    run: |
      sy-test /home/learner/lab/c-layout <<'RS'
      #![allow(dead_code)]

      use c_layout::{CLayout, c_layout};
      use std::mem::offset_of;

      macro_rules! field {
          ($t:ty) => {
              (size_of::<$t>(), align_of::<$t>())
          };
      }

      #[repr(C)]
      struct InOrder {
          a: u8,
          b: u32,
          c: u16,
      }

      #[repr(C)]
      struct Mixed {
          flag: bool,
          id: u64,
          kind: u8,
          len: u32,
          crc: u16,
      }

      #[repr(C)]
      struct Tight {
          id: u64,
          len: u32,
          crc: u16,
          flag: bool,
          kind: u8,
      }

      #[test]
      fn in_order() {
          let fields = [field!(u8), field!(u32), field!(u16)];
          let expected = CLayout {
              offsets: vec![offset_of!(InOrder, a), offset_of!(InOrder, b), offset_of!(InOrder, c)],
              size: size_of::<InOrder>(),
              align: align_of::<InOrder>(),
          };
          assert_eq!(c_layout(&fields), expected);
      }

      #[test]
      fn mixed() {
          let fields = [field!(bool), field!(u64), field!(u8), field!(u32), field!(u16)];
          let offsets = vec![
              offset_of!(Mixed, flag),
              offset_of!(Mixed, id),
              offset_of!(Mixed, kind),
              offset_of!(Mixed, len),
              offset_of!(Mixed, crc),
          ];
          let expected = CLayout {
              offsets,
              size: size_of::<Mixed>(),
              align: align_of::<Mixed>(),
          };
          assert_eq!(c_layout(&fields), expected);
      }

      #[test]
      fn tight() {
          let fields = [field!(u64), field!(u32), field!(u16), field!(bool), field!(u8)];
          let layout = c_layout(&fields);
          assert_eq!(layout.offsets, [0, 8, 12, 14, 15]);
          assert_eq!((layout.size, layout.align), (size_of::<Tight>(), align_of::<Tight>()));
      }
      RS
    expect: ok
    timeout: 120
  - name: No fields, fields of size 0, and arrays
    run: |
      sy-test /home/learner/lab/c-layout <<'RS'
      #![allow(dead_code)]

      use c_layout::c_layout;
      use std::mem::offset_of;

      #[repr(C)]
      struct Empty {}

      #[repr(C)]
      struct Marker {
          tag: u8,
          none: [u16; 0],
      }

      #[repr(C)]
      struct Rgb {
          name: [u8; 3],
          value: u16,
          more: [u32; 2],
      }

      #[test]
      fn empty() {
          let layout = c_layout(&[]);
          assert!(layout.offsets.is_empty());
          assert_eq!((layout.size, layout.align), (size_of::<Empty>(), align_of::<Empty>()));
      }

      #[test]
      fn size_zero() {
          let none = (size_of::<[u16; 0]>(), align_of::<[u16; 0]>());
          let layout = c_layout(&[(1, 1), none]);
          assert_eq!(layout.offsets, [0, offset_of!(Marker, none)]);
          assert_eq!((layout.size, layout.align), (size_of::<Marker>(), align_of::<Marker>()));
      }

      #[test]
      fn arrays() {
          let layout = c_layout(&[(3, 1), (2, 2), (8, align_of::<u32>())]);
          let offsets = [offset_of!(Rgb, name), offset_of!(Rgb, value), offset_of!(Rgb, more)];
          assert_eq!(layout.offsets, offsets);
          assert_eq!((layout.size, layout.align), (size_of::<Rgb>(), align_of::<Rgb>()));
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/c-layout
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/c-layout
  cat > src/lib.rs <<'RS'
  /// The layout of a struct: each field's offset, in declaration order, and the struct's size and
  /// alignment, in bytes.
  #[derive(Debug, PartialEq)]
  pub struct CLayout {
      pub offsets: Vec<usize>,
      pub size: usize,
      pub align: usize,
  }

  /// The bytes to add to `offset` to make it a multiple of `align`.
  fn padding(offset: usize, align: usize) -> usize {
      (align - offset % align) % align
  }

  /// The layout a `#[repr(C)]` struct gets from its fields, each given as its `(size, alignment)`,
  /// in declaration order.
  pub fn c_layout(fields: &[(usize, usize)]) -> CLayout {
      let align = fields.iter().map(|&(_, align)| align).max().unwrap_or(1);
      let mut offset = 0;
      let mut offsets = Vec::new();
      for &(size, field_align) in fields {
          offset += padding(offset, field_align);
          offsets.push(offset);
          offset += size;
      }
      let size = offset + padding(offset, align);
      CLayout {
          offsets,
          size,
          align,
      }
  }
  RS
  cargo build
```

```task
id: shrink
title: A struct without padding
goal: |
  `~/lab/shrink` is a library with a `#[repr(C)]` struct, `Packet`, that's 32 bytes: its fields take 16, and the rest is padding.

  Reorder its fields so that `Packet` is 16 bytes, with no padding at all. Keep it `#[repr(C)]`, so that its layout stays fixed, and keep every field, with its name and type.
hints:
  - "Print `offset_of!(Packet, id)` and the others, or draw the bytes as the lesson's `map` did, to see where the padding is."
  - "Padding comes before a field whose alignment the offset doesn't meet. Put the most-aligned fields first, `u64`, then `u32`, then `u16`, and the one-byte fields last: each field then starts where the one before ended."
folder: /home/learner/lab/shrink
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shrink/Cargo.toml ]; then
    pkg /home/learner/lab/shrink
    cat > /home/learner/lab/shrink/src/lib.rs <<'RS'
  /// A packet's header. `#[repr(C)]` fixes its layout, so that it's the same in every build.
  #[repr(C)]
  pub struct Packet {
      pub flag: bool,
      pub id: u64,
      pub kind: u8,
      pub len: u32,
      pub crc: u16,
  }
  RS
  fi
checks:
  - name: Packet is 16 bytes, with every field and its type
    run: |
      sy-test /home/learner/lab/shrink <<'RS'
      use shrink::Packet;

      #[test]
      fn sixteen_bytes() {
          let packet = Packet {
              flag: true,
              id: 1,
              kind: 2,
              len: 3,
              crc: 4,
          };
          let fields: (bool, u64, u8, u32, u16) =
              (packet.flag, packet.id, packet.kind, packet.len, packet.crc);
          assert_eq!(fields, (true, 1, 2, 3, 4));
          assert_eq!(size_of::<Packet>(), 16);
          assert_eq!(align_of::<Packet>(), 8);
      }
      RS
    expect: ok
    timeout: 120
  - name: Packet is still repr(C)
    run: |
      grep -B2 -E '^pub struct Packet' /home/learner/lab/shrink/src/lib.rs | grep -c -x -F '#[repr(C)]'
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/shrink
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/shrink
  cat > src/lib.rs <<'RS'
  /// A packet's header. `#[repr(C)]` fixes its layout, so that it's the same in every build.
  #[repr(C)]
  pub struct Packet {
      pub id: u64,
      pub len: u32,
      pub crc: u16,
      pub flag: bool,
      pub kind: u8,
  }
  RS
  cargo build
```
