---
id: unsafe-superpowers
title: "Unsafe superpowers"
summary: "`unsafe` unlocks five operations the compiler can't check, and nothing else. This lesson dereferences raw pointers, calls an `unsafe fn` and writes one, with its `# Safety` section and the `unsafe` blocks the 2024 edition asks for inside it, counts in a `static mut`, implements an `unsafe trait` and reads a union's field. It shows what `unsafe` leaves on, the borrow checker and bounds checks among them, and watches a function whose `unsafe` block is fine and whose `if` isn't fail under Miri."
minutes: 50
objectives:
  - "Name the five things `unsafe` allows, and the ones the Reference adds to them"
  - "Dereference a raw pointer, call an `unsafe fn`, use a `static mut`, implement an `unsafe trait` and read a union's field"
  - "Show that `unsafe` leaves the borrow checker, the type checker and bounds checks on"
  - "Write an `unsafe fn` with a `# Safety` section, and `unsafe` blocks inside it with a `SAFETY` comment each"
  - "Explain soundness, and why it can depend on safe code round an `unsafe` block"
sources:
  - title: "The Rust Programming Language, Unsafe Rust"
    url: https://doc.rust-lang.org/book/ch20-01-unsafe-rust.html
  - title: "The Rust Reference, Unsafety"
    url: https://doc.rust-lang.org/reference/unsafety.html
  - title: "The Rust Reference, The unsafe keyword"
    url: https://doc.rust-lang.org/reference/unsafe-keyword.html
  - title: "The Rustonomicon, How Safe and Unsafe Interact"
    url: https://doc.rust-lang.org/nomicon/safe-unsafe-meaning.html
  - title: "The Rustonomicon, Working with Unsafe"
    url: https://doc.rust-lang.org/nomicon/working-with-unsafe.html
  - title: "The Edition Guide, unsafe_op_in_unsafe_fn warning"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-op-in-unsafe-fn.html
resources:
  - title: "The Rustonomicon"
    url: https://doc.rust-lang.org/nomicon/
    kind: book
    note: "The official guide to unsafe Rust: what unsafe code may and may not do, and how to write it so that safe code can't misuse it. This module follows it closely."
---

## Two languages in one

Every program so far has been checked by the compiler for memory safety. Some correct programs can't be: the checks are conservative, and some work, such as talking to hardware or to C, is outside what they can see. The Book: "Rust has a second language hidden inside it that doesn’t enforce these memory safety guarantees: It’s called unsafe Rust and works just like regular Rust but gives us extra superpowers."

The Book lists five, the operations an `unsafe` block allows:

- "Dereference a raw pointer."
- "Call an unsafe function or method."
- "Access or modify a mutable static variable."
- "Implement an unsafe trait."
- "Access fields of unions."

The Reference's list is longer, since the language has grown: it adds "Calling a safe function marked with a target_feature from a function that does not have a target_feature attribute enabling the same features", "Declaring an extern block", and "Applying an unsafe attribute to an item". The module on FFI comes to the last two.

The Rustonomicon on what the five have in common: "The reason these operations are relegated to Unsafe is that misusing any of these things will cause the ever dreaded Undefined Behavior." Lesson 3 of this module is about undefined behaviour. This one goes through the five. `~/lab/powers` is a binary for trying them.

## Dereferencing a raw pointer

A raw pointer, `*const T` or `*mut T`, is like a reference that the compiler doesn't check: it may be null, dangle, or point where a `&mut` also points. `&raw const` and `&raw mut` make one from a place. Making one is safe, and reading through it isn't:

```console runnable
$ cargo new powers
    Creating binary (application) `powers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let mut num = 5;
    let r1 = &raw const num;
    let r2 = &raw mut num;
    println!("r1 is: {}", *r1);
    println!("r2 is: {}", *r2);
}
$ cargo build -q
error[E0133]: dereference of raw pointer is unsafe and requires unsafe block
 --> src/main.rs:5:27
  |
5 |     println!("r1 is: {}", *r1);
  |                           ^^^ dereference of raw pointer
  |
  = note: raw pointers may be null, dangling or unaligned; they can violate aliasing rules and cause data races: all of these are undefined behavior

error[E0133]: dereference of raw pointer is unsafe and requires unsafe block
 --> src/main.rs:6:27
  |
6 |     println!("r2 is: {}", *r2);
  |                           ^^^ dereference of raw pointer
  |
  = note: raw pointers may be null, dangling or unaligned; they can violate aliasing rules and cause data races: all of these are undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `powers` (bin "powers") due to 2 previous errors
```

- `&raw const num` is a `*const i32`, and `&raw mut num` a `*mut i32`, both to `num`. Those two lines compile.
- `*r1` is E0133, "dereference of raw pointer is unsafe and requires unsafe block", and so is `*r2`.
- The note says what the block is for: "raw pointers may be null, dangling or unaligned; they can violate aliasing rules and cause data races: all of these are undefined behavior".

```console runnable
$ cat src/main.rs
fn main() {
    let mut num = 5;
    let r1 = &raw const num;
    let r2 = &raw mut num;
    unsafe {
        *r2 += 1;
        println!("r1 is: {}", *r1);
        println!("r2 is: {}", *r2);
    }
    println!("num is: {num}");
}
$ cargo run -q
r1 is: 6
r2 is: 6
num is: 6
```

- Inside `unsafe { ... }`, both dereferences compile. `*r2 += 1` writes through the `*mut`, and `*r1` reads the same place: 6.
- With references, a `&` and a `&mut` to `num` couldn't both be used here. Raw pointers aren't checked for that. The Book: "With raw pointers, we can create a mutable pointer and an immutable pointer to the same location and change data through the mutable pointer, potentially creating a data race. Be careful!"
- These two point at a local that's alive, so reading through them is fine. That's what the `unsafe` block claims, and the compiler takes its word for it.

The next lesson is about raw pointers.

## What unsafe leaves on

An `unsafe` block allows the five operations, and changes nothing else. The Book: "It’s important to understand that unsafe doesn’t turn off the borrow checker or disable any of Rust’s other safety checks: If you use a reference in unsafe code, it will still be checked."

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    unsafe {
        let first = &mut v[0];
        let second = &mut v[1];
        *first += *second;
    }
    println!("{v:?}");
}
$ cargo build -q
warning: unnecessary `unsafe` block
 --> src/main.rs:3:5
  |
3 |     unsafe {
  |     ^^^^^^ unnecessary `unsafe` block
  |
  = note: `#[warn(unused_unsafe)]` (part of `#[warn(unused)]`) on by default

error[E0499]: cannot borrow `v` as mutable more than once at a time
 --> src/main.rs:5:27
  |
4 |         let first = &mut v[0];
  |                          - first mutable borrow occurs here
5 |         let second = &mut v[1];
  |                           ^ second mutable borrow occurs here
6 |         *first += *second;
  |         ----------------- first borrow later used here
  |
  = help: use `.split_at_mut(position)` to obtain two mutable non-overlapping sub-slices

For more information about this error, try `rustc --explain E0499`.
error: could not compile `powers` (bin "powers") due to 1 previous error; 1 warning emitted
```

- Two `&mut`s into `v`, in an `unsafe` block: E0499, as anywhere else.
- The warning, "unnecessary `unsafe` block", says the block allows nothing that's used: there's no raw pointer, union or `unsafe fn` in it.

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3];
    let i = v.len();
    let x = unsafe { v[i] };
    println!("{x}");
}
$ cargo run -q
warning: unnecessary `unsafe` block
 --> src/main.rs:4:13
  |
4 |     let x = unsafe { v[i] };
  |             ^^^^^^ unnecessary `unsafe` block
  |
  = note: `#[warn(unused_unsafe)]` (part of `#[warn(unused)]`) on by default


thread 'main' (5453) panicked at src/main.rs:4:23:
index out of bounds: the len is 3 but the index is 3
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `v[i]` with `i` equal to the length panics in an `unsafe` block too: "index out of bounds: the len is 3 but the index is 3". Indexing is safe, and checks the index whatever block it's in.
- The same "unnecessary `unsafe` block" warning: indexing a `Vec` isn't one of the five.
- The unchecked index is a different method, `get_unchecked`, which is an `unsafe fn`.

## Unsafe functions

An `unsafe fn` is a function with a condition its callers must meet, which the compiler can't check. The Reference: "Unsafe functions are functions that are not safe in all contexts and/or for all possible inputs. We say they have extra safety conditions, which are requirements that must be upheld by all callers and that the compiler does not check." The condition goes in its documentation, in a section headed `# Safety`:

```console runnable
$ cat src/main.rs
/// The element at `index`, without checking that it's there.
///
/// # Safety
///
/// `index` must be less than `values.len()`.
unsafe fn at(values: &[u32], index: usize) -> u32 {
    unsafe { *values.get_unchecked(index) }
}

fn main() {
    let values = [10, 20, 30];
    println!("{}", at(&values, 1));
}
$ cargo build -q
error[E0133]: call to unsafe function `at` is unsafe and requires unsafe block
  --> src/main.rs:12:20
   |
12 |     println!("{}", at(&values, 1));
   |                    ^^^^^^^^^^^^^^ call to unsafe function
   |
   = note: consult the function's documentation for information on how to avoid undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `powers` (bin "powers") due to 1 previous error
```

- `at` reads `values[index]` with `get_unchecked`, which doesn't check the index, so it's `unsafe` too: `index` must be less than the length.
- Calling it outside an `unsafe` block is E0133: "call to unsafe function `at` is unsafe and requires unsafe block".
- The note: "consult the function's documentation for information on how to avoid undefined behavior". The `# Safety` section is that documentation.

```console runnable
$ cat src/main.rs
/// The element at `index`, without checking that it's there.
///
/// # Safety
///
/// `index` must be less than `values.len()`.
unsafe fn at(values: &[u32], index: usize) -> u32 {
    unsafe { *values.get_unchecked(index) }
}

fn main() {
    let values = [10, 20, 30];
    // SAFETY: 1 is less than values.len(), which is 3
    let second = unsafe { at(&values, 1) };
    println!("{second}");
}
$ cargo run -q
20
```

- The `unsafe` block is the caller's promise that it met the condition. The Book: "With the unsafe block, we’re asserting to Rust that we’ve read the function’s documentation, we understand how to use it properly, and we’ve verified that we’re fulfilling the contract of the function."
- The `// SAFETY:` comment says why the promise holds: 1 is less than 3. The Book: "whenever we perform an unsafe operation, it is idiomatic to write a comment starting with SAFETY to explain how the safety rules are upheld."

`at`'s own body uses `unsafe { ... }` round `get_unchecked`, though `at` is `unsafe` already. Without it:

```console runnable
$ cat src/main.rs
/// The element at `index`, without checking that it's there.
///
/// # Safety
///
/// `index` must be less than `values.len()`.
unsafe fn at(values: &[u32], index: usize) -> u32 {
    *values.get_unchecked(index)
}

fn main() {
    let values = [10, 20, 30];
    // SAFETY: 1 is less than values.len(), which is 3
    let second = unsafe { at(&values, 1) };
    println!("{second}");
}
$ cargo build -q
warning[E0133]: call to unsafe function `core::slice::<impl [T]>::get_unchecked` is unsafe and requires unsafe block
 --> src/main.rs:7:6
  |
7 |     *values.get_unchecked(index)
  |      ^^^^^^^^^^^^^^^^^^^^^^^^^^^ call to unsafe function
  |
  = note: consult the function's documentation for information on how to avoid undefined behavior
note: an unsafe function restricts its caller, but its body is safe by default
 --> src/main.rs:6:1
  |
6 | unsafe fn at(values: &[u32], index: usize) -> u32 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-op-in-unsafe-fn.html>
  = note: `#[warn(unsafe_op_in_unsafe_fn)]` (part of `#[warn(rust_2024_compatibility)]`) on by default

For more information about this error, try `rustc --explain E0133`.
```

- A warning, still E0133: "call to unsafe function `core::slice::<impl [T]>::get_unchecked` is unsafe and requires unsafe block". It compiles, and the program would run.
- The notes say why: "an unsafe function restricts its caller, but its body is safe by default", and the lint is `unsafe_op_in_unsafe_fn`, on by default.
- That's the 2024 edition's rule. The Edition Guide: "The unsafe function keyword was performing two roles. One was to declare that calling the function requires unsafe, and that the caller is responsible to uphold additional safety requirements. The other role was to allow the use of unsafe operations inside of the function. This second role was determined to be too risky without explicit unsafe blocks."

So the `unsafe` on a function is a promise asked of callers, and the `unsafe` on a block is a promise made. The Reference: "Unsafe blocks are the logical dual to unsafe functions: where unsafe functions define a proof obligation that callers must uphold, unsafe blocks state that all relevant proof obligations of functions or operations called inside the block have been discharged."

## Mutable statics

A `static` is a global variable, with one address for the whole program. Reading an immutable one is safe. A `static mut` can be changed from anywhere, and from any thread, so using it is unsafe:

```console runnable
$ cat src/main.rs
static mut COUNTER: u32 = 0;

fn main() {
    COUNTER += 3;
    println!("COUNTER: {}", COUNTER);
}
$ cargo build -q
error[E0133]: use of mutable static is unsafe and requires unsafe block
 --> src/main.rs:4:5
  |
4 |     COUNTER += 3;
  |     ^^^^^^^ use of mutable static
  |
  = note: mutable statics can be mutated by multiple threads: aliasing violations or data races will cause undefined behavior

error[E0133]: use of mutable static is unsafe and requires unsafe block
 --> src/main.rs:5:29
  |
5 |     println!("COUNTER: {}", COUNTER);
  |                             ^^^^^^^ use of mutable static
  |
  = note: mutable statics can be mutated by multiple threads: aliasing violations or data races will cause undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `powers` (bin "powers") due to 2 previous errors
```

- `COUNTER += 3` and reading `COUNTER` are both E0133: "use of mutable static is unsafe and requires unsafe block".
- The note says why: "mutable statics can be mutated by multiple threads: aliasing violations or data races will cause undefined behavior".

The Book's version puts the change in an `unsafe fn`, whose `# Safety` section says it may be called from one thread at a time:

```console runnable
$ cat src/main.rs
static mut COUNTER: u32 = 0;

/// Adds `inc` to the count.
///
/// # Safety
///
/// Only one thread may call it at a time.
unsafe fn add_to_count(inc: u32) {
    unsafe {
        COUNTER += inc;
    }
}

fn main() {
    // SAFETY: only main's thread calls it
    unsafe {
        add_to_count(3);
        println!("COUNTER: {}", COUNTER);
    }
}
$ cargo build -q
error: creating a shared reference to mutable static
  --> src/main.rs:18:33
   |
18 |         println!("COUNTER: {}", COUNTER);
   |                                 ^^^^^^^ shared reference to mutable static
   |
   = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
   = help: use a type that relies on "interior mutability" instead; to read more on this, visit <https://doc.rust-lang.org/reference/interior-mutability.html>
   = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
   = note: `#[deny(static_mut_refs)]` (part of `#[deny(rust_2024_compatibility)]`) on by default

error: could not compile `powers` (bin "powers") due to 1 previous error
```

- The `unsafe` block allows using `COUNTER`, and the 2024 edition still rejects the `println!`: "creating a shared reference to mutable static". `println!` takes a reference to what it prints, and the lint `static_mut_refs`, an error by default, denies a reference to a `static mut`.
- The note says why: "shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives".
- The help points elsewhere, to a type with interior mutability, such as an atomic or a `Mutex`, instead of a `static mut`.

```console runnable
$ cat src/main.rs
static mut COUNTER: u32 = 0;

/// Adds `inc` to the count.
///
/// # Safety
///
/// Only one thread may call it at a time.
unsafe fn add_to_count(inc: u32) {
    unsafe {
        COUNTER += inc;
    }
}

fn main() {
    // SAFETY: only main's thread calls it, or reads COUNTER
    let count = unsafe {
        add_to_count(3);
        add_to_count(4);
        COUNTER
    };
    println!("COUNTER: {count}");
}
$ cargo run -q
COUNTER: 7
```

- Reading `COUNTER` by value copies the `u32` out, and makes no reference: `let count = unsafe { ...; COUNTER };` compiles, and prints 7.
- The Book: "Where possible, it’s preferable to use the concurrency techniques and thread-safe smart pointers we discussed in Chapter 16 so that the compiler checks that data access from different threads is done safely." Lesson 7 of this module replaces `static mut` with an atomic, and with a `Mutex`.

## Unsafe traits

An `unsafe trait` has a condition that its implementations must meet. The Reference: "An unsafe trait is a trait that comes with extra safety conditions that must be upheld by implementations of the trait." So code that uses the trait may count on it, even in an `unsafe` block. `Zeroable` says a value of all-zero bytes is a valid one, and its `zeroed` makes one with `std::mem::zeroed`, which is only sound when that's true:

```console runnable
$ cat src/main.rs
/// A type for which all-zero bytes are a valid value.
///
/// # Safety
///
/// A value whose bytes are all zero must be a valid `Self`: no references, `Box`es or `NonZero`s,
/// and no enum without a variant whose discriminant is 0.
unsafe trait Zeroable: Sized {
    fn zeroed() -> Self {
        // SAFETY: the trait's contract says all-zero bytes are a valid `Self`
        unsafe { std::mem::zeroed() }
    }
}

struct Point {
    x: i32,
    y: i32,
}

impl Zeroable for Point {}

fn main() {
    let origin = Point::zeroed();
    println!("({}, {})", origin.x, origin.y);
}
$ cargo build -q
error[E0200]: the trait `Zeroable` requires an `unsafe impl` declaration
  --> src/main.rs:19:1
   |
19 | impl Zeroable for Point {}
   | ^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: the trait `Zeroable` enforces invariants that the compiler can't check. Review the trait documentation and make sure this implementation upholds those invariants before adding the `unsafe` keyword
help: add `unsafe` to this trait implementation
   |
19 | unsafe impl Zeroable for Point {}
   | ++++++

For more information about this error, try `rustc --explain E0200`.
error: could not compile `powers` (bin "powers") due to 1 previous error
```

- E0200: "the trait `Zeroable` requires an `unsafe impl` declaration". The help writes it: `unsafe impl Zeroable for Point {}`.
- The note says what adding it means: "the trait `Zeroable` enforces invariants that the compiler can't check. Review the trait documentation and make sure this implementation upholds those invariants before adding the `unsafe` keyword".
- Implementing it is the promise, so the implementation is what's marked `unsafe`. Calling `zeroed` isn't: it's a safe method, made sound by the promise.

```console runnable
$ cat src/main.rs
/// A type for which all-zero bytes are a valid value.
///
/// # Safety
///
/// A value whose bytes are all zero must be a valid `Self`: no references, `Box`es or `NonZero`s,
/// and no enum without a variant whose discriminant is 0.
unsafe trait Zeroable: Sized {
    fn zeroed() -> Self {
        // SAFETY: the trait's contract says all-zero bytes are a valid `Self`
        unsafe { std::mem::zeroed() }
    }
}

struct Point {
    x: i32,
    y: i32,
}

// SAFETY: two i32s, each valid as zero
unsafe impl Zeroable for Point {}
// SAFETY: a u32 is valid as zero
unsafe impl Zeroable for u32 {}
// SAFETY: a u8 is valid as zero, and so an array of them
unsafe impl Zeroable for [u8; 4] {}

fn main() {
    let origin = Point::zeroed();
    println!("({}, {})", origin.x, origin.y);
    println!("{}", u32::zeroed());
    println!("{:?}", <[u8; 4]>::zeroed());
}
$ cargo run -q
(0, 0)
0
[0, 0, 0, 0]
```

- `Point`, `u32` and `[u8; 4]` are each valid as zeros, so each `unsafe impl` keeps the promise its `SAFETY` comment gives: `(0, 0)`, `0` and `[0, 0, 0, 0]`.
- An `unsafe impl Zeroable for &u8` would compile too, and `<&u8>::zeroed()` would then make a null reference, which is undefined behaviour. The compiler can't tell the two apart: that's what the `unsafe` is for.

The Rustonomicon on when to make a trait `unsafe`: "If unsafe code can’t reasonably expect to defend against a broken implementation of the trait, then marking the trait unsafe is a reasonable choice." `Send` and `Sync` are the standard library's best known `unsafe trait`s: "Send and Sync are marked unsafe because thread safety is a fundamental property that unsafe code can’t possibly hope to defend against in the way it could defend against a buggy Ord implementation." Lesson 7 implements them.

## Unions

A union is like a struct whose fields share the same memory: one value, readable as any of their types. Writing a field is safe. Reading one isn't, since the compiler can't know which was written:

```console runnable
$ cat src/main.rs
union Bits {
    float: f32,
    int: u32,
}

fn main() {
    let bits = Bits { float: 1.0 };
    println!("{:#010x}", bits.int);
}
$ cargo build -q
error[E0133]: access to union field is unsafe and requires unsafe block
 --> src/main.rs:8:26
  |
8 |     println!("{:#010x}", bits.int);
  |                          ^^^^^^^^ access to union field
  |
  = note: the field may not be properly initialized: using uninitialized data will cause undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `powers` (bin "powers") due to 1 previous error
```

- E0133: "access to union field is unsafe and requires unsafe block".
- The note: "the field may not be properly initialized: using uninitialized data will cause undefined behavior".

```console runnable
$ cat src/main.rs
union Bits {
    float: f32,
    int: u32,
}

fn main() {
    let mut bits = Bits { float: 1.0 };
    // SAFETY: every bit pattern is a valid u32
    println!("{:#010x}", unsafe { bits.int });
    bits.int = 0x4049_0fdb;
    // SAFETY: every bit pattern is a valid f32
    println!("{}", unsafe { bits.float });
}
$ cargo run -q
0x3f800000
3.1415927
```

- `bits` was made from `float: 1.0`. Reading `int` gives the same 4 bytes as a `u32`: `0x3f800000`, the bits of `1.0` in IEEE 754. Every bit pattern is a valid `u32`, so the read is fine, as its `SAFETY` comment says.
- `bits.int = 0x4049_0fdb` is an assignment, and needs no `unsafe`. Read back as an `f32`, those bits are π: `3.1415927`.
- The Reference allows "Accessing a field of a union, other than to assign to it." only in `unsafe`. Lesson 7 comes back to unions.

## Sound and unsound

A function with `unsafe` inside is **sound** if no safe code that calls it can cause undefined behaviour. The Rustonomicon: "We say that such a correct unsafely implemented function is sound, meaning that safe code cannot cause Undefined Behavior through it (which, remember, is the single fundamental property of Safe Rust)." Its example is an `index` that checks the index and then reads it unchecked, with one character changed, `<=` for `<`:

```console runnable
$ cat src/main.rs
fn index(idx: usize, arr: &[u8]) -> Option<u8> {
    if idx <= arr.len() {
        unsafe { Some(*arr.get_unchecked(idx)) }
    } else {
        None
    }
}

fn main() {
    let arr = [1, 2, 3];
    println!("{:?}", index(2, &arr));
    println!("{:?}", index(3, &arr));
}
$ cargo run -q
Some(3)

thread 'main' (5707) panicked at src/main.rs:3:28:
unsafe precondition(s) violated: slice::get_unchecked requires that the index is within the slice

This indicates a bug in the program. This Undefined Behavior check is optional, and cannot be relied on for safety.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- `index(3, &arr)` passes the check, `3 <= 3`, and `get_unchecked(3)` reads past the end of a 3-element array.
- A debug build catches it: "unsafe precondition(s) violated: slice::get_unchecked requires that the index is within the slice". The standard library checks some of its `unsafe fn`s' conditions in debug builds, and aborts when one is broken. The message says not to count on it: "This Undefined Behavior check is optional, and cannot be relied on for safety."
- It's a panic that can't unwind, "thread caused non-unwinding panic. aborting.", so the process is aborted, and the shell reports `Aborted`.

```console runnable
$ cargo run -q --release
Some(3)
Trace/breakpoint trap
```

- A release build has no precondition check, and doesn't read a byte past the array either: after `Some(3)`, the shell reports `Trace/breakpoint trap`, the program stopped by a trap instruction.
- The optimizer may assume that undefined behaviour never happens. Inlined into `main`, `index(3, &arr)` reads index 3 of a 3-element array, which can't happen in a correct program, so the code built for it is a trap. That's what this compiler did with this program, not a promise: undefined behaviour has no defined result, and another version, or a change elsewhere, could print a stray byte and carry on. Lesson 3 is about this.

Miri, an interpreter for Rust that checks every operation as the program runs, finds it whatever the build. It needs the nightly toolchain, so it's `cargo +nightly miri run`:

```console runnable
$ cargo +nightly miri run -q
Some(3)

thread 'main' (1000) panicked at src/main.rs:3:28:
unsafe precondition(s) violated: slice::get_unchecked requires that the index is within the slice

This indicates a bug in the program. This Undefined Behavior check is optional, and cannot be relied on for safety.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
thread caused non-unwinding panic. aborting.
error: abnormal termination: the program aborted execution
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/panicking.rs:833:9
    |
833 |         crate::process::abort();
    |         ^^^^^^^^^^^^^^^^^^^^^^^ abnormal termination occurred here
    |
    = note: stack backtrace:
            0: std::panicking::panic_with_hook
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/panicking.rs:833:9: 833:32
            1: std::panicking::panic_handler::{closure#0}
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/panicking.rs:678:13: 683:14
            2: std::sys::backtrace::__rust_end_short_backtrace::<{closure@std::panicking::panic_handler::{closure#0}}, !>
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/backtrace.rs:182:18: 182:21
            3: std::panicking::panic_handler
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/panicking.rs:676:5: 692:7
            4: index
                at src/main.rs:3:24: 3:46
            5: main
                at src/main.rs:12:22: 12:36

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ cargo +nightly miri run -q --release
warning: Miri does not support optimizations: the opt-level is ignored. The only effect of selecting a Cargo profile that enables optimizations (such as --release) is to apply its remaining settings, such as whether debug assertions and overflow checks are enabled.

Some(3)
error: Undefined Behavior: `assume` called with `false`
 --> src/main.rs:3:24
  |
3 |         unsafe { Some(*arr.get_unchecked(idx)) }
  |                        ^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
  = note: stack backtrace:
          0: index
              at src/main.rs:3:24: 3:46
          1: main
              at src/main.rs:12:22: 12:36

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error; 1 warning emitted
```

- The first run is a debug build, so the same precondition check stops it first, and Miri reports the abort: "abnormal termination: the program aborted execution".
- `--release` turns debug assertions off, and with them the check. Miri warns that it ignores the optimization level, and runs the program: "Undefined Behavior: `assume` called with `false`", at `arr.get_unchecked(idx)`, with the stack of calls, `index` from `main`, that led there.
- `get_unchecked` tells the optimizer to assume its index is in bounds. With 3 for a length of 3, that's false, and a false assumption is undefined behaviour: it's what the release build compiled to a trap.

The `unsafe` block didn't change, only the `if` before it. The Rustonomicon: "This program is now unsound, Safe Rust can cause Undefined Behavior, and yet we only modified safe code. This is the fundamental problem of safety: it’s non-local." The soundness of an `unsafe` block depends on the code that sets up what it relies on, and in a type, on every function that can change its fields: "Generally, the only bullet-proof way to limit the scope of unsafe code is at the module boundary with privacy." Lesson 5 of this module writes safe abstractions this way.

## Forbidding it

A crate that should have no `unsafe` code can say so. The Rustonomicon: "If you wish, you can even toss #![forbid(unsafe_code)] into your code base to statically guarantee that you’re only writing Safe Rust."

```console runnable
$ cat src/main.rs
#![forbid(unsafe_code)]

fn main() {
    let values = [10, 20, 30];
    let second = unsafe { *values.get_unchecked(1) };
    println!("{second}");
}
$ cargo build -q
error: usage of an `unsafe` block
 --> src/main.rs:5:18
  |
5 |     let second = unsafe { *values.get_unchecked(1) };
  |                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
note: the lint level is defined here
 --> src/main.rs:1:11
  |
1 | #![forbid(unsafe_code)]
  |           ^^^^^^^^^^^

error: could not compile `powers` (bin "powers") due to 1 previous error
```

- "usage of an `unsafe` block", an error, because `forbid` makes the lint `unsafe_code` an error that no `#[allow]` further in can turn off.
- It covers this crate only. The standard library and other crates it uses keep their `unsafe` code, and a safe API over it is still safe to call.

## Check yourself

```quiz
id: needs-unsafe
question: "`let mut num = 5; let r = &raw mut num;` Which of these needs an `unsafe` block?"
options:
  - text: "`*r += 1`"
    correct: true
  - text: "`let r2 = &raw const num;`"
    why: "Making a raw pointer is safe. Only dereferencing one is among the five."
  - text: "`let v = vec![1, 2, 3]; v[3]`"
    why: "Indexing is safe, and checked: it panics, in an `unsafe` block or out of one, and the block is \"unnecessary\"."
explain: "E0133, \"dereference of raw pointer is unsafe and requires unsafe block\"."
```

```quiz
id: still-checked
question: "What does wrapping `let first = &mut v[0]; let second = &mut v[1]; *first += *second;` in `unsafe { ... }` change?"
options:
  - text: "Nothing: it's still E0499, and the block gets an \"unnecessary `unsafe` block\" warning"
    correct: true
  - text: "It compiles, since `unsafe` turns the borrow checker off"
    why: "\"unsafe doesn’t turn off the borrow checker or disable any of Rust’s other safety checks\"."
  - text: "It compiles, and the two references are checked at run time"
    why: "References are checked at compile time, in `unsafe` code as in safe code. Two `&mut` into `v` at once is still rejected."
explain: "An `unsafe` block allows the five operations, and changes nothing else. `split_at_mut`, which the help suggests, gives two non-overlapping `&mut` slices."
```

```quiz
id: fn-or-block
question: "What does `unsafe` mean on `unsafe fn at(values: &[u32], index: usize)`, and on `unsafe { at(&values, 1) }`?"
options:
  - text: "On the function, callers must meet a condition the compiler can't check. On the block, the caller says it has met it"
    correct: true
  - text: "Both mean the code inside may do unsafe operations"
    why: "In the 2024 edition an `unsafe fn`'s body is \"safe by default\": its unsafe operations need their own `unsafe` blocks."
  - text: "On the function, it's checked at run time. On the block, it's checked at compile time"
    why: "Neither is checked. The function's condition is in its `# Safety` section, and the block is a promise the compiler takes on trust."
explain: "\"Unsafe blocks are the logical dual to unsafe functions\": an `unsafe fn` defines a proof obligation, and an `unsafe` block states that it's been discharged."
```

```quiz
id: body
question: "In the 2024 edition, what does `unsafe fn at(values: &[u32], index: usize) -> u32 { *values.get_unchecked(index) }` get?"
options:
  - text: "A warning, `warning[E0133]` from the lint `unsafe_op_in_unsafe_fn`: the call needs an `unsafe` block of its own"
    correct: true
  - text: "Nothing: an `unsafe fn`'s body may call other `unsafe fn`s"
    why: "That was the rule before 2024. The edition made the lint warn by default."
  - text: "An error, and it doesn't compile"
    why: "It's a warning, and the program builds. The lint can be made an error with `#![deny(unsafe_op_in_unsafe_fn)]`."
explain: "\"an unsafe function restricts its caller, but its body is safe by default\"."
```

```quiz
id: static-mut
question: "`static mut COUNTER: u32 = 0;` Why does `unsafe { println!(\"{}\", COUNTER) }` fail, while `let count = unsafe { COUNTER };` compiles?"
options:
  - text: "`println!` takes a reference to `COUNTER`, and the 2024 edition denies references to a `static mut`. The `let` copies the value out"
    correct: true
  - text: "`println!` isn't allowed in an `unsafe` block"
    why: "It is. What it does with its argument, take a reference, is what `static_mut_refs` denies."
  - text: "A `static mut` can only be read from an `unsafe fn`"
    why: "Any `unsafe` block may read it. Both lines are in `unsafe` blocks."
explain: "\"it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives\"."
```

```quiz
id: unsafe-trait
question: "`unsafe trait Zeroable: Sized { fn zeroed() -> Self { ... } }` Which line is written with `unsafe`?"
options:
  - text: "`unsafe impl Zeroable for Point {}`, and `Point::zeroed()` is called without it"
    correct: true
  - text: "`impl Zeroable for Point {}`, and `unsafe { Point::zeroed() }`"
    why: "E0200, \"the trait `Zeroable` requires an `unsafe impl` declaration\". `zeroed` is a safe method."
  - text: "Both the `impl` and every call to `zeroed`"
    why: "The promise is made once, by the `impl`. Calls rely on it, and need no `unsafe`."
explain: "An unsafe trait comes \"with extra safety conditions that must be upheld by implementations of the trait\"."
```

```quiz
id: union
question: "`union Bits { float: f32, int: u32 }` and `let mut bits = Bits { float: 1.0 };` Which line needs `unsafe`?"
options:
  - text: "`let n = bits.int;`"
    correct: true
  - text: "`bits.int = 0x4049_0fdb;`"
    why: "Assigning to a field is safe. The Reference only makes \"Accessing a field of a union, other than to assign to it\" unsafe."
  - text: "`let bits = Bits { float: 1.0 };`"
    why: "Making a union is safe: it writes one field."
explain: "Reading a field reads whatever bytes are there, as that field's type: \"the field may not be properly initialized\"."
```

```quiz
id: unsound
question: "The Rustonomicon's `index` checks `if idx <= arr.len()` before `unsafe { Some(*arr.get_unchecked(idx)) }`. Where is the bug?"
options:
  - text: "In the `if`, which is safe code: it lets `idx == arr.len()` through to an `unsafe` block that relies on it"
    correct: true
  - text: "In the `unsafe` block, which should check the index again"
    why: "The block is right for any `idx < arr.len()`. It relies on the `if`, and the `if` is wrong."
  - text: "Nowhere: `index(3, &arr)` panics in a debug build, so it's caught"
    why: "That check is \"optional, and cannot be relied on for safety\". The release build ran into a trap instead."
explain: "\"we only modified safe code. This is the fundamental problem of safety: it’s non-local.\""
```

```command
id: explain
question: "Read the compiler's explanation of the error for an unsafe operation outside an `unsafe` block."
accept: [rustc --explain E0133]
pattern: '^rustc --explain[ =]E0133$'
placeholder: rustc …
```

## Practice

```task
id: pairs
title: An unchecked pair, made sound
goal: |
  `~/lab/pairs` is a library with `pair(values, i, j)`, which returns the elements at `i` and `j`, or `None` if either index is out of bounds. It reads them with `get_unchecked`, after checking the indices, and it has the Rustonomicon's bug: the check lets an index equal to the length through.

  The crate turns on Clippy's `undocumented_unsafe_blocks` lint, and its `unsafe` block has no `SAFETY` comment. Fix the check, keep both `get_unchecked` calls, and write the comment that says why they're in bounds.
hints:
  - "`values.len()` is one past the last index, so an index must be less than it, not less than or equal."
  - "`pair(&[1, 2, 3], 3, 0)` should be `None`. With the bug, a debug build stops on \"unsafe precondition(s) violated\", and the tests can't finish."
  - "The lint wants a comment that starts with `// SAFETY:` on the line before the `unsafe` block."
folder: /home/learner/lab/pairs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/pairs/Cargo.toml ]; then
    pkg /home/learner/lab/pairs
    cat > /home/learner/lab/pairs/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// The elements at `i` and `j`, or `None` if either index is out of bounds.
  pub fn pair(values: &[i32], i: usize, j: usize) -> Option<(i32, i32)> {
      if i <= values.len() && j <= values.len() {
          unsafe { Some((*values.get_unchecked(i), *values.get_unchecked(j))) }
      } else {
          None
      }
  }
  RS
  fi
checks:
  - name: pair returns the elements, or None out of bounds
    run: |
      sy-test /home/learner/lab/pairs <<'RS'
      use pairs::pair;

      #[test]
      fn in_bounds() {
          let values = [10, 20, 30];
          assert_eq!(pair(&values, 0, 2), Some((10, 30)));
          assert_eq!(pair(&values, 2, 0), Some((30, 10)));
          assert_eq!(pair(&values, 1, 1), Some((20, 20)));
      }

      #[test]
      fn out_of_bounds() {
          let values = [10, 20, 30];
          assert_eq!(pair(&values, 3, 0), None);
          assert_eq!(pair(&values, 0, 3), None);
          assert_eq!(pair(&values, 7, 1), None);
          assert_eq!(pair(&[], 0, 0), None);
      }
      RS
    expect: ok
    timeout: 120
  - name: Both reads are still unchecked
    run: grep -o 'get_unchecked' /home/learner/lab/pairs/src/lib.rs | wc -l
    expect: "2"
  - name: The lint is still on
    run: grep -c '^#!\[warn(clippy::undocumented_unsafe_blocks)\]' /home/learner/lab/pairs/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/pairs
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/pairs
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// The elements at `i` and `j`, or `None` if either index is out of bounds.
  pub fn pair(values: &[i32], i: usize, j: usize) -> Option<(i32, i32)> {
      if i < values.len() && j < values.len() {
          // SAFETY: i and j are both less than values.len(), checked just above
          unsafe { Some((*values.get_unchecked(i), *values.get_unchecked(j))) }
      } else {
          None
      }
  }
  RS
  cargo build
```

```task
id: checksum
title: An unsafe function, documented
goal: |
  `~/lab/checksum` is a library with `sum_unchecked(values, start, end)`, a public `unsafe fn` that adds up `values[start..end]`, wrapping on overflow, without checking the range. Its documentation has no `# Safety` section, and its body calls `get_unchecked` with no `unsafe` block of its own, so Clippy and the 2024 edition both warn.

  Give it a `# Safety` section that says which ranges a caller may pass, and an `unsafe` block with a `SAFETY` comment. Then write `sum(values, start, end)`, its safe version: `None` if `start..end` isn't a range of `values`, and otherwise the sum, by calling `sum_unchecked`.
hints:
  - "Clippy's `missing_safety_doc` wants a `# Safety` heading in the documentation of every public `unsafe fn`."
  - "The range is in bounds when `start <= end` and `end <= values.len()`. Then every `i` in `start..end` is less than the length."
  - "`sum` is safe to call with any numbers, so it checks the range itself, and its `unsafe` block's `SAFETY` comment says that it did."
folder: /home/learner/lab/checksum
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/checksum/Cargo.toml ]; then
    pkg /home/learner/lab/checksum
    cat > /home/learner/lab/checksum/src/lib.rs <<'RS'
  /// The sum of `values[start..end]`, wrapping on overflow, without bounds checks.
  pub unsafe fn sum_unchecked(values: &[u32], start: usize, end: usize) -> u32 {
      let mut total: u32 = 0;
      for i in start..end {
          total = total.wrapping_add(*values.get_unchecked(i));
      }
      total
  }

  /// The sum of `values[start..end]`, wrapping on overflow, or `None` if `start..end` isn't a
  /// range of `values`.
  pub fn sum(values: &[u32], start: usize, end: usize) -> Option<u32> {
      let _ = (values, start, end);
      todo!()
  }
  RS
  fi
checks:
  - name: sum adds up the range, or is None
    run: |
      sy-test /home/learner/lab/checksum <<'RS'
      use checksum::{sum, sum_unchecked};

      #[test]
      fn ranges_in_bounds() {
          let values = [1, 2, 3, 4];
          assert_eq!(sum(&values, 0, 4), Some(10));
          assert_eq!(sum(&values, 1, 3), Some(5));
          assert_eq!(sum(&values, 2, 2), Some(0));
          assert_eq!(sum(&values, 4, 4), Some(0));
          assert_eq!(sum(&[u32::MAX, 2], 0, 2), Some(1));
      }

      #[test]
      fn ranges_out_of_bounds() {
          let values = [1, 2, 3, 4];
          assert_eq!(sum(&values, 2, 5), None);
          assert_eq!(sum(&values, 3, 1), None);
          assert_eq!(sum(&values, 5, 5), None);
          assert_eq!(sum(&[], 0, 1), None);
      }

      #[test]
      fn unchecked_in_bounds() {
          // SAFETY: 1..3 is a range of a 4-element array
          assert_eq!(unsafe { sum_unchecked(&[1, 2, 3, 4], 1, 3) }, 5);
      }
      RS
    expect: ok
    timeout: 120
  - name: sum_unchecked has a Safety section
    run: |
      grep -c '^/// # Safety$' /home/learner/lab/checksum/src/lib.rs
    expect: "1"
  - name: sum calls sum_unchecked
    run: grep -c 'sum_unchecked(' /home/learner/lab/checksum/src/lib.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/checksum
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/checksum
  cat > src/lib.rs <<'RS'
  /// The sum of `values[start..end]`, wrapping on overflow, without bounds checks.
  ///
  /// # Safety
  ///
  /// `start..end` must be a range of `values`: `start <= end` and `end <= values.len()`.
  pub unsafe fn sum_unchecked(values: &[u32], start: usize, end: usize) -> u32 {
      let mut total: u32 = 0;
      for i in start..end {
          // SAFETY: i < end <= values.len(), as the caller promised
          total = total.wrapping_add(unsafe { *values.get_unchecked(i) });
      }
      total
  }

  /// The sum of `values[start..end]`, wrapping on overflow, or `None` if `start..end` isn't a
  /// range of `values`.
  pub fn sum(values: &[u32], start: usize, end: usize) -> Option<u32> {
      if start <= end && end <= values.len() {
          // SAFETY: start <= end and end <= values.len(), checked just above
          Some(unsafe { sum_unchecked(values, start, end) })
      } else {
          None
      }
  }
  RS
  cargo build
```
