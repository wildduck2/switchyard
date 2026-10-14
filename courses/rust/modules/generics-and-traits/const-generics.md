---
id: const-generics
title: "Const generics"
summary: "A const generic parameter is a value, not a type: `const N: usize` makes a function or a struct generic over an array's length, with one compiled copy per length. This lesson writes functions that take arrays of any length, a buffer whose capacity is part of its type, and conversions from slices into arrays. Then it meets the current limits: no arithmetic on `N` inside a type, only integers, `bool` and `char` as parameter types, and `Default` for arrays only up to 32."
minutes: 40
objectives:
  - "Write functions, structs and impls with `const N: usize`, and use `N` as a value in their bodies"
  - Let the compiler check array lengths, where slices of different lengths would pass unnoticed
  - Convert a slice into an array with `try_into`, and let the compiler infer `N`, or write `_` for it
  - Put an expression in braces to use it as a const argument, and give a const parameter a default
  - "Know the limits, with their errors: no arithmetic on `N` in a type, only integers, `bool` and `char` as parameter types (E0770 for one that depends on `T`), and `Default` for arrays up to 32"
sources:
  - title: The Rust Reference, Generic parameters
    url: https://doc.rust-lang.org/reference/items/generics.html#const-generics
  - title: The standard library, array
    url: https://doc.rust-lang.org/std/primitive.array.html
  - title: Rust error codes, E0770
    url: https://doc.rust-lang.org/error_codes/E0770.html
resources:
  - title: Const generics MVP hits beta
    url: https://blog.rust-lang.org/2021/02/26/const-generics-mvp-beta/
    kind: guide
    note: "The Rust blog's 2021 announcement: why const generics started small, and the limits it set out. Defaults, which it lists as missing, have arrived since."
---

## A length as a parameter

Module 2 said that an array's length is part of its type: `[i32; 3]` and `[i32; 5]` are different types. Lesson 1's generics range over types, and a **const generic parameter** ranges over values. In the Reference's words: "Const generic parameters allow items to be generic over constant values." A new package, `arrays`:

```console runnable
$ cargo new arrays
    Creating binary (application) `arrays` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn sum<const N: usize>(values: [i32; N]) -> i32 {
    let mut total = 0;
    for v in values {
        total += v;
    }
    total
}

fn main() {
    println!("{}", sum([1, 2, 3]));
    println!("{}", sum([10; 5]));
    println!("{}", sum([]));
}
$ cargo run -q
6
50
0
```

- `<const N: usize>` declares a const parameter: `N` is a `usize`, known at compile time. `[i32; N]` is an array of `i32`s of length `N`, so `sum` takes an array of any length.
- The caller doesn't write `N`: the compiler reads it from the argument's type. `[1, 2, 3]` has length 3, `[10; 5]`, five tens, has length 5, and `[]` has length 0.
- `for v in values` takes the array by value, element by element, as Module 2's arrays did.

Each length gets its own copy of `sum`, as each type did in lesson 1:

```console runnable
$ nm -C target/debug/arrays | grep " arrays::sum"
0000000000008894 t arrays::sum::<0>
000000000000896c t arrays::sum::<3>
0000000000008a68 t arrays::sum::<5>
```

- `nm -C` lists the debug binary's symbols with their names demangled, and `grep` keeps the ones for `sum`. `t` marks a function local to the binary.
- `sum::<0>`, `sum::<3>` and `sum::<5>`: one copy for each length the program uses, each with `N` built in.

## N is a value

Inside the item, `N` is a value like any constant. The Reference lists where it can go, among them "As a value in any runtime expression in the body of any functions in the item":

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

fn describe<T: Debug, const N: usize>(items: [T; N]) {
    println!("{N} items: {items:?}");
}

fn main() {
    describe([1, 2, 3]);
    describe(["fig", "kiwi"]);
    describe::<char, 0>([]);
}
$ cargo run -q
3 items: [1, 2, 3]
2 items: ["fig", "kiwi"]
0 items: []
```

- `<T: Debug, const N: usize>` mixes a type parameter and a const parameter, in one list.
- `{N}` prints the length, a `usize`, inside the `println!`.
- `describe::<char, 0>([])` writes both arguments with the turbofish. An empty array says nothing about its element type, so `T` must be given, and the turbofish then needs `N` too.

## Lengths that must match

A dot product multiplies two lists of numbers pair by pair and adds the results, and it's meaningless for lists of different lengths. With one `N` for both:

```console runnable
$ cat src/main.rs
fn dot<const N: usize>(a: [f64; N], b: [f64; N]) -> f64 {
    let mut total = 0.0;
    for i in 0..N {
        total += a[i] * b[i];
    }
    total
}

fn main() {
    println!("{}", dot([1.0, 2.0], [3.0, 4.0]));
    println!("{}", dot([1.0, 2.0], [3.0, 4.0, 5.0]));
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:11:36
   |
11 |     println!("{}", dot([1.0, 2.0], [3.0, 4.0, 5.0]));
   |                    ---             ^^^^^^^^^^^^^^^ expected an array with a size of 2, found one with a size of 3
   |                    |
   |                    arguments to this function are incorrect
   |
note: function defined here
  --> src/main.rs:1:4
   |
 1 | fn dot<const N: usize>(a: [f64; N], b: [f64; N]) -> f64 {
   |    ^^^                              -----------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): "expected an array with a size of 2, found one with a size of 3". The first argument fixed `N` at 2, so the second must have length 2 too.
- `for i in 0..N` uses `N` as a value, the number of pairs.

The same function on slices compiles, and the mistake goes through:

```console runnable
$ cat src/main.rs
fn dot(a: &[f64], b: &[f64]) -> f64 {
    let mut total = 0.0;
    for (x, y) in a.iter().zip(b) {
        total += x * y;
    }
    total
}

fn main() {
    println!("{}", dot(&[1.0, 2.0], &[3.0, 4.0]));
    println!("{}", dot(&[1.0, 2.0], &[3.0, 4.0, 5.0]));
}
$ cargo run -q
11
11
```

- `&[f64]` is a slice of any length, so both calls compile.
- `a.iter().zip(b)` pairs the elements of `a` with those of `b`, and stops at the end of the shorter one. `x` and `y` are references, `&f64`, and `x * y` multiplies the numbers they refer to.
- Both calls print 11, 1 × 3 + 2 × 4: the third number, 5, was ignored without a word.

## From a slice to an array

Data often arrives as a slice, such as the bytes of a network packet, and lesson 5's `TryFrom` converts it into an array when the length fits:

```console runnable
$ cat src/main.rs
fn main() {
    let packet: &[u8] = &[0xCA, 0xFE, 0x00, 0x2A, 0x01];
    let head: [u8; 2] = packet[..2].try_into().unwrap();
    println!("{head:x?}");
    let word: Result<[u8; 4], _> = packet[3..].try_into();
    println!("{word:?}");
    let number = u16::from_be_bytes(packet[2..4].try_into().unwrap());
    println!("{number}");
}
$ cargo run -q
[ca, fe]
Err(TryFromSliceError(()))
42
```

- `packet[..2]` is a slice of the first two bytes, and `try_into` converts it into an array: `[u8; N]` implements `TryFrom<&[u8]>`, and the annotation `[u8; 2]` makes `N` 2. The lengths match, so `unwrap` is safe here.
- `{head:x?}` is `Debug` with numbers in hexadecimal: `[ca, fe]`.
- `packet[3..]` has 2 bytes, not 4, so the conversion fails with a `TryFromSliceError`. Its field is private, and `Debug` shows it as `(())`.
- `u16::from_be_bytes` takes exactly two bytes, a `[u8; 2]`, so the compiler infers `N` from it with no annotation. "be" is big-endian, the first byte the high one: `0x00` and `0x2A` make 42.

## A capacity in the type

A struct can take a const parameter too. A `Buffer` holds up to `N` bytes, in an array inside the struct. A new package, `buffers`:

```console runnable
$ cargo new buffers
    Creating binary (application) `buffers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Buffer<const N: usize> {
    bytes: [u8; N],
    len: usize,
}

impl<const N: usize> Buffer<N> {
    fn new() -> Buffer<N> {
        Buffer {
            bytes: [0; N],
            len: 0,
        }
    }

    fn push(&mut self, byte: u8) -> Result<(), u8> {
        if self.len == N {
            return Err(byte);
        }
        self.bytes[self.len] = byte;
        self.len += 1;
        Ok(())
    }

    fn contents(&self) -> &[u8] {
        &self.bytes[..self.len]
    }
}

fn main() {
    let mut small = Buffer::<2>::new();
    println!(
        "{:?} {:?} {:?}",
        small.push(7),
        small.push(8),
        small.push(9)
    );
    println!("{:?}", small.contents());
    println!(
        "{} and {} bytes",
        size_of::<Buffer<2>>(),
        size_of::<Buffer<64>>()
    );
}
$ cargo run -q
Ok(()) Ok(()) Err(9)
[7, 8]
16 and 72 bytes
```

- `struct Buffer<const N: usize>` declares `N`, and the field `bytes: [u8; N]` uses it. `impl<const N: usize> Buffer<N>` declares it again for the impl, as `impl<T>` did for types.
- `[0; N]` is an array of `N` zeros. `push` compares `self.len` with `N`, and gives the byte back as `Err(byte)` when the buffer is full.
- `Buffer::<2>::new()` makes a buffer of two bytes: `7` and `8` fit, and `9` comes back.
- `contents` returns the bytes pushed so far, a slice of the array.
- `size_of` gives each type's size in bytes, and it grows with `N`: a `Buffer<64>` is 64 bytes and a `usize`, 72 in all. A `Buffer<2>` is 16: 2 bytes, 8 for the `usize`, and 6 bytes of padding, which keep the struct a multiple of 8 bytes long. [[types-and-layout]] covers padding. The bytes are all inside the struct, with nothing on the heap.

Each `N` makes a different type:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let mut small = Buffer::<2>::new();
    let large = Buffer::<64>::new();
    small = large;
    println!("{}", small.contents().len());
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:31:13
   |
31 |     small = large;
   |             ^^^^^ expected `2`, found `64`
   |
   = note: expected struct `Buffer<2>`
              found struct `Buffer<64>`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `buffers` (bin "buffers") due to 1 previous error
```

- E0308 again: "expected `2`, found `64`". The note names the types, `Buffer<2>` and `Buffer<64>`: same struct, different types, as `[u8; 2]` and `[u8; 64]` are.

## Expressions need braces

A const argument can be a literal, such as `2`, or a constant's name. Anything longer goes in braces. The program now uses a constant, `PAGE`:

```console runnable
$ sed -n '/^const PAGE/,$p' src/main.rs
const PAGE: usize = 16;

fn main() {
    let a = Buffer::<PAGE>::new();
    let b = Buffer::<{ PAGE * 2 }>::new();
    let c = Buffer::<PAGE * 2>::new();
    println!("{} {} {}", a.contents().len(), b.contents().len(), c.contents().len());
}
$ cargo build -q
error: expected one of `,` or `>`, found `*`
  --> src/main.rs:33:27
   |
33 |     let c = Buffer::<PAGE * 2>::new();
   |                           ^ expected one of `,` or `>`
   |
help: expressions must be enclosed in braces to be used as const generic arguments
   |
33 |     let c = Buffer::<{ PAGE * 2 }>::new();
   |                      +          +

error: could not compile `buffers` (bin "buffers") due to 1 previous error
```

- `Buffer::<PAGE>` works, and so does `Buffer::<{ PAGE * 2 }>`. `Buffer::<PAGE * 2>` is a syntax error, "expected one of `,` or `>`, found `*`", and the help adds the braces.
- The Reference: "The const expression must be a block expression (surrounded with braces) unless it is a single path segment (an IDENTIFIER) or a literal (with a possibly leading - token)." Inside `<…>` the parser expects types, and an expression such as `N > 2` would be ambiguous there: the braces mark where the expression ends.

## Let the compiler infer it

Where a const argument is expected, `_` asks the compiler to work it out. The Reference calls it the **inferred const**: "This asks the compiler to infer the const argument if possible based on surrounding information."

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let lengths: [usize; _] = [3, 1, 4, 1, 5];
    let mut buffer: Buffer<_> = Buffer::new();
    for n in lengths {
        buffer.push(n as u8).unwrap();
    }
    let full: &Buffer<5> = &buffer;
    println!("{:?}", full.contents());
}
$ cargo run -q
[3, 1, 4, 1, 5]
```

- `[usize; _]` lets the literal set the length, 5.
- `Buffer<_>` leaves `N` open, and the line `let full: &Buffer<5> = &buffer;` fixes it at 5. Without that line, or a `Buffer::<5>`, the compiler would have no way to know.
- `n as u8` casts each length to a byte, which can't lose anything for numbers this small.

## Limits: Default stops at 32

Const generics are recent, and parts of the standard library are older. The Rust blog, announcing them in 2021: "For a long time, even the standard library methods for arrays were limited to arrays of length at most 32 due to this problem." One trait is still stuck there. A new package, `limits`:

```console runnable
$ cargo new limits
    Creating binary (application) `limits` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let small: [u8; 32] = Default::default();
    let large: [u8; 33] = Default::default();
    println!("{} {}", small.len(), large.len());
}
$ cargo build -q
error[E0277]: the trait bound `[u8; 33]: Default` is not satisfied
 --> src/main.rs:3:27
  |
3 |     let large: [u8; 33] = Default::default();
  |                           ^^^^^^^^^^^^^^^^^^ the trait `Default` is not implemented for `[u8; 33]`
  |
  = help: the following other types implement trait `Default`:
            &[T]
            &mut [T]
            [T; 0]
            [T; 1]
            [T; 2]
            [T; 3]
            [T; 4]
            [T; 5]
          and 27 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- `[u8; 32]` has a default, 32 zeros, and `[u8; 33]` doesn't: E0277, "the trait bound `[u8; 33]: Default` is not satisfied".
- The help lists types that do implement `Default`: `[T; 0]`, `[T; 1]` and so on, one per size, up to 32 among the "27 others".

The array docs: "Arrays of sizes from 0 to 32 (inclusive) implement the Default trait if the element type allows it. As a stopgap, trait implementations are statically generated up to size 32." The impls are written by a macro in `core`:

```console runnable
$ grep -n -B2 -A3 'Default for \[T; $n\]' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/array/mod.rs"
501-    {$n:expr, $t:ident $($ts:ident)*} => {
502-        #[stable(since = "1.4.0", feature = "array_default")]
503:        impl<T> Default for [T; $n] where T: Default {
504-            fn default() -> [T; $n] {
505-                [$t::default(), $($ts::default()),*]
506-            }
--
510-    {$n:expr,} => {
511-        #[stable(since = "1.4.0", feature = "array_default")]
512:        impl<T> Default for [T; $n] {
513-            fn default() -> [T; $n] { [] }
514-        }
515-    };
```

- `impl<T> Default for [T; $n] where T: Default` is the macro's pattern: it writes one impl per size, with `$n` replaced by the number, `[$t::default(), …]` making each element.
- The second pattern, for size 0, has no `where T: Default`: an empty array has a default for any `T`. One impl for every `N` would need the bound, so the size-0 impl couldn't keep its looser rule without overlapping it, E0119 from lesson 4. The macro stays.
- `#[stable(since = "1.4.0", …)]`: these impls are from Rust 1.4, years before const generics.

Most array traits did move to const generics: the array docs list the traits that "Arrays of any size implement", such as `Debug`, `PartialEq` and `Hash`, and `Default` isn't among them.

## Limits: N stands alone in a type

`N` can't take part in arithmetic inside a type:

```console runnable
$ cat src/main.rs
fn append<const N: usize>(items: [i32; N], last: i32) -> [i32; N + 1] {
    let mut out = [0; N + 1];
    out[..N].copy_from_slice(&items);
    out[N] = last;
    out
}

fn main() {
    println!("{:?}", append([1, 2], 3));
}
$ cargo build -q
error: generic parameters may not be used in const operations
 --> src/main.rs:1:64
  |
1 | fn append<const N: usize>(items: [i32; N], last: i32) -> [i32; N + 1] {
  |                                                                ^ cannot perform const operation using `N`
  |
  = help: const parameters may only be used as standalone arguments here, i.e. `N`

error: generic parameters may not be used in const operations
 --> src/main.rs:2:23
  |
2 |     let mut out = [0; N + 1];
  |                       ^ cannot perform const operation using `N`
  |
  = help: const parameters may only be used as standalone arguments here, i.e. `N`

error: could not compile `limits` (bin "limits") due to 2 previous errors
```

- "generic parameters may not be used in const operations". `[i32; N + 1]` in the return type, and `[0; N + 1]`, an array repeat expression, both compute with `N`.
- The help: "const parameters may only be used as standalone arguments here, i.e. `N`". The Reference: "const parameters may only appear as a standalone argument inside of a type or array repeat expression."
- `out[N] = last` and `out[..N]` would be fine: in an ordinary expression, `N` is a value like any other. Only types and repeat lengths are limited.

## Limits: parameter types

```console runnable
$ cat src/main.rs
struct Label<const TEXT: &'static str>;

struct Rate<const PER_SECOND: f64>;

fn main() {}
$ cargo build -q
error: `&'static str` is forbidden as the type of a const generic parameter
 --> src/main.rs:1:26
  |
1 | struct Label<const TEXT: &'static str>;
  |                          ^^^^^^^^^^^^
  |
  = note: the only supported types are integers, `bool`, and `char`

error: `f64` is forbidden as the type of a const generic parameter
 --> src/main.rs:3:31
  |
3 | struct Rate<const PER_SECOND: f64>;
  |                               ^^^
  |
  = note: the only supported types are integers, `bool`, and `char`

error: could not compile `limits` (bin "limits") due to 2 previous errors
```

- "`&'static str` is forbidden as the type of a const generic parameter", and so is `f64`. "the only supported types are integers, `bool`, and `char`". The Reference lists them: `u8` to `u128`, `usize`, `i8` to `i128`, `isize`, `char` and `bool`.

The type also can't come from another parameter:

```console runnable
$ cat src/main.rs
fn repeat<T, const N: T>() {}

fn main() {}
$ cargo build -q
error[E0770]: the type of const parameters must not depend on other generic parameters
 --> src/main.rs:1:23
  |
1 | fn repeat<T, const N: T>() {}
  |                       ^ the type must not depend on the parameter `T`

For more information about this error, try `rustc --explain E0770`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- [E0770](https://doc.rust-lang.org/error_codes/E0770.html): "the type of const parameters must not depend on other generic parameters". `const N: T` would make `N`'s type whatever `T` is. The fix the error's explanation gives: "use a concrete type for the const parameter", such as `usize`.

## A default for N

A const parameter can have a default, written after `=`, as a type parameter can:

```console runnable
$ cat src/main.rs
struct Board<const SIZE: usize = 8> {
    cells: [[char; SIZE]; SIZE],
}

impl<const SIZE: usize> Board<SIZE> {
    fn new() -> Board<SIZE> {
        Board {
            cells: [['.'; SIZE]; SIZE],
        }
    }
}

fn main() {
    let chess: Board = Board::new();
    let go = Board::<19>::new();
    println!("{} and {}", chess.cells.len(), go.cells.len());
}
$ cargo run -q
8 and 19
```

- `struct Board<const SIZE: usize = 8>` makes `SIZE` 8 wherever `Board` is written without an argument. `let chess: Board` is such a place, so `chess` is an 8 by 8 board.
- `Board::<19>::new()` gives the argument, so `go` is 19 by 19.
- `[['.'; SIZE]; SIZE]` is an array of `SIZE` rows, each an array of `SIZE` dots: two repeat expressions with `SIZE` standalone in each.
- `impl<const SIZE: usize> Board<SIZE>` doesn't repeat the default: it's for every `SIZE`, 8 included.

## Check yourself

```quiz
id: what-n-is
question: "In `fn sum<const N: usize>(values: [i32; N]) -> i32`, what is `N`?"
options:
  - text: "A `usize` known at compile time, read from the argument's type, with one compiled `sum` per value"
    correct: true
  - text: "A variable that holds the array's length at run time"
    why: "`nm` shows `sum::<3>` and `sum::<5>`: each length is a separate compiled copy, with `N` fixed in it."
  - text: "A type, like `T`"
    why: "`N` is a value of type `usize`. `const` marks a value parameter."
explain: "The caller writes `sum([1, 2, 3])` and the compiler sets `N` to 3."
```

```quiz
id: arrays-vs-slices
question: "`dot(a: [f64; N], b: [f64; N])` and `dot(a: &[f64], b: &[f64])`, with `zip`. What happens to a call with lengths 2 and 3?"
options:
  - text: "The array version fails to compile with E0308; the slice version runs and ignores the extra number"
    correct: true
  - text: "Both fail to compile"
    why: "A slice's length isn't part of its type, so the compiler can't compare them."
  - text: "Both panic at run time"
    why: "`zip` stops at the shorter one without a panic, and the array version never compiles."
explain: "Two parameters with one `N` must have one length: the type says so."
```

```quiz
id: buffer-types
question: "Can a `Buffer<64>` be assigned to a variable of type `Buffer<2>`?"
options:
  - text: "No: `Buffer<2>` and `Buffer<64>` are different types, and it's E0308"
    correct: true
  - text: "Yes: both are `Buffer`s"
    why: "Every value of `N` makes a separate type, as `[u8; 2]` and `[u8; 64]` are."
  - text: "Yes, if the bytes fit"
    why: "The types are checked at compile time, before any bytes exist."
explain: "That's what makes the capacity part of the type: a function that takes a `Buffer<64>` accepts nothing else."
```

```quiz
id: const-arg-braces
question: "`const PAGE: usize = 16;` Which line compiles?"
options:
  - text: "`Buffer::<{ PAGE * 2 }>::new()`"
    correct: true
  - text: "`Buffer::<PAGE * 2>::new()`"
    why: "Only a literal or a single name may go bare. An expression needs braces: \"expected one of `,` or `>`, found `*`\"."
  - text: "`Buffer::<2.5>::new()`"
    why: "`N` is a `usize`, and the argument must be one too."
explain: "`Buffer::<PAGE>` and `Buffer::<32>` work without braces."
```

```quiz
id: inferred-const
question: "What does `_` mean in `let lengths: [usize; _] = [3, 1, 4];`?"
options:
  - text: "The inferred const: the compiler works out the length, 3, from the literal"
    correct: true
  - text: "An array of any length, decided at run time"
    why: "Array lengths are always fixed at compile time. `_` only leaves it to the compiler to fill in."
  - text: "Nothing: it's a syntax error"
    why: "`_` is accepted wherever a const argument is expected, and the compiler infers it."
explain: "The same `_` works in `Buffer<_>`, when something else fixes `N`."
```

```quiz
id: n-plus-one
question: "Why does `fn append<const N: usize>(items: [i32; N], last: i32) -> [i32; N + 1]` fail?"
options:
  - text: "In a type, a const parameter must stand alone: `N` works, `N + 1` doesn't"
    correct: true
  - text: "`N + 1` could overflow"
    why: "The error isn't about the value: it says \"generic parameters may not be used in const operations\", for any arithmetic."
  - text: "A function can't return an array"
    why: "It can: arrays are values. Only the length expression is the problem."
explain: "In the body, `N + 1` is fine as an ordinary value, such as an index. Only types and repeat lengths are limited."
```

```quiz
id: param-type
question: "Which can be the type of a const parameter?"
options:
  - text: "`char`"
    correct: true
  - text: "`f64`"
    why: "\"the only supported types are integers, `bool`, and `char`\"."
  - text: "`&'static str`"
    why: "Forbidden too, for now: the 2021 announcement expected this limit to be lifted one day."
explain: "The Reference lists them all: the integer types, `char` and `bool`."
```

```quiz
id: default-thirty-three
question: "`let a: [u8; 32] = Default::default();` compiles, and the same with `[u8; 33]` doesn't. Why?"
options:
  - text: "`Default` for arrays is written by a macro, one impl per size from 0 to 32"
    correct: true
  - text: "Arrays longer than 32 can't be created"
    why: "`[0u8; 33]`, or `[0u8; 1000]`, is fine. Only the `Default` impl is missing."
  - text: "`u8` has no default"
    why: "It does, 0, and `[u8; 32]` uses it."
explain: "The docs call it a stopgap. Most other array traits work for every length, through const generics."
```

```command
id: explain-e0770
question: Print rustc's full explanation of E0770, the error for a const parameter whose type depends on another generic parameter.
accept: [rustc --explain E0770]
pattern: '^rustc --explain E0770$'
placeholder: rustc …
```

## Practice

```task
id: one-transpose
title: One transpose for every size
goal: |
  `~/lab/crates/matrix` transposes matrices: a matrix is an array of rows, and its transpose turns the rows into columns, so `[[1, 2, 3], [4, 5, 6]]` becomes `[[1, 4], [2, 5], [3, 6]]`. There are two functions, `transpose_2x3` and `transpose_3x2`, with the same body; only the sizes differ. Replace them with one function, generic over both sizes:

  - `transpose(m)` takes an `R` by `C` matrix, `[[i32; C]; R]`, and returns its `C` by `R` transpose, `[[i32; R]; C]`, for any `R` and `C`
  - `transpose_2x3` and `transpose_3x2` are gone
hints:
  - "Two const parameters: `pub fn transpose<const R: usize, const C: usize>(m: [[i32; C]; R]) -> [[i32; R]; C]`. The caller doesn't write them: the compiler reads them off the argument."
  - "The body doesn't change, except for the sizes: `let mut out = [[0; R]; C];`. A const parameter can be an array's length anywhere a literal could."
folder: /home/learner/lab/crates/matrix
setup: |
  @include shared/const-generics.sh
checks:
  - name: transpose passes the tests
    run: |
      sy-test /home/learner/lab/crates/matrix <<'RS'
      use matrix::transpose;

      #[test]
      fn rectangles() {
          assert_eq!(transpose([[1, 2, 3], [4, 5, 6]]), [[1, 4], [2, 5], [3, 6]]);
          assert_eq!(transpose([[1, 4], [2, 5], [3, 6]]), [[1, 2, 3], [4, 5, 6]]);
      }

      #[test]
      fn any_size() {
          assert_eq!(transpose([[7]]), [[7]]);
          assert_eq!(transpose([[1, 2, 3, 4]]), [[1], [2], [3], [4]]);
          let t: [[i32; 4]; 5] = transpose([[1; 5]; 4]);
          assert_eq!(t, [[1; 4]; 5]);
      }

      #[test]
      fn twice_is_the_same() {
          let m = [[1, 2], [3, 4], [5, 6], [7, 8]];
          assert_eq!(transpose(transpose(m)), m);
      }
      RS
    expect: ok
  - name: The two copies are gone
    run: grep -c -E 'fn transpose_[0-9]' /home/learner/lab/crates/matrix/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/matrix
    expect: ok
solution: |
  cd /home/learner/lab/crates/matrix
  cat > src/lib.rs <<'RS'
  /// The transpose of an `R` by `C` matrix: row `r`, column `c` becomes row `c`, column `r`.
  pub fn transpose<const R: usize, const C: usize>(m: [[i32; C]; R]) -> [[i32; R]; C] {
      let mut out = [[0; R]; C];
      for (r, row) in m.iter().enumerate() {
          for (c, value) in row.iter().enumerate() {
              out[c][r] = *value;
          }
      }
      out
  }
  RS
  cargo build
```

```task
id: capacity-in-the-type
title: The capacity in the type
goal: |
  `~/lab/crates/bounded` has a `Stack<T>` that holds at most `capacity` items, and keeps the capacity in a field. Two stacks with different capacities are the same type, and each carries a `usize` it never changes. Move the capacity into the type, as a const parameter:

  - `Stack<T, N>` holds at most `N` items, and `Stack::<char, 2>::new()` makes an empty one: `new` takes no arguments
  - `push`, `pop`, `len` and `is_empty` work as before, and `push` on a full stack gives the item back, as `Err(item)`
  - `capacity()` is `N`, and the struct has no capacity field: a `Stack<u8, 1>` is the size of a `Vec<u8>`
  - `Stack::default()` makes an empty stack too. Clippy's `new_without_default` lint asks for it once `new` takes no arguments
hints:
  - "`pub struct Stack<T, const N: usize> { items: Vec<T> }`, and the impl block declares both parameters: `impl<T, const N: usize> Stack<T, N>`."
  - "Inside the impl, `N` is a value: `if self.items.len() == N`, and `capacity` returns `N`."
  - "`impl<T, const N: usize> Default for Stack<T, N>`, with `Stack::new()` as the body."
folder: /home/learner/lab/crates/bounded
setup: |
  @include shared/const-generics.sh
checks:
  - name: Stack passes the tests
    run: |
      sy-test /home/learner/lab/crates/bounded <<'RS'
      use bounded::Stack;

      #[test]
      fn push_and_pop() {
          let mut stack: Stack<char, 2> = Stack::new();
          assert!(stack.is_empty());
          assert_eq!(stack.push('a'), Ok(()));
          assert_eq!(stack.push('b'), Ok(()));
          assert_eq!(stack.push('c'), Err('c'));
          assert_eq!(stack.len(), 2);
          assert_eq!(stack.pop(), Some('b'));
          assert_eq!(stack.push('d'), Ok(()));
      }

      #[test]
      fn the_capacity_is_in_the_type() {
          let small = Stack::<String, 1>::new();
          let large: Stack<String, 100> = Stack::default();
          assert_eq!((small.capacity(), large.capacity()), (1, 100));
          assert_eq!(std::mem::size_of::<Stack<u8, 1>>(), std::mem::size_of::<Vec<u8>>());
      }

      #[test]
      fn zero_capacity() {
          let mut none: Stack<u8, 0> = Stack::new();
          assert_eq!(none.push(1), Err(1));
          assert_eq!(none.pop(), None);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/bounded
    expect: ok
solution: |
  cd /home/learner/lab/crates/bounded
  cat > src/lib.rs <<'RS'
  /// A stack that holds at most `N` items.
  pub struct Stack<T, const N: usize> {
      items: Vec<T>,
  }

  impl<T, const N: usize> Stack<T, N> {
      /// An empty stack that holds at most `N` items.
      pub fn new() -> Stack<T, N> {
          Stack { items: Vec::new() }
      }

      /// Puts `item` on top, or gives it back when the stack is full.
      pub fn push(&mut self, item: T) -> Result<(), T> {
          if self.items.len() == N {
              return Err(item);
          }
          self.items.push(item);
          Ok(())
      }

      /// Takes the top item off, or `None` when the stack is empty.
      pub fn pop(&mut self) -> Option<T> {
          self.items.pop()
      }

      pub fn len(&self) -> usize {
          self.items.len()
      }

      pub fn is_empty(&self) -> bool {
          self.items.is_empty()
      }

      pub fn capacity(&self) -> usize {
          N
      }
  }

  impl<T, const N: usize> Default for Stack<T, N> {
      fn default() -> Stack<T, N> {
          Stack::new()
      }
  }
  RS
  cargo build
```

```task
id: one-function-for-every-width
title: Read fields of any width
goal: |
  `~/lab/crates/header` reads the header at the start of a file: a 4-byte magic number at offset 0, a 2-byte version at offset 4 and a 4-byte length at offset 6, both most significant byte first. Each of `magic`, `version` and `length` checks the length of the slice and copies its bytes out one index at a time. Write one generic function that does the copying for any width, and use it in all three:

  - `take::<N>(bytes, at)` returns the `N` bytes at offset `at` as a `[u8; N]`, or `None` when the slice is too short, for any `N`
  - `magic`, `version` and `length` return what they did before, and use `take` instead of indexing: there is no `bytes[` left
hints:
  - "`pub fn take<const N: usize>(bytes: &[u8], at: usize) -> Option<[u8; N]>`. `bytes.get(at..at + N)` is the slice, or `None` when it runs past the end."
  - "A slice of the right length converts into an array with `TryFrom`: `slice.try_into()` is `Ok([u8; N])` when the lengths match. `.ok()` turns the `Result` into an `Option`."
  - "`u16::from_be_bytes` takes a `[u8; 2]`, so in `u16::from_be_bytes(take(bytes, 4)?)` the compiler infers `N` is 2."
folder: /home/learner/lab/crates/header
setup: |
  @include shared/const-generics.sh
checks:
  - name: take and the fields pass the tests
    run: |
      sy-test /home/learner/lab/crates/header <<'RS'
      use header::{length, magic, take, version};

      const FILE: [u8; 12] = [0x89, b'P', b'N', b'G', 0, 3, 0, 0, 1, 0, 0xAA, 0xBB];

      #[test]
      fn take_any_width() {
          assert_eq!(take::<2>(&FILE, 0), Some([0x89, b'P']));
          assert_eq!(take::<3>(&FILE, 9), Some([0, 0xAA, 0xBB]));
          assert_eq!(take::<0>(&FILE, 12), Some([]));
          assert_eq!(take::<4>(&FILE, 10), None);
          assert_eq!(take::<1>(&FILE, 12), None);
      }

      #[test]
      fn fields() {
          assert_eq!(magic(&FILE), Some(*b"\x89PNG"));
          assert_eq!(version(&FILE), Some(3));
          assert_eq!(length(&FILE), Some(256));
      }

      #[test]
      fn short_files() {
          assert_eq!(magic(&FILE[..3]), None);
          assert_eq!(version(&FILE[..5]), None);
          assert_eq!(length(&FILE[..9]), None);
      }
      RS
    expect: ok
  - name: No byte is indexed by hand
    run: grep -c 'bytes\[' /home/learner/lab/crates/header/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/header
    expect: ok
solution: |
  cd /home/learner/lab/crates/header
  cat > src/lib.rs <<'RS'
  /// The `N` bytes at offset `at`, or `None` when `bytes` is too short.
  pub fn take<const N: usize>(bytes: &[u8], at: usize) -> Option<[u8; N]> {
      bytes.get(at..at + N)?.try_into().ok()
  }

  /// The first 4 bytes of a file: its magic number, which says what kind of file it is.
  pub fn magic(bytes: &[u8]) -> Option<[u8; 4]> {
      take(bytes, 0)
  }

  /// The format's version: 2 bytes at offset 4, most significant first.
  pub fn version(bytes: &[u8]) -> Option<u16> {
      Some(u16::from_be_bytes(take(bytes, 4)?))
  }

  /// The length of the data: 4 bytes at offset 6, most significant first.
  pub fn length(bytes: &[u8]) -> Option<u32> {
      Some(u32::from_be_bytes(take(bytes, 6)?))
  }
  RS
  cargo build
```
