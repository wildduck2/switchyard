---
id: repr-attributes
title: "repr attributes"
summary: "The `repr` attribute picks a type's layout, and this lesson tries each one: `transparent`, which lays a struct out as its one field, `packed`, which takes the padding out and makes a reference to a field an error, `align`, which raises an alignment, and the representations of an enum: `u8` and the other integer types for a fieldless enum and its discriminants, `C` for an enum that C code can read, and what each does to an enum with fields."
minutes: 40
objectives:
  - "Lay a wrapper out as its field with `#[repr(transparent)]`, and say what it guarantees that the default doesn't"
  - "Remove a struct's padding with `#[repr(packed)]`, and read its fields without the unaligned references it forbids"
  - "Raise a type's alignment with `#[repr(align(N))]`, and say why `packed` and `align` don't mix"
  - "Fix a fieldless enum's size and discriminants with a primitive representation, and cast it to its discriminant"
  - "Describe the layout an enum with fields gets from `repr(C)` and from a primitive representation"
sources:
  - title: "The Rust Reference, Type layout: representations"
    url: https://doc.rust-lang.org/reference/type-layout.html#representations
  - title: "The Rustonomicon, Alternative representations"
    url: https://doc.rust-lang.org/nomicon/other-reprs.html
  - title: "The Rust Reference, Enumerations"
    url: https://doc.rust-lang.org/reference/items/enumerations.html
  - title: "std::mem::offset_of"
    url: https://doc.rust-lang.org/std/mem/macro.offset_of.html
resources:
  - title: "zerocopy"
    url: https://docs.rs/zerocopy/latest/zerocopy/
    kind: tool
    note: "Derives that check a type's layout at compile time, such as `FromBytes` and `IntoBytes`, and convert between it and bytes without `unsafe`. Most of them need `#[repr(C)]`, `transparent` or `packed` on the type."
---

## Choosing a layout

Lesson 1 met two representations: the default, the Rust representation, which leaves the layout to the compiler, and `#[repr(C)]`, which fixes it by the C rules. The `repr` attribute has more. The Reference lists four representations, "Rust (default)", "C", "The primitive representations" and "transparent", and two modifiers, `align` and `packed`, that raise or lower an alignment.

`~/lab/reprs` is a binary that measures types with each one.

## repr(transparent)

A **newtype** wraps one value in a struct of its own, so that the compiler tells it apart from other values of the same type: `Meters(f64)` isn't an `f64`. `#[repr(transparent)]` makes the wrapper's layout the field's:

```console runnable
$ cargo new reprs
    Creating binary (application) `reprs` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#![allow(dead_code)]

use std::marker::PhantomData;

#[repr(transparent)]
struct Meters(f64);

#[repr(transparent)]
struct Tagged<T> {
    value: u32,
    tag: PhantomData<T>,
}

#[repr(C)]
struct InC(f64);

fn main() {
    println!(
        "f64:            size {} align {}",
        size_of::<f64>(),
        align_of::<f64>()
    );
    println!(
        "Meters:         size {} align {}",
        size_of::<Meters>(),
        align_of::<Meters>()
    );
    println!(
        "Tagged<String>: size {} align {}",
        size_of::<Tagged<String>>(),
        align_of::<Tagged<String>>()
    );
    println!(
        "InC:            size {} align {}",
        size_of::<InC>(),
        align_of::<InC>()
    );
}
$ cargo run -q
f64:            size 8 align 8
Meters:         size 8 align 8
Tagged<String>: size 4 align 4
InC:            size 8 align 8
```

- `Meters` is 8 bytes with alignment 8, like `f64`.
- `Tagged<String>` is 4 bytes, like its `u32`: the `PhantomData<T>` field takes no space. `PhantomData` is the subject of lesson 3; here it's a field of size 0 and alignment 1, which `transparent` allows besides the one real field.
- `InC`, with `repr(C)`, measures the same as `Meters`. The sizes don't show the difference.

The difference is what's guaranteed. The Reference: "Structs and enums with this representation have the same layout and ABI as the only non-size 0 non-alignment 1 field". The **ABI**, the application binary interface, is how a value is passed to and returned from a function, in which registers or on the stack. "This is different than the C representation because a struct with the C representation will always have the ABI of a C struct while, for example, a struct with the transparent representation with a primitive field will have the ABI of the primitive field." So a `Meters` can be passed to C code that takes a `double`, and a pointer to a `Meters` can be read as a pointer to an `f64`.

`transparent` is for one field. Two that take space don't compile:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(transparent)]
struct Pair {
    x: f64,
    y: f64,
}

fn main() {}
$ cargo build -q
error[E0690]: transparent struct needs at most one non-trivial field, but has 2
 --> src/main.rs:4:1
  |
4 | struct Pair {
  | ^^^^^^^^^^^ needs at most one non-trivial field, but has 2
5 |     x: f64,
  |     ------ this field has non-zero size
6 |     y: f64,
  |     ------ this field has non-zero size

For more information about this error, try `rustc --explain E0690`.
error: could not compile `reprs` (bin "reprs") due to 1 previous error
```

- E0690. The rule: "any number of fields with size 0 and alignment 1 (e.g. PhantomData<T>), and at most one other field."
- And it stands alone: "Because this representation delegates type layout to another type, it cannot be used with any other representation."

## repr(packed)

`packed` lowers the alignment, and with it the padding. The same three fields three ways:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::mem::offset_of;

#[repr(C)]
struct Header {
    kind: u8,
    len: u32,
    crc: u16,
}

#[repr(C, packed)]
struct Packed {
    kind: u8,
    len: u32,
    crc: u16,
}

#[repr(C, packed(2))]
struct Packed2 {
    kind: u8,
    len: u32,
    crc: u16,
}

macro_rules! offsets {
    ($t:ty) => {
        println!(
            "{:<8} size {:>2} align {}: kind at {}, len at {}, crc at {}",
            stringify!($t),
            size_of::<$t>(),
            align_of::<$t>(),
            offset_of!($t, kind),
            offset_of!($t, len),
            offset_of!($t, crc)
        )
    };
}

fn main() {
    offsets!(Header);
    offsets!(Packed);
    offsets!(Packed2);
}
$ cargo run -q
Header   size 12 align 4: kind at 0, len at 4, crc at 8
Packed   size  7 align 1: kind at 0, len at 1, crc at 5
Packed2  size  8 align 2: kind at 0, len at 2, crc at 6
```

- `Header`, `repr(C)`, is lesson 1's layout: `len` at 4, after 3 bytes of padding, and 12 bytes in all.
- `Packed` is `repr(C, packed)`: alignment 1, `len` at 1, right after `kind`, and 7 bytes, the fields and nothing else. The Reference: "a type with #[repr(packed(1))] (or #[repr(packed)]) will have no inter-field padding."
- `packed(2)` lowers the alignment to 2 instead. "The alignments of each field, for the purpose of positioning fields, is the smaller of the specified alignment and the alignment of the field's type": `len`, a `u32`, counts as alignment 2 and goes at 2, after 1 byte of padding, and `crc` at 6.
- `packed` keeps `C`'s order here. On its own it doesn't: "packed does not provide any guarantee about field ordering".

That's what a format on disk or on the wire looks like: fields one after the other, with no padding. But `Packed`'s `len` is at offset 1, and a `u32` there isn't aligned. A reference to it would be a reference to a misaligned `u32`, and that's not allowed:

```console runnable
$ cat src/main.rs
#[repr(C, packed)]
struct Packed {
    kind: u8,
    len: u32,
}

fn main() {
    let packet = Packed { kind: 1, len: 300 };
    let len = &packet.len;
    println!("{len}");
    println!("{}", packet.len);
    println!("{}", packet.kind);
}
$ cargo build -q
error[E0793]: reference to field of packed struct is unaligned
 --> src/main.rs:9:15
  |
9 |     let len = &packet.len;
  |               ^^^^^^^^^^^
  |
  = note: this struct is 1-byte aligned, but the type of this field may require higher alignment
  = note: creating a misaligned reference is undefined behavior (even if that reference is never dereferenced)
  = help: copy the field contents to a local variable, or replace the reference with a raw pointer and use `read_unaligned`/`write_unaligned` (loads and stores via `*p` must be properly aligned even when using raw pointers)

error[E0793]: reference to field of packed struct is unaligned
  --> src/main.rs:11:20
   |
11 |     println!("{}", packet.len);
   |                    ^^^^^^^^^^
   |
   = note: this struct is 1-byte aligned, but the type of this field may require higher alignment
   = note: creating a misaligned reference is undefined behavior (even if that reference is never dereferenced)
   = help: copy the field contents to a local variable, or replace the reference with a raw pointer and use `read_unaligned`/`write_unaligned` (loads and stores via `*p` must be properly aligned even when using raw pointers)

For more information about this error, try `rustc --explain E0793`.
error: could not compile `reprs` (bin "reprs") due to 2 previous errors
```

- E0793, at `&packet.len`. Creating the reference is the error, whether or not it's ever read: the compiler's note says "creating a misaligned reference is undefined behavior (even if that reference is never dereferenced)".
- `println!("{}", packet.len)` is the same error. The formatting macros take a reference to each argument, so `println!` would make the same misaligned reference.
- `packet.kind` is fine: a `u8` has alignment 1, so it's aligned at any offset.

The Reference's note gives three ways around it, and the compiler's help names them too:

```console runnable
$ cat src/main.rs
#[repr(C, packed)]
struct Packed {
    kind: u8,
    len: u32,
}

/// Keeps the packet at a multiple of 4, so its `len`, at offset 1, never is.
#[repr(C, align(4))]
struct Frame {
    packet: Packed,
}

fn main() {
    let mut frame = Frame {
        packet: Packed { kind: 1, len: 300 },
    };
    let packet = &mut frame.packet;
    let len = packet.len;
    println!("len {len}");
    println!("len {}, kind {}", { packet.len }, packet.kind);
    packet.len += 1;
    let pointer = &raw const packet.len;
    println!("pointer {pointer:p}, aligned: {}", pointer.is_aligned());
    let read = unsafe { pointer.read_unaligned() };
    println!("read_unaligned: {read}");
}
$ cargo run -q
len 300
len 300, kind 1
pointer 0xffffef99e95d, aligned: false
read_unaligned: 301
```

- `Frame` holds the packet at an address that's a multiple of 4, with `align(4)`, so `len`, one byte in, is never aligned. Where a packed struct sits is otherwise up to the compiler, and `len` might be aligned by chance. `packet` is a `&mut Packed` into the frame.
- `let len = packet.len;` copies the value out. Reading a packed field by value is allowed: the compiler knows the field may be unaligned and reads it as such.
- `{ packet.len }` in `println!` is a block whose value is a copy of the field, so the macro takes a reference to the copy. `rustc --explain E0793` shows the same: "Creating a copy can be written in a single line with curly braces."
- `packet.len += 1` writes the field directly, and that's allowed too.
- `&raw const packet.len` makes a raw pointer to the field without making a reference first. A raw pointer may be unaligned, and `is_aligned` says this one isn't: its address is odd.
- Reading through the pointer with `*pointer` would assume it's aligned. `read_unaligned` doesn't: it reads the bytes wherever they are. It's `unsafe` because the compiler can't check the pointer.

So a packed struct costs something: every use of a field is a copy, and the code that reads an unaligned field may be slower than an aligned read, or several reads on a processor that can't do unaligned loads.

## repr(align)

`align(N)` raises the alignment to `N`, a power of 2:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(align(64))]
struct CacheLine([u8; 10]);

#[repr(C, align(8))]
struct Aligned {
    first: i16,
    second: i8,
    third: i32,
}

#[repr(align(1))]
struct Lower(u32);

fn main() {
    println!(
        "CacheLine: size {:>2} align {}",
        size_of::<CacheLine>(),
        align_of::<CacheLine>()
    );
    println!(
        "Aligned:   size {:>2} align {}",
        size_of::<Aligned>(),
        align_of::<Aligned>()
    );
    println!(
        "Lower:     size {:>2} align {}",
        size_of::<Lower>(),
        align_of::<Lower>()
    );
    let lines = [CacheLine([0; 10]), CacheLine([1; 10])];
    for (i, line) in lines.iter().enumerate() {
        let address = (line as *const CacheLine).addr();
        println!(
            "lines[{i}] at {address:#x}, {address} % 64 = {}",
            address % 64
        );
    }
}
$ cargo run -q
CacheLine: size 64 align 64
Aligned:   size  8 align 8
Lower:     size  4 align 4
lines[0] at 0xfffff6de3080, 281474823499904 % 64 = 0
lines[1] at 0xfffff6de30c0, 281474823499968 % 64 = 0
```

- `CacheLine` holds 10 bytes, and with `align(64)` it's 64 bytes, aligned to 64. Its size went up too, since a size is a multiple of the alignment.
- 64 bytes is a common size for a processor's cache line: values that different threads write, kept in separate cache lines, don't slow each other down.
- In the array, each `CacheLine` is at a multiple of 64, and the second is 64 bytes after the first.
- `Aligned` is the Reference's example: `repr(C, align(8))` lays the fields out by `C`'s rules, `first` at 0, `second` at 2 and `third` at 4, then raises the alignment to 8. The fields end at 8, so the size is 8.
- `Lower`'s `align(1)` did nothing: "if the specified alignment is less than the alignment of the type without the align modifier, then the alignment is unaffected." `align` only raises.

`packed` lowers and `align` raises, and they can't both be on one type:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(C, packed, align(8))]
struct Both {
    kind: u8,
    len: u32,
}

fn main() {}
$ cargo build -q
error[E0587]: type has conflicting packed and align representation hints
 --> src/main.rs:4:1
  |
4 | struct Both {
  | ^^^^^^^^^^^

For more information about this error, try `rustc --explain E0587`.
error: could not compile `reprs` (bin "reprs") due to 1 previous error
```

- E0587. "The align and packed modifiers cannot be applied on the same type and a packed type cannot transitively contain another aligned type."

## Enums without fields

An enum whose variants have no fields is a number, its **discriminant**, which counts from 0 unless you set it. A **primitive representation**, `#[repr(u8)]`, `#[repr(i32)]` and the other integer types' names, picks the number's type:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

enum Level {
    Low,
    Mid,
    High,
}

#[repr(u8)]
enum Small {
    Low,
    Mid,
    High,
}

#[repr(i32)]
enum Wide {
    Low,
    Mid,
    High,
}

#[repr(C)]
enum InC {
    Low,
    Mid,
    High,
}

#[repr(u16)]
enum Status {
    Ok = 200,
    NotFound = 404,
    Teapot = 418,
}

fn main() {
    println!(
        "Level:  size {} align {}",
        size_of::<Level>(),
        align_of::<Level>()
    );
    println!(
        "Small:  size {} align {}",
        size_of::<Small>(),
        align_of::<Small>()
    );
    println!(
        "Wide:   size {} align {}",
        size_of::<Wide>(),
        align_of::<Wide>()
    );
    println!(
        "InC:    size {} align {}",
        size_of::<InC>(),
        align_of::<InC>()
    );
    println!(
        "Status: size {} align {}",
        size_of::<Status>(),
        align_of::<Status>()
    );
    println!(
        "Mid as u8: {}, Status::NotFound as u16: {}",
        Small::Mid as u8,
        Status::NotFound as u16
    );
}
$ cargo run -q
Level:  size 1 align 1
Small:  size 1 align 1
Wide:   size 4 align 4
InC:    size 4 align 4
Status: size 2 align 2
Mid as u8: 1, Status::NotFound as u16: 404
```

- `Level`, with no `repr`, is 1 byte, but nothing guarantees that: it's the compiler's choice, for three values.
- `Small`, `repr(u8)`, is 1 byte, guaranteed. "For field-less enums, primitive representations set the size and alignment to be the same as the primitive type of the same name."
- `Wide`, `repr(i32)`, is 4 bytes, with alignment 4.
- `InC`, `repr(C)`, has "the size and alignment of the default enum size and alignment for the target platform's C ABI": 4 here, an `int`.
- `Status` sets its discriminants, `= 200` and so on, and `repr(u16)` holds them.
- `Small::Mid as u8` is 1 and `Status::NotFound as u16` is 404: `as` casts a fieldless enum to its discriminant.

The discriminants must fit the type:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(u8)]
enum Byte {
    One = 1,
    Big = 256,
}

fn main() {}
$ cargo build -q
error: literal out of range for `u8`
 --> src/main.rs:6:11
  |
6 |     Big = 256,
  |           ^^^
  |
  = note: the literal `256` does not fit into the type `u8` whose range is `0..=255`
  = note: `#[deny(overflowing_literals)]` on by default

error: could not compile `reprs` (bin "reprs") due to 1 previous error
```

- 256 isn't a `u8`: "literal out of range for `u8`", the `overflowing_literals` lint, which is an error by default. The Reference: "a field-less enum with a u8 representation can only have discriminants between 0 and 255 inclusive."

Going the other way, from a number to the enum, has no `as`: most numbers aren't a variant. The Reference warns about C's habit of storing any number in an enum: "Rust's field-less enums can only legally hold the discriminant values, everything else is undefined behavior." Code that reads a byte from the wire matches on it, and returns an error for the bytes that aren't a variant. That's this lesson's first task.

## Enums with fields

An enum with fields holds a tag, which variant it is, and the variant's fields. The four representations lay the same enum out four ways:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

enum Plain {
    A(u32),
    B(f32, u64),
    C { x: u32, y: u8 },
    D,
}

#[repr(u8)]
enum Prim {
    A(u32),
    B(f32, u64),
    C { x: u32, y: u8 },
    D,
}

#[repr(C)]
enum InC {
    A(u32),
    B(f32, u64),
    C { x: u32, y: u8 },
    D,
}

#[repr(C, u8)]
enum InCU8 {
    A(u32),
    B(f32, u64),
    C { x: u32, y: u8 },
    D,
}

fn main() {
    println!(
        "Plain:   size {:>2} align {}",
        size_of::<Plain>(),
        align_of::<Plain>()
    );
    println!(
        "Prim:    size {:>2} align {}",
        size_of::<Prim>(),
        align_of::<Prim>()
    );
    println!(
        "InC:     size {:>2} align {}",
        size_of::<InC>(),
        align_of::<InC>()
    );
    println!(
        "InCU8:   size {:>2} align {}",
        size_of::<InCU8>(),
        align_of::<InCU8>()
    );
}
$ cargo run -q
Plain:   size 16 align 8
Prim:    size 16 align 8
InC:     size 24 align 8
InCU8:   size 24 align 8
```

- `Plain` is the compiler's choice, 16 bytes here, with no guarantee about where the tag or the fields are.
- `Prim`, `repr(u8)`, is "a repr(C) union of repr(C) structs for each variant with a field. The first field of each struct in the union is the primitive representation version of the enum with all fields removed ("the tag")". Each variant is a `repr(C)` struct that starts with a `u8` tag; `B` is the tag at 0, the `f32` at 4 and the `u64` at 8: 16 bytes.
- `InC`, `repr(C)`, is "a repr(C) struct with two fields": the tag, a C enum of 4 bytes here, then a union of the variants' fields. The union holds `B`'s `f32` and `u64`, 16 bytes with alignment 8, so it goes at 8, after 4 bytes of padding: 24 bytes.
- `InCU8`, `repr(C, u8)`, is `repr(C)` with a `u8` tag: still a struct of a tag and a union, still 24 bytes. The Reference: "This means repr(C, u8) is quite different from repr(u8)! The former is a struct with two fields (tag and a union of variants), the latter is a union where each field starts with the tag."

Because `repr(u8)` puts the tag first in every variant, the tag can be read as the first byte of the value. An enum with fields and a primitive representation can also set its discriminants:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

#[repr(u8)]
enum Prim {
    A(u32) = 10,
    B(f32, u64) = 20,
    C { x: u32, y: u8 } = 30,
    D = 40,
}

impl Prim {
    /// The tag: a primitive representation puts it in the first byte of every variant.
    fn tag(&self) -> u8 {
        unsafe { *(self as *const Self as *const u8) }
    }
}

fn main() {
    let values = [Prim::A(1), Prim::B(2.0, 3), Prim::C { x: 4, y: 5 }, Prim::D];
    for value in &values {
        println!("tag {}", value.tag());
    }
}
$ cargo run -q
tag 10
tag 20
tag 30
tag 40
```

- `A(u32) = 10` sets `A`'s tag to 10.
- `tag` turns the reference into a raw pointer to the enum, casts that to a pointer to a `u8`, and reads the byte. It's `unsafe` because the compiler can't check the cast: it's right only because `repr(u8)` guarantees the tag is the first byte. On `Plain` it would read whatever the compiler put first.

C and C++ code can read a `repr(C)` or `repr(u8)` enum's tag and fields; that's what they're for. The default representation is free to pack the tag into spare bits of a field instead, as lesson 3 shows.

## Check yourself

```quiz
id: transparent-vs-c
question: "`Meters(f64)` measured the same with `repr(transparent)` and with `repr(C)`. What does `transparent` guarantee that `C` doesn't?"
options:
  - text: "The ABI of the field: a `Meters` is passed to and from functions exactly as an `f64` is"
    correct: true
  - text: "A smaller size"
    why: "Both were 8 bytes. A one-field `repr(C)` struct has its field's size."
  - text: "That the field is at offset 0"
    why: "`repr(C)` guarantees that too. The difference is in how the value is passed: a `repr(C)` struct always has \"the ABI of a C struct\"."
explain: "The Reference: transparent types \"have the same layout and ABI as the only non-size 0 non-alignment 1 field\"."
```

```quiz
id: transparent-fields
question: "Which struct can be `#[repr(transparent)]`?"
options:
  - text: "`struct Id<T> { raw: u64, kind: PhantomData<T> }`"
    correct: true
  - text: "`struct Point { x: f64, y: f64 }`"
    why: "Two fields that take space: E0690. Only one field may have a non-zero size or an alignment above 1."
  - text: "`struct Pair(u32, u8)`"
    why: "The `u8` has size 1, so it counts as a second real field."
explain: "`PhantomData<T>` has size 0 and alignment 1, so any number of them may sit beside the one field."
```

```quiz
id: packed-size
question: "A `#[repr(C, packed)]` struct has the fields `kind: u8`, `len: u32`, `crc: u16`. What are its size and alignment?"
options:
  - text: "Size 7, alignment 1"
    correct: true
  - text: "Size 8, alignment 4"
    why: "That's without `packed`, with the fields reordered. `packed` takes the alignment down to 1, and the padding with it."
  - text: "Size 7, alignment 4"
    why: "The size is a multiple of the alignment, and 7 isn't a multiple of 4. `packed` lowers the alignment to 1."
explain: "`packed(2)` gave alignment 2, `len` at 2, and 8 bytes."
```

```quiz
id: packed-ref
question: "Why is `&packet.len` an error when `len` is a `u32` in a packed struct?"
options:
  - text: "`len` may be at an address that isn't a multiple of 4, and a reference to a misaligned `u32` is undefined behavior, even if it's never read"
    correct: true
  - text: "Fields of packed structs can only be read with `unsafe`"
    why: "`let len = packet.len;` read it, with no `unsafe`. Only a reference is the problem."
  - text: "Packed structs can't be borrowed at all"
    why: "`&packet.kind` is fine: a `u8` is aligned anywhere. E0793 is about fields whose alignment the packing broke."
explain: "References must be aligned. The compiler's note: \"creating a misaligned reference is undefined behavior (even if that reference is never dereferenced)\"."
```

```quiz
id: packed-println
question: "`println!(\"{}\", packet.len)` on a packed field is E0793 too. What compiles?"
options:
  - text: "`println!(\"{}\", { packet.len })`"
    correct: true
  - text: "`println!(\"{}\", &packet.len)`"
    why: "That's the misaligned reference written out."
  - text: "`println!(\"{:?}\", packet.len)`"
    why: "`Debug` formatting takes a reference too: every formatting macro does."
explain: "The block's value is a copy of the field, in a local temporary that's aligned, and the macro borrows the copy."
```

```quiz
id: read-unaligned
question: "`let p = &raw const packet.len;` is a `*const u32` that may be misaligned. How is the value read through it?"
options:
  - text: "`unsafe { p.read_unaligned() }`"
    correct: true
  - text: "`unsafe { *p }`"
    why: "Dereferencing a raw pointer still requires it to be aligned. `read_unaligned` reads the bytes wherever they are."
  - text: "`unsafe { &*p }`"
    why: "That makes a reference, and a misaligned reference is the undefined behavior E0793 prevents."
explain: "`&raw const` makes the pointer without a reference in between, which is why it's allowed on a packed field."
```

```quiz
id: align-lower
question: "What does `#[repr(align(1))]` do to `struct Lower(u32)`?"
options:
  - text: "Nothing: `align` only raises an alignment, so it stays 4"
    correct: true
  - text: "It lowers the alignment to 1, like `packed`"
    why: "`Lower` measured size 4, align 4. \"if the specified alignment is less than the alignment of the type without the align modifier, then the alignment is unaffected.\""
  - text: "It's an error"
    why: "It compiled, and had no effect. The error is `packed` and `align` on one type, E0587."
explain: "To lower an alignment, `packed(N)`; to raise it, `align(N)`."
```

```quiz
id: discriminants
question: "`#[repr(u8)] enum Kind { Ping = 1, Pong = 2, Data = 7 }`. What's `Kind::Data as u8`, and how does a byte become a `Kind`?"
options:
  - text: "7; a `match` on the byte that returns an error for the bytes that aren't a variant"
    correct: true
  - text: "2, its position; `byte as Kind`"
    why: "`as` gives the discriminant, which was set to 7. And there's no `as` from a number to an enum: most numbers aren't a variant."
  - text: "7; `unsafe { std::mem::transmute(byte) }`"
    why: "That's undefined behavior for any byte that isn't 1, 2 or 7. \"Rust's field-less enums can only legally hold the discriminant values\"."
explain: "That's the shape of `TryFrom<u8>` in this lesson's first task."
```

```quiz
id: enum-reprs
question: "What's the difference between an enum with fields under `repr(u8)` and under `repr(C, u8)`?"
options:
  - text: "`repr(u8)` is a union of structs that each start with the tag; `repr(C, u8)` is a struct of the tag and then a union of the variants"
    correct: true
  - text: "None: both put a `u8` tag first"
    why: "Both start with the tag, but the fields go in different places. With `B(f32, u64)`, `repr(u8)` was 16 bytes and `repr(C, u8)` 24."
  - text: "`repr(C, u8)` stores the tag in the fields' spare bits"
    why: "Neither does. That's something only the default representation is free to do."
explain: "The Reference: \"This means repr(C, u8) is quite different from repr(u8)!\""
```

```command
id: explain
question: "Show the compiler's explanation of the error for a reference to a packed field, E0793."
accept: [rustc --explain E0793]
pattern: '^rustc --explain E0793$'
placeholder: rustc …
```

## Practice

```task
id: wire-kind
title: An enum with wire values
goal: |
  `~/lab/wire-kind` is a library with `Kind`, the kind of a message. On the wire a kind is one byte: 1 for `Ping`, 2 for `Pong` and 7 for `Data`. `to_byte` turns a kind into its byte with `kind as u8`, and `Kind`'s `TryFrom<u8>` is to turn a byte back into a kind, or give the byte back as the error when it stands for none. `try_from` is a `todo!()`, and `to_byte` gives the wrong bytes.

  Give `Kind` the wire values as its discriminants, and make it exactly one byte with `#[repr(u8)]`, so that `to_byte` is right as it is. Then write `try_from`.
hints:
  - "`as u8` on a fieldless enum gives its discriminant. Without `= 1`, `= 2` and `= 7`, they count from 0."
  - "`#[repr(u8)]` goes on the enum, beside the `#[derive]`. It makes the discriminant a `u8`, and the enum one byte."
  - "`try_from` can `match` the byte: `1 => Ok(Kind::Ping)`, and so on, with `other => Err(other)` last."
folder: /home/learner/lab/wire-kind
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/wire-kind/Cargo.toml ]; then
    pkg /home/learner/lab/wire-kind
    cat > /home/learner/lab/wire-kind/src/lib.rs <<'RS'
  /// The kind of a message, sent on the wire as one byte: 1 for Ping, 2 for Pong and 7 for Data.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub enum Kind {
      Ping,
      Pong,
      Data,
  }

  /// The byte that stands for `kind` on the wire.
  pub fn to_byte(kind: Kind) -> u8 {
      kind as u8
  }

  impl TryFrom<u8> for Kind {
      type Error = u8;

      /// The kind `byte` stands for, or `byte` back when it stands for none.
      fn try_from(byte: u8) -> Result<Kind, u8> {
          todo!("the kind for {byte}")
      }
  }
  RS
  fi
checks:
  - name: Kinds and bytes convert both ways
    run: |
      sy-test /home/learner/lab/wire-kind <<'RS'
      use wire_kind::{Kind, to_byte};

      #[test]
      fn to_bytes() {
          assert_eq!(to_byte(Kind::Ping), 1);
          assert_eq!(to_byte(Kind::Pong), 2);
          assert_eq!(to_byte(Kind::Data), 7);
      }

      #[test]
      fn every_byte() {
          for byte in 0..=u8::MAX {
              let expected = match byte {
                  1 => Ok(Kind::Ping),
                  2 => Ok(Kind::Pong),
                  7 => Ok(Kind::Data),
                  other => Err(other),
              };
              assert_eq!(Kind::try_from(byte), expected, "byte {byte}");
          }
      }

      #[test]
      fn one_byte() {
          assert_eq!((size_of::<Kind>(), align_of::<Kind>()), (1, 1));
      }
      RS
    expect: ok
    timeout: 120
  - name: Kind is repr(u8)
    run: |
      grep -B3 -E '^pub enum Kind' /home/learner/lab/wire-kind/src/lib.rs | grep -c -F '#[repr(u8)]'
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/wire-kind
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/wire-kind
  cat > src/lib.rs <<'RS'
  /// The kind of a message, sent on the wire as one byte: 1 for Ping, 2 for Pong and 7 for Data.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  #[repr(u8)]
  pub enum Kind {
      Ping = 1,
      Pong = 2,
      Data = 7,
  }

  /// The byte that stands for `kind` on the wire.
  pub fn to_byte(kind: Kind) -> u8 {
      kind as u8
  }

  impl TryFrom<u8> for Kind {
      type Error = u8;

      /// The kind `byte` stands for, or `byte` back when it stands for none.
      fn try_from(byte: u8) -> Result<Kind, u8> {
          match byte {
              1 => Ok(Kind::Ping),
              2 => Ok(Kind::Pong),
              7 => Ok(Kind::Data),
              other => Err(other),
          }
      }
  }
  RS
  cargo build
```

```task
id: packed-header
title: Reading a packed struct
goal: |
  `~/lab/packed-header` is a library with `Header`, laid out as it is on the wire: a kind byte, a `u32` length and a `u16` id, with no padding between them, so `#[repr(C, packed)]`. Its two methods don't compile.

  Make them compile, without changing `Header`: `describe` gives a line such as `kind 1, 300 bytes, id 7`, and `largest` the largest `len` of a slice of headers, or 0 for none.
hints:
  - "Run `cargo build` and read the error's code: what's wrong is taking a reference to a field that may not be aligned."
  - "`format!` takes a reference to each value it formats. Copy the fields out first, with `let len = self.len;` or a block, `{ self.len }`, which reads the field and gives the value."
  - "In `largest`, `|h| h.len` copies the field, where `|h| &h.len` borrowed it."
folder: /home/learner/lab/packed-header
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/packed-header/Cargo.toml ]; then
    pkg /home/learner/lab/packed-header
    cat > /home/learner/lab/packed-header/src/lib.rs <<'RS'
  /// A header as it's laid out on the wire: a kind byte, then a length and an id, with no padding.
  #[repr(C, packed)]
  pub struct Header {
      pub kind: u8,
      pub len: u32,
      pub id: u16,
  }

  impl Header {
      /// A line describing the header, such as "kind 1, 300 bytes, id 7".
      pub fn describe(&self) -> String {
          format!("kind {}, {} bytes, id {}", self.kind, self.len, self.id)
      }

      /// The largest `len` among `headers`, or 0 for none.
      pub fn largest(headers: &[Header]) -> u32 {
          headers.iter().map(|h| &h.len).max().copied().unwrap_or(0)
      }
  }
  RS
  fi
checks:
  - name: describe and largest work
    run: |
      sy-test /home/learner/lab/packed-header <<'RS'
      use packed_header::Header;

      fn header(kind: u8, len: u32, id: u16) -> Header {
          Header { kind, len, id }
      }

      #[test]
      fn describe() {
          assert_eq!(header(1, 300, 7).describe(), "kind 1, 300 bytes, id 7");
          assert_eq!(header(255, 0, 65535).describe(), "kind 255, 0 bytes, id 65535");
      }

      #[test]
      fn largest() {
          let headers = [header(1, 300, 7), header(2, 70_000, 8), header(3, 12, 9)];
          assert_eq!(Header::largest(&headers), 70_000);
          assert_eq!(Header::largest(&headers[2..]), 12);
          assert_eq!(Header::largest(&[]), 0);
      }
      RS
    expect: ok
    timeout: 120
  - name: Header is still 7 bytes, in wire order
    run: |
      sy-test /home/learner/lab/packed-header <<'RS'
      use packed_header::Header;
      use std::mem::offset_of;

      #[test]
      fn layout() {
          assert_eq!((size_of::<Header>(), align_of::<Header>()), (7, 1));
          let offsets = [offset_of!(Header, kind), offset_of!(Header, len), offset_of!(Header, id)];
          assert_eq!(offsets, [0, 1, 5]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/packed-header
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/packed-header
  cat > src/lib.rs <<'RS'
  /// A header as it's laid out on the wire: a kind byte, then a length and an id, with no padding.
  #[repr(C, packed)]
  pub struct Header {
      pub kind: u8,
      pub len: u32,
      pub id: u16,
  }

  impl Header {
      /// A line describing the header, such as "kind 1, 300 bytes, id 7".
      pub fn describe(&self) -> String {
          let (kind, len, id) = (self.kind, self.len, self.id);
          format!("kind {kind}, {len} bytes, id {id}")
      }

      /// The largest `len` among `headers`, or 0 for none.
      pub fn largest(headers: &[Header]) -> u32 {
          headers.iter().map(|h| h.len).max().unwrap_or(0)
      }
  }
  RS
  cargo build
```
