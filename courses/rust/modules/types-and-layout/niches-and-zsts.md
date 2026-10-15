---
id: niches-and-zsts
title: "Niches and zero-sized types"
summary: "Some types have bit patterns no value uses, and the compiler stores an enum's tag in them: that's why `Option<&T>`, `Option<Box<T>>` and `Option<NonZero<u32>>` are the size of what they hold, as std guarantees. This lesson measures those niches, finds that `None` is all zeros where it's guaranteed, and makes its own types have one. Then it turns to types of size 0: unit structs, `()`, empty arrays and `PhantomData`, which cost nothing in a struct or a `Vec`, and to empty enums, which have no values at all, so an `Err` of one can never happen."
minutes: 40
objectives:
  - "Explain what a niche is, and which `Option`s std guarantees to be the size of their contents"
  - "Give a type of your own a niche with `NonZero`, and keep it through a `#[repr(transparent)]` wrapper"
  - "Measure zero-sized types, and use one as a value that costs nothing, such as `HashMap<K, ()>`"
  - "Use a type parameter only in a type, with `PhantomData`"
  - "Use an empty enum, or `Infallible`, as a type with no values, and match on it with no arms"
sources:
  - title: "std::option, Representation"
    url: https://doc.rust-lang.org/std/option/index.html#representation
  - title: "std::num::NonZero"
    url: https://doc.rust-lang.org/std/num/struct.NonZero.html
  - title: "The Rustonomicon, Exotically Sized Types"
    url: https://doc.rust-lang.org/nomicon/exotic-sizes.html
  - title: "std::marker::PhantomData"
    url: https://doc.rust-lang.org/std/marker/struct.PhantomData.html
  - title: "std::convert::Infallible"
    url: https://doc.rust-lang.org/std/convert/enum.Infallible.html
resources:
  - title: "Unsafe Code Guidelines, Layout of enums"
    url: https://rust-lang.github.io/unsafe-code-guidelines/layout/enums.html
    kind: article
    note: "How the compiler lays enums out, niches included, and which parts of it are guaranteed and which aren't. Not normative, but the most detailed account."
---

## Option for free

An `Option<T>` is `None` or `Some(T)`, so it needs a tag to say which, and lesson 2's enums put the tag in a byte of its own. For many types, an `Option` of them costs nothing more. `~/lab/niches` is a binary that measures a list of types and an `Option` of each:

```console runnable
$ cargo new niches
    Creating binary (application) `niches` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::num::NonZero;
use std::ptr::NonNull;

/// Prints the size of a type and of an Option of it.
macro_rules! both {
    ($t:ty) => {
        println!(
            "{:<14} {:>2}   Option: {:>2}",
            stringify!($t),
            size_of::<$t>(),
            size_of::<Option<$t>>()
        )
    };
}

fn main() {
    both!(&u8);
    both!(&mut [u8]);
    both!(Box<u32>);
    both!(fn(u8) -> u8);
    both!(NonNull<u8>);
    both!(NonZero<u32>);
    both!(u32);
    both!(String);
    both!(Vec<u8>);
    both!(char);
    both!(bool);
    both!(Option<bool>);
}
$ cargo run -q
&u8             8   Option:  8
&mut [u8]      16   Option: 16
Box<u32>        8   Option:  8
fn(u8) -> u8    8   Option:  8
NonNull<u8>     8   Option:  8
NonZero<u32>    4   Option:  4
u32             4   Option:  8
String         24   Option: 24
Vec<u8>        24   Option: 24
char            4   Option:  4
bool            1   Option:  1
Option<bool>    1   Option:  1
```

- `both!` is a `macro_rules!` macro, so that it can take a type and print it with `stringify!`.
- `&u8`, `&mut [u8]`, `Box<u32>`, `fn(u8) -> u8`, `NonNull<u8>` and `NonZero<u32>`: each `Option` is the size of what it holds.
- `u32` is 4 bytes and `Option<u32>` 8: one byte for the tag, padded to `u32`'s alignment.
- `String`, `Vec<u8>`, `char`, `bool` and even `Option<bool>` cost nothing either, though nothing promises it.

The reason is in the values. A reference is never null: address 0 isn't a valid `&u8`. So the bit pattern 0 is free, and `Option<&u8>` uses it for `None`. A bit pattern that a type's values never use is called a **niche**, and the compiler puts an enum's tag in one when it can.

The `std::option` documentation guarantees it for a list of types: "Rust guarantees to optimize the following types T such that Option<T> has the same size, alignment, and function call ABI as T." The list:

| `T` | `None` is all zeros |
|---|---|
| `Box<U>` | when `U: Sized` |
| `&U` | when `U: Sized` |
| `&mut U` | when `U: Sized` |
| `fn`, `extern "C" fn` | always |
| `num::NonZero*` | always |
| `ptr::NonNull<U>` | when `U: Sized` |
| A `#[repr(transparent)]` struct around one of these | when it holds for the inner type |

"This is called the "null pointer optimization" or NPO." `&mut [u8]` is a reference to an unsized slice, so it's on the list for size, not for `None`'s bits. `String`, `Vec`, `char` and `bool` aren't on it at all: they have niches today, a capacity can't be above `isize::MAX` and a `char` can't be above `0x10FFFF`, but the compiler is free to change how it uses them.

Where the table says so, `None` is guaranteed to be zeros, and `Some` is the value itself. `std::mem::transmute` reinterprets a value's bytes as another type of the same size, and shows it:

```console runnable
$ cat src/main.rs
use std::num::NonZero;

fn main() {
    let none: Option<&u8> = None;
    let bits: usize = unsafe { std::mem::transmute(none) };
    println!("None::<&u8> as usize: {bits}");

    let byte = 7u8;
    let some = Some(&byte);
    let bits: usize = unsafe { std::mem::transmute(some) };
    println!("Some(&byte) as usize: {bits:#x}, &byte at {:p}", &byte);

    println!("NonZero::new(0): {:?}", NonZero::new(0u32));
    println!("NonZero::new(5): {:?}", NonZero::new(5u32));
    let five = NonZero::new(5u32).unwrap();
    println!("five.get() + 1 = {}", five.get() + 1);
}
$ cargo run -q
None::<&u8> as usize: 0
Some(&byte) as usize: 0xffffd02ce43f, &byte at 0xffffd02ce43f
NonZero::new(0): None
NonZero::new(5): Some(5)
five.get() + 1 = 6
```

- `transmute(none)` reads `None::<&u8>`'s 8 bytes as a `usize`: 0. The documentation: "transmute::<_, [u8; size_of::<T>()]>(Option::<T>::None) is sound and produces [0u8; size_of::<T>()]".
- `Some(&byte)` is the address of `byte`, the same `{:p}` prints. A `Some` holds the reference as it is, with no tag beside it.
- `transmute` is `unsafe`, and lesson 5 is about why. Here it's sound because the documentation says so for these types.

## NonZero

`NonZero<u32>` is a `u32` that can't be 0, so 0 is its niche. `NonZero::new` checks, as the last lines above show:

- `NonZero::new(0)` is `None`, and `NonZero::new(5)` is `Some(5)`: there's no other way to make one, outside `unsafe`.
- `get` gives the number back as a `u32`.
- Its documentation: "NonZero<T> is guaranteed to have the same layout and bit validity as T with the exception that the all-zero bit pattern is invalid. Option<NonZero<T>> is guaranteed to be ABI-compatible with T, including in FFI."

An ID that starts at 1, a port, a count of something that's never empty: when 0 isn't a value, `NonZero` says so in the type, and an `Option` of it is free. This lesson's first task wraps one in a `#[repr(transparent)]` struct, the last row of the table, so the wrapper keeps the guarantee.

## Niches in your own types

The compiler finds niches in types it lays out itself:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

enum Level {
    Low,
    Mid,
    High,
}

struct Point {
    visible: bool,
    x: u16,
}

fn main() {
    println!("Level:                {}", size_of::<Level>());
    println!("Option<Level>:        {}", size_of::<Option<Level>>());
    println!(
        "Option<Option<Level>>: {}",
        size_of::<Option<Option<Level>>>()
    );
    println!("Point:                {}", size_of::<Point>());
    println!("Option<Point>:        {}", size_of::<Option<Point>>());
    println!("Option<u16>:          {}", size_of::<Option<u16>>());
}
$ cargo run -q
Level:                1
Option<Level>:        1
Option<Option<Level>>: 1
Point:                4
Option<Point>:        4
Option<u16>:          4
```

- `Level` has three variants, 0, 1 and 2 in its byte. `Option<Level>` uses 3 for `None`, and `Option<Option<Level>>` uses 4: both are 1 byte.
- `Point` holds a `bool`, whose byte is only ever 0 or 1, so `Option<Point>` puts `None` in that byte's other values. Same size, 4.
- `Option<u16>` is 4 bytes: every pattern of a `u16` is a value, so there's no niche, and the tag needs a byte of its own.
- None of this is guaranteed: these types aren't in the table. The Unsafe Code Guidelines, this lesson's resource, describe how the compiler does it.

## Types of size 0

The Rustonomicon's chapter on exotic sizes: "Rust also allows types to be specified that occupy no space". A unit struct, `()`, an empty array, `PhantomData`, and a struct of nothing but those:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::collections::HashMap;
use std::marker::PhantomData;

struct Nothing;

struct LotsOfNothing {
    foo: Nothing,
    qux: (),
    baz: [u8; 0],
    tag: PhantomData<String>,
}

fn main() {
    println!(
        "Nothing:       size {} align {}",
        size_of::<Nothing>(),
        align_of::<Nothing>()
    );
    println!(
        "LotsOfNothing: size {} align {}",
        size_of::<LotsOfNothing>(),
        align_of::<LotsOfNothing>()
    );
    println!(
        "[u64; 0]:      size {} align {}",
        size_of::<[u64; 0]>(),
        align_of::<[u64; 0]>()
    );

    let mut units = Vec::new();
    for _ in 0..1_000_000 {
        units.push(());
    }
    println!("units: len {}, capacity {}", units.len(), units.capacity());

    let mut seen: HashMap<&str, ()> = HashMap::new();
    seen.insert("apple", ());
    seen.insert("pear", ());
    seen.insert("apple", ());
    println!(
        "seen: {} keys, contains pear: {}",
        seen.len(),
        seen.contains_key("pear")
    );
}
$ cargo run -q
Nothing:       size 0 align 1
LotsOfNothing: size 0 align 1
[u64; 0]:      size 0 align 8
units: len 1000000, capacity 18446744073709551615
seen: 2 keys, contains pear: true
```

- `Nothing` and `LotsOfNothing` are 0 bytes, with alignment 1. `[u64; 0]` is 0 bytes too, with `u64`'s alignment.
- A value of a zero-sized type, a **ZST**, needs no memory: there's only one value of the type, so there's nothing to store.
- A million `()`s in a `Vec` allocate nothing. The `Vec`'s capacity is `usize::MAX`, 18446744073709551615: it never needs to grow, since elements of size 0 never fill it.
- `HashMap<&str, ()>` is a set: the keys are what matter, and the values cost nothing. The Rustonomicon: "we can just say that Set<Key> = Map<Key, ()>. Now Rust statically knows that every load and store is useless, and no allocation has any size." Inserting `"apple"` twice leaves 2 keys.

std's `HashSet<T>` is that: a `HashMap<T, ()>` inside.

## PhantomData

A struct's type parameter must be used in a field. One that only labels the type, a unit of length, say, isn't:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

struct Length<U> {
    value: f64,
}

fn main() {}
$ cargo build -q
error[E0392]: type parameter `U` is never used
 --> src/main.rs:3:15
  |
3 | struct Length<U> {
  |               ^ unused type parameter
  |
  = help: consider removing `U`, referring to it in a field, or using a marker such as `PhantomData`
  = help: if you intended `U` to be a const parameter, use `const U: /* Type */` instead

For more information about this error, try `rustc --explain E0392`.
error: could not compile `niches` (bin "niches") due to 1 previous error
```

- E0392, "type parameter `U` is never used". The help names the fix: "a marker such as `PhantomData`".

`PhantomData<T>` is a zero-sized field that uses `T`:

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Meters;

#[repr(transparent)]
struct Length<U> {
    value: f64,
    unit: PhantomData<U>,
}

fn main() {
    let length: Length<Meters> = Length {
        value: 2.0,
        unit: PhantomData,
    };
    println!("{} meters", length.value);
    println!(
        "Length<Meters>: size {} align {}",
        size_of::<Length<Meters>>(),
        align_of::<Length<Meters>>()
    );
    println!(
        "PhantomData<String>: size {} align {}",
        size_of::<PhantomData<String>>(),
        align_of::<PhantomData<String>>()
    );
}
$ cargo run -q
2 meters
Length<Meters>: size 8 align 8
PhantomData<String>: size 0 align 1
```

- `Length<Meters>` is 8 bytes, the `f64`: `PhantomData<U>` takes nothing. Its documentation guarantees that for every `T`: `size_of::<PhantomData<T>>() == 0` and `align_of::<PhantomData<T>>() == 1`.
- So `Length` can be `repr(transparent)`, as lesson 2 showed: the one real field, and any number of fields of size 0 and alignment 1.
- `PhantomData` is a value as well as a type: `unit: PhantomData` builds the field.
- `Length<Meters>` and a `Length<Feet>` are different types, and the compiler won't mix them up, though both are an `f64` in memory. That's this lesson's second task.

Its documentation: "Zero-sized type used to mark things that "act like" they own a T." It also tells the compiler that the struct acts as if it owned a `T`, which matters to unsafe code and drop checking. For a unit label, that's harmless: `Meters` has nothing to drop.

## Types with no values

An enum with no variants has no values at all. Nothing can make one:

```console runnable
$ cat src/main.rs
use std::convert::Infallible;

#[derive(Debug)]
enum Void {}

fn parse_never_fails(text: &str) -> Result<usize, Void> {
    Ok(text.len())
}

fn main() {
    println!("Void:                     size {}", size_of::<Void>());
    println!(
        "Result<u32, Void>:        size {}",
        size_of::<Result<u32, Void>>()
    );
    println!(
        "Result<u32, Infallible>:  size {}",
        size_of::<Result<u32, Infallible>>()
    );
    println!(
        "Result<u32, ()>:          size {}",
        size_of::<Result<u32, ()>>()
    );

    let Ok(n) = parse_never_fails("hello");
    println!("n = {n}");

    let number: Result<u8, Infallible> = 200u8.try_into();
    let Ok(byte) = number;
    println!("byte = {byte}");
}
$ cargo run -q
Void:                     size 0
Result<u32, Void>:        size 4
Result<u32, Infallible>:  size 4
Result<u32, ()>:          size 8
n = 5
byte = 200
```

- `Void` is 0 bytes, like a ZST, but where a ZST has one value, `Void` has none.
- `Result<u32, Void>` is 4 bytes: the `Err` variant can't exist, so there's no tag. The Rustonomicon says that's an optimization, not a guarantee.
- `Result<u32, ()>` is 8: `()` is a value, so `Err(())` can happen, and the tag needs space.
- `let Ok(n) = parse_never_fails("hello");` compiles with no `else`. A `let` pattern must match every value, and it does here: `Err` would need a `Void`, so the compiler knows only `Ok` is possible.
- std has an empty enum for this, `std::convert::Infallible`: "The error type for errors that can never happen." It's the error of a conversion that can't fail: `TryFrom<u8>` for `u8` comes from the blanket `impl<T, U> TryFrom<U> for T where U: Into<T>`, with `type Error = Infallible`. So `let Ok(byte) = number;` compiles too.

A `match` on a value of an empty type needs no arms:

```console runnable
$ cat src/main.rs
enum Void {}

fn never(void: Void) -> u32 {
    match void {}
}

fn main() {
    let f: fn(Void) -> u32 = never;
    println!("a pointer to never: {} bytes", size_of_val(&f));
}
$ cargo run -q
a pointer to never: 8 bytes
```

- `match void {}` has no arms, and it's a `u32`: the match can't run, since there's no `Void` to call `never` with. A `match` must cover every value, and there are none.
- `never` compiles and can be named, as a `fn(Void) -> u32`, but never called.

The Rustonomicon gives the use: "suppose an API needs to return a Result in general, but a specific case actually is infallible. It's actually possible to communicate this at the type level by returning a Result<T, Void>." A trait with an associated error type uses it the same way: an implementation that can't fail says `type Error = Infallible`.

## Check yourself

```quiz
id: niche
question: "Why is `Option<&u8>` the same size as `&u8`?"
options:
  - text: "A reference is never null, so `None` can be the all-zero pattern, and no tag is needed"
    correct: true
  - text: "The tag is stored in the unused high bits of the address"
    why: "It's simpler: `None` was 0 when transmuted to a `usize`, and `Some(&byte)` was the address itself."
  - text: "`Option` of a pointer is always heap-allocated"
    why: "Nothing is allocated. The `Option` is the 8 bytes of the pointer, with 0 meaning `None`."
explain: "A bit pattern that no value of a type uses is a niche, and the compiler puts an enum's tag there."
```

```quiz
id: guaranteed
question: "Which of these is guaranteed by std to be the same size as its `Option`?"
options:
  - text: "`NonZero<u64>`"
    correct: true
  - text: "`String`"
    why: "`Option<String>` was 24 bytes, the same as `String`, but `String` isn't in `std::option`'s list. It's the compiler's choice today."
  - text: "`u64`"
    why: "Every pattern of a `u64` is a value, so there's no niche: `Option<u32>` was 8 bytes for a 4-byte `u32`."
explain: "The list: `Box<U>`, `&U`, `&mut U`, function pointers, `NonZero*`, `NonNull<U>`, and `repr(transparent)` structs around them."
```

```quiz
id: transparent-niche
question: "`struct UserId(NonZero<u32>);` Under which `repr` is `Option<UserId>` guaranteed to be 4 bytes?"
options:
  - text: "`#[repr(transparent)]`"
    correct: true
  - text: "The default representation"
    why: "It will most likely be 4 bytes, but only a `repr(transparent)` wrapper is in the guaranteed list."
  - text: "`#[repr(C)]`"
    why: "The guarantee names `repr(transparent)` structs: \"#[repr(transparent)] struct around one of the types in this list.\""
explain: "With `transparent`, the wrapper has its field's layout and ABI, and keeps the niche."
```

```quiz
id: no-niche
question: "`Option<u16>` was 4 bytes, and `Option<Point>`, where `Point` is a `bool` and a `u16`, was 4 bytes, the same as `Point`. Why the difference?"
options:
  - text: "A `bool`'s byte is only ever 0 or 1, so `Point` has spare patterns for `None`; a `u16` has none"
    correct: true
  - text: "`Point` has padding, and the tag went in the padding"
    why: "Padding can hold anything, so the compiler can't read meaning from it. The niche is in the `bool`."
  - text: "Structs are always optimized and integers never are"
    why: "`Option<Level>` was 1 byte because `Level` has spare values. A struct of two `u16`s would have none."
explain: "None of this is guaranteed for your own types, but the compiler does it."
```

```quiz
id: zst-vec
question: "A `Vec<()>` with a million elements: how much heap memory does it use?"
options:
  - text: "None: the elements are 0 bytes each, and its capacity is `usize::MAX` from the start"
    correct: true
  - text: "A million bytes"
    why: "`()` has size 0. One value of it takes no bytes, and neither do a million."
  - text: "8 bytes per element, for the pointers"
    why: "A `Vec` stores its elements, not pointers to them, and these elements have no bytes."
explain: "The `Vec` still counts its length, which is all a million `()`s carry."
```

```quiz
id: set
question: "Why is a `HashMap<K, ()>` a set with no cost for the values?"
options:
  - text: "`()` is zero-sized, so every store and load of a value compiles to nothing"
    correct: true
  - text: "`HashMap` skips the value when it's `()` because of a special case in its code"
    why: "No special case is needed. The Rustonomicon: \"Rust statically knows that every load and store is useless, and no allocation has any size.\""
  - text: "It isn't free: each `()` takes 1 byte"
    why: "`size_of::<()>()` is 0. Its alignment is 1, but its size is 0."
explain: "std's `HashSet<T>` is built on the same idea."
```

```quiz
id: phantom
question: "`struct Length<U> { value: f64 }` doesn't compile. Why, and what fixes it at no cost?"
options:
  - text: "E0392, `U` is never used; a `PhantomData<U>` field, which is 0 bytes"
    correct: true
  - text: "E0392; a `U` field, which takes no space when `U` is a unit struct"
    why: "That works for `Meters`, but makes the struct hold a value of `U`, whatever `U` is. `PhantomData<U>` never does."
  - text: "A type parameter must have a bound; add `U: Sized`"
    why: "Bounds aren't the problem. The error says what is: \"type parameter `U` is never used\"."
explain: "`Length<Meters>` was 8 bytes, and `repr(transparent)` still applied."
```

```quiz
id: empty-enum
question: "What can a function that takes a `Void`, where `enum Void {}`, do?"
options:
  - text: "Nothing: it can never be called, since no `Void` exists, and `match void {}` with no arms is its whole body"
    correct: true
  - text: "Anything: a `Void` is like `()`"
    why: "`()` has one value. `Void` has none, which is why `match void {}` needs no arms."
  - text: "It doesn't compile: a parameter can't have an empty type"
    why: "`never` compiled, and was stored in a `fn(Void) -> u32`."
explain: "Both are 0 bytes, but a ZST has one value and an empty type has none."
```

```quiz
id: infallible
question: "Why does `let Ok(byte) = number;` compile, with no `else`, when `number` is a `Result<u8, Infallible>`?"
options:
  - text: "`Err` would need a value of `Infallible`, which can't exist, so the pattern matches every possible value"
    correct: true
  - text: "`let` ignores the `Err` case"
    why: "A `let` pattern must match every value. With `Result<u32, ()>` this would be an error."
  - text: "`Infallible` converts to any type"
    why: "No value of it exists to convert. It's the type that makes the `Err` impossible."
explain: "`Infallible`: \"The error type for errors that can never happen.\""
```

## Practice

```task
id: compact-id
title: An id with a niche
goal: |
  `~/lab/compact-id` is a library with `UserId`, a user's id. Ids start at 1: 0 is never one, so `UserId::new(0)` is `None`. Users are kept as `Option<UserId>`s, by the million, and an `Option<UserId>` is twice the size of the `u32` inside it.

  Make `Option<UserId>` the size of a `u32`, as std guarantees it for an `Option` of a `NonZero` in a `#[repr(transparent)]` struct. Keep `new` and `get` as they are to their callers.
hints:
  - "`std::num::NonZero<u32>` can't hold 0, and that unused bit pattern is the niche `None` takes."
  - "`NonZero::new(n)` is already an `Option`: `None` for 0. `.map(UserId)` turns it into an `Option<UserId>`."
  - "`get` is `self.0.get()`, NonZero's own `get`."
folder: /home/learner/lab/compact-id
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/compact-id/Cargo.toml ]; then
    pkg /home/learner/lab/compact-id
    cat > /home/learner/lab/compact-id/src/lib.rs <<'RS'
  /// A user's id. Ids start at 1: 0 is never one.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct UserId(u32);

  impl UserId {
      /// The id `n`, or `None` for 0, which is never an id.
      pub fn new(n: u32) -> Option<UserId> {
          if n == 0 { None } else { Some(UserId(n)) }
      }

      /// The id as a number.
      pub fn get(self) -> u32 {
          self.0
      }
  }
  RS
  fi
checks:
  - name: new and get work as they did
    run: |
      sy-test /home/learner/lab/compact-id <<'RS'
      use compact_id::UserId;

      #[test]
      fn ids() {
          assert_eq!(UserId::new(0), None);
          for n in [1, 2, 41, 65_536, u32::MAX] {
              assert_eq!(UserId::new(n).map(UserId::get), Some(n));
          }
          assert_ne!(UserId::new(1), UserId::new(2));
      }
      RS
    expect: ok
    timeout: 120
  - name: Option<UserId> is the size of a u32
    run: |
      sy-test /home/learner/lab/compact-id <<'RS'
      use compact_id::UserId;

      #[test]
      fn sizes() {
          assert_eq!(size_of::<Option<UserId>>(), size_of::<u32>());
          assert_eq!(align_of::<Option<UserId>>(), align_of::<u32>());
      }
      RS
    expect: ok
    timeout: 120
  - name: UserId is repr(transparent)
    run: |
      grep -B3 -E '^pub struct UserId' /home/learner/lab/compact-id/src/lib.rs | grep -c -F '#[repr(transparent)]'
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/compact-id
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/compact-id
  cat > src/lib.rs <<'RS'
  use std::num::NonZero;

  /// A user's id. Ids start at 1: 0 is never one.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  #[repr(transparent)]
  pub struct UserId(NonZero<u32>);

  impl UserId {
      /// The id `n`, or `None` for 0, which is never an id.
      pub fn new(n: u32) -> Option<UserId> {
          NonZero::new(n).map(UserId)
      }

      /// The id as a number.
      pub fn get(self) -> u32 {
          self.0.get()
      }
  }
  RS
  cargo build
```

```task
id: units
title: Units in the type
goal: |
  `~/lab/units` is a library for lengths whose unit is in their type: `Length<Meters>` or `Length<Feet>`, so that a length in feet can't be added to one in meters. `Meters` and `Feet` are unit structs, and a `Length` holds its value and nothing else. It doesn't build yet.

  Make it build, and write the `todo!()`s:

  - `Length::new(value)` makes a length, and `value()` gives the value back;
  - `+` adds two lengths in the same unit;
  - `to_meters` turns a length in feet into one in meters: a foot is 0.3048 meters.

  `Length<U>` is to be `#[repr(transparent)]`, so that it's guaranteed to be laid out as the `f64` inside it.
hints:
  - "Read the build's error: a type parameter must be used in a field. `std::marker::PhantomData<U>` uses it, and takes no space."
  - "A `PhantomData` field is made with `PhantomData`, the unit value of the type: `Length { value, unit: PhantomData }`."
  - "`#[repr(transparent)]` allows one field with a size, and any number of fields of size 0 whose alignment is 1, as `PhantomData`'s is."
folder: /home/learner/lab/units
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/units/Cargo.toml ]; then
    pkg /home/learner/lab/units
    cat > /home/learner/lab/units/src/lib.rs <<'RS'
  use std::ops::Add;

  /// The unit of a length in meters.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Meters;

  /// The unit of a length in feet.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Feet;

  /// A length in the unit `U`, `Meters` or `Feet`. The unit is only in the type: a length holds its
  /// value and nothing else.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Length<U> {
      value: f64,
  }

  impl<U> Length<U> {
      pub fn new(value: f64) -> Length<U> {
          todo!("a length of {value}")
      }

      pub fn value(&self) -> f64 {
          self.value
      }
  }

  impl<U> Add for Length<U> {
      type Output = Length<U>;

      fn add(self, other: Length<U>) -> Length<U> {
          todo!("add {} and {}", self.value, other.value)
      }
  }

  impl Length<Feet> {
      /// The same length in meters: a foot is 0.3048 meters.
      pub fn to_meters(&self) -> Length<Meters> {
          todo!("{} feet in meters", self.value)
      }
  }
  RS
  fi
checks:
  - name: new, value, + and to_meters work
    run: |
      sy-test /home/learner/lab/units <<'RS'
      use units::{Feet, Length, Meters};

      #[test]
      fn lengths() {
          let a: Length<Meters> = Length::new(2.5);
          let b: Length<Meters> = Length::new(4.0);
          assert_eq!(a.value(), 2.5);
          assert_eq!((a + b).value(), 6.5);
          let feet: Length<Feet> = Length::new(1.0) + Length::new(9.0);
          assert_eq!(feet.value(), 10.0);
      }

      #[test]
      fn feet_to_meters() {
          let meters: Length<Meters> = Length::<Feet>::new(10.0).to_meters();
          assert!((meters.value() - 3.048).abs() < 1e-12, "{}", meters.value());
          assert_eq!(Length::<Feet>::new(0.0).to_meters().value(), 0.0);
      }
      RS
    expect: ok
    timeout: 120
  - name: A Length is laid out as its f64, and the units take no space
    run: |
      sy-test /home/learner/lab/units <<'RS'
      use units::{Feet, Length, Meters};

      #[test]
      fn sizes() {
          assert_eq!(size_of::<Length<Meters>>(), size_of::<f64>());
          assert_eq!(align_of::<Length<Feet>>(), align_of::<f64>());
          assert_eq!((size_of::<Meters>(), size_of::<Feet>()), (0, 0));
      }
      RS
    expect: ok
    timeout: 120
  - name: Length is repr(transparent)
    run: |
      grep -B3 -E '^pub struct Length' /home/learner/lab/units/src/lib.rs | grep -c -F '#[repr(transparent)]'
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/units
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/units
  cat > src/lib.rs <<'RS'
  use std::marker::PhantomData;
  use std::ops::Add;

  /// The unit of a length in meters.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Meters;

  /// The unit of a length in feet.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Feet;

  /// A length in the unit `U`, `Meters` or `Feet`. The unit is only in the type: a length holds its
  /// value and nothing else.
  #[derive(Debug, Clone, Copy, PartialEq)]
  #[repr(transparent)]
  pub struct Length<U> {
      value: f64,
      unit: PhantomData<U>,
  }

  impl<U> Length<U> {
      pub fn new(value: f64) -> Length<U> {
          Length {
              value,
              unit: PhantomData,
          }
      }

      pub fn value(&self) -> f64 {
          self.value
      }
  }

  impl<U> Add for Length<U> {
      type Output = Length<U>;

      fn add(self, other: Length<U>) -> Length<U> {
          Length::new(self.value + other.value)
      }
  }

  impl Length<Feet> {
      /// The same length in meters: a foot is 0.3048 meters.
      pub fn to_meters(&self) -> Length<Meters> {
          Length::new(self.value * 0.3048)
      }
  }
  RS
  cargo build
```
