---
id: unsafe-traits-unions-and-statics
title: "Unsafe traits, unions and statics"
summary: "`Send`, `Sync` and every trait declared `unsafe` hand a promise to whoever implements them, and a wrong `unsafe impl` breaks safe code somewhere else. This lesson implements both by hand for a type built on a raw pointer, writes an `unsafe trait` of its own, reads unions one field at a time, and replaces `static mut` with statics that are safe to share: an atomic, a `Mutex`, a `LazyLock` and a `OnceLock`."
minutes: 50
objectives:
  - "Say what `Send` and `Sync` promise, and why a raw pointer field makes a type neither"
  - "Implement `Send` and `Sync` by hand with `unsafe impl`, with the bounds a generic type needs"
  - "Define an `unsafe trait`, and say where the bug is when an `unsafe impl` is wrong"
  - "Use a union: write its fields in safe code, read them in `unsafe`, and keep a tag beside it"
  - "Replace `static mut` with an atomic, a `Mutex`, a `LazyLock` or a `OnceLock`"
sources:
  - title: "The Rustonomicon, Send and Sync"
    url: https://doc.rust-lang.org/nomicon/send-and-sync.html
  - title: "The Rust Reference, The unsafe keyword"
    url: https://doc.rust-lang.org/reference/unsafe-keyword.html
  - title: "The Rust Reference, Unions"
    url: https://doc.rust-lang.org/reference/items/unions.html
  - title: "The Rust Reference, Static items"
    url: https://doc.rust-lang.org/reference/items/static-items.html
  - title: "The Edition Guide, Disallow references to static mut"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html
  - title: "std::marker::Sync"
    url: https://doc.rust-lang.org/std/marker/trait.Sync.html
  - title: "std::sync::atomic"
    url: https://doc.rust-lang.org/std/sync/atomic/index.html
  - title: "std::sync::OnceLock"
    url: https://doc.rust-lang.org/std/sync/struct.OnceLock.html
  - title: "std::sync::LazyLock"
    url: https://doc.rust-lang.org/std/sync/struct.LazyLock.html
resources:
  - title: "Rust Atomics and Locks, chapter 1: Basics of Rust Concurrency"
    url: https://marabos.nl/atomics/basics.html
    kind: book
    note: "Threads, `Send` and `Sync`, interior mutability, and the atomics and locks that make shared state safe, from the start."
---

## Send and Sync

Two traits decide what may cross between threads. The Rustonomicon:

- "A type is Send if it is safe to send it to another thread."
- "A type is Sync if it is safe to share between threads (T is Sync if and only if &T is Send)."

Nobody writes `impl Send` for most types: "Send and Sync are also automatically derived traits. This means that, unlike every other trait, if a type is composed entirely of Send or Sync types, then it is Send or Sync." The exceptions it lists: "raw pointers are neither Send nor Sync (because they have no safety guards)", "UnsafeCell isn’t Sync (and therefore Cell and RefCell aren’t)", and "Rc isn’t Send or Sync (because the refcount is shared and unsynchronized)."

`~/lab/sharing` is a binary for this lesson. Its first program is `Buffer`, bytes on the heap owned through a `*mut u8`. A thread fills it:

```console runnable
$ cat src/main.rs
use std::thread;

/// Bytes on the heap, owned through a raw pointer.
struct Buffer {
    ptr: *mut u8,
    len: usize,
}

impl Buffer {
    fn new(len: usize) -> Buffer {
        let bytes = vec![0u8; len].into_boxed_slice();
        Buffer {
            ptr: Box::into_raw(bytes).cast::<u8>(),
            len,
        }
    }

    fn bytes(&self) -> &[u8] {
        // SAFETY: ptr and len come from the boxed slice, which only this Buffer owns
        unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
    }

    fn bytes_mut(&mut self) -> &mut [u8] {
        // SAFETY: as in bytes, and &mut self makes this the only access
        unsafe { std::slice::from_raw_parts_mut(self.ptr, self.len) }
    }
}

impl Drop for Buffer {
    fn drop(&mut self) {
        let bytes = std::ptr::slice_from_raw_parts_mut(self.ptr, self.len);
        // SAFETY: bytes is the pointer Box::into_raw gave, and it's freed once, here
        drop(unsafe { Box::from_raw(bytes) });
    }
}

fn main() {
    let mut buffer = Buffer::new(8);
    let handle = thread::spawn(move || {
        for (i, byte) in buffer.bytes_mut().iter_mut().enumerate() {
            *byte = i as u8 * 3;
        }
        buffer
    });
    let buffer = handle.join().unwrap();
    println!("{:?}", buffer.bytes());
}
$ cargo build -q
error[E0277]: `*mut u8` cannot be sent between threads safely
   --> src/main.rs:39:18
    |
 39 |       let handle = thread::spawn(move || {
    |  __________________^
 40 | |         for (i, byte) in buffer.bytes_mut().iter_mut().enumerate() {
 41 | |             *byte = i as u8 * 3;
...   |
 44 | |     });
    | |______^ `*mut u8` cannot be sent between threads safely
    |
    = help: within `Buffer`, the trait `Send` is not implemented for `*mut u8`
note: required because it appears within the type `Buffer`
   --> src/main.rs:4:8
    |
  4 | struct Buffer {
    |        ^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:129:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
129 |     T: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `sharing` (bin "sharing") due to 1 previous error
```

- `Buffer::new` makes a boxed slice of zeros and keeps its pointer with `Box::into_raw`. `Drop` turns the pointer back into the box, which frees it. `bytes` and `bytes_mut` make slices from the pointer, each with a `SAFETY` comment.
- `thread::spawn` requires the closure, and what it returns, to be `Send`: "required by this bound in `spawn`". The closure owns `buffer`, so `Buffer` has to be `Send`.
- "within `Buffer`, the trait `Send` is not implemented for `*mut u8`", and "required because it appears within the type `Buffer`": the automatic `Send` for `Buffer` needs every field to be `Send`, and the pointer isn't.

The pointer isn't `Send` on purpose, though using it is `unsafe` anyway. The Rustonomicon: "However it’s important that they aren’t thread-safe to prevent types that contain them from being automatically marked as thread-safe. These types have non-trivial untracked ownership, and it’s unlikely that their author was necessarily thinking hard about thread safety."

## unsafe impl

`Send` and `Sync` are `unsafe` traits: "This means that they are unsafe to implement, and other unsafe code can assume that they are correctly implemented." Implementing them takes an `unsafe impl`, with a `SAFETY` comment that says why the promise holds:

```console runnable
$ cat src/main.rs
use std::thread;

/// Bytes on the heap, owned through a raw pointer.
struct Buffer {
    ptr: *mut u8,
    len: usize,
}

// SAFETY: a Buffer owns its bytes, and nothing else points to them, so it can move to another
// thread with them, and free them there
unsafe impl Send for Buffer {}

// SAFETY: a &Buffer only reads the bytes, and writing them takes a &mut Buffer, so threads that
// share a &Buffer only read
unsafe impl Sync for Buffer {}

impl Buffer {
    fn new(len: usize) -> Buffer {
        let bytes = vec![0u8; len].into_boxed_slice();
        Buffer {
            ptr: Box::into_raw(bytes).cast::<u8>(),
            len,
        }
    }

    fn bytes(&self) -> &[u8] {
        // SAFETY: ptr and len come from the boxed slice, which only this Buffer owns
        unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
    }

    fn bytes_mut(&mut self) -> &mut [u8] {
        // SAFETY: as in bytes, and &mut self makes this the only access
        unsafe { std::slice::from_raw_parts_mut(self.ptr, self.len) }
    }
}

impl Drop for Buffer {
    fn drop(&mut self) {
        let bytes = std::ptr::slice_from_raw_parts_mut(self.ptr, self.len);
        // SAFETY: bytes is the pointer Box::into_raw gave, and it's freed once, here
        drop(unsafe { Box::from_raw(bytes) });
    }
}

fn main() {
    let mut buffer = Buffer::new(8);
    let handle = thread::spawn(move || {
        for (i, byte) in buffer.bytes_mut().iter_mut().enumerate() {
            *byte = i as u8 * 3;
        }
        buffer
    });
    let buffer = handle.join().unwrap();
    println!("{:?}", buffer.bytes());
    let (front, back) = buffer.bytes().split_at(4);
    thread::scope(|s| {
        let a = s.spawn(|| front.iter().map(|&b| u32::from(b)).sum::<u32>());
        let b = s.spawn(|| back.iter().map(|&b| u32::from(b)).sum::<u32>());
        println!("{} + {}", a.join().unwrap(), b.join().unwrap());
    });
    let shared = &buffer;
    thread::scope(|s| {
        for half in 0..2 {
            s.spawn(move || println!("half {half}: {:?}", &shared.bytes()[half * 4..][..4]));
        }
    });
}
$ cargo run -q
[0, 3, 6, 9, 12, 15, 18, 21]
18 + 66
half 0: [0, 3, 6, 9]
half 1: [12, 15, 18, 21]
$ cargo +nightly miri run -q
[0, 3, 6, 9, 12, 15, 18, 21]
18 + 66
half 0: [0, 3, 6, 9]
half 1: [12, 15, 18, 21]
```

- The two impls have no body: "Since they’re marker traits (they have no associated items like methods), correctly implemented simply means that they have the intrinsic properties an implementor should have."
- `Send`: a `Buffer` owns its bytes, nothing else points to them, and moving it moves the only way to reach them. Dropping it on the other thread frees them there, which a type that frees has to check too, the Rustonomicon says: "we need to know free can be called on a pointer that was yielded by an allocation done on another thread." `Drop` frees through a `Box<[u8]>`, which is `Send` itself, so the standard library already frees one on whichever thread drops it.
- `Sync`: a `&Buffer` gives out only `&[u8]`, and the bytes change only through `bytes_mut`, which takes a `&mut Buffer`. Threads that share a `&Buffer` all read.
- The thread fills the bytes with `0, 3, 6, …`, and `join` hands the `Buffer` back: `[0, 3, 6, 9, 12, 15, 18, 21]`.
- `18 + 66` comes from two scoped threads, each summing a half. They borrow `front` and `back`, two `&[u8]`, and need only `u8: Sync`.
- `half 0` and `half 1` come from threads that each get `shared`, a `&Buffer`. That's where `Sync` is needed: `std::marker::Sync` sums it up, "&T is Send if and only if T is Sync".
- Miri runs it through and reports nothing.

## A wrong unsafe impl

The compiler takes an `unsafe impl` at its word. `Counter` wraps an `Rc<Cell<u64>>`, which is neither `Send` nor `Sync`, and claims `Send` anyway:

```console runnable
$ cat src/main.rs
use std::cell::Cell;
use std::rc::Rc;
use std::thread;

/// A count that several values share.
struct Counter(Rc<Cell<u64>>);

impl Counter {
    fn bump(&self) {
        self.0.set(self.0.get() + 1);
    }
}

// Wrong: every clone of the Rc shares its reference counts and the Cell, with no synchronization
unsafe impl Send for Counter {}

fn main() {
    let rounds = if cfg!(miri) { 10 } else { 100_000 };
    let total = Rc::new(Cell::new(0));
    let handles: Vec<_> = (0..4)
        .map(|_| {
            let counter = Counter(Rc::clone(&total));
            thread::spawn(move || {
                for _ in 0..rounds {
                    counter.bump();
                }
            })
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    println!("{} of {}", total.get(), 4 * rounds);
}
$ cargo run -q
144571 of 400000
$ cargo run -q
213171 of 400000
$ cargo +nightly miri run -q
error: Undefined Behavior: Data race detected between (1) non-atomic write on thread `main` and (2) non-atomic read on thread `unnamed-1` at alloc227
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cell.rs:558:18
    |
558 |         unsafe { *self.value.get() }
    |                  ^^^^^^^^^^^^^^^^^ (2) just happened here
    |
help: and (1) occurred earlier here
   --> src/main.rs:22:35
    |
 22 |             let counter = Counter(Rc::clone(&total));
    |                                   ^^^^^^^^^^^^^^^^^
    = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
    = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
    = note: this is on thread `unnamed-1`
    = note: stack backtrace:
            0: std::cell::Cell::<usize>::get
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cell.rs:558:18: 558:35
            …
            7: main::{closure#0}::{closure#0}
                at src/main.rs:27:13: 27:14
note: the last function in that backtrace got called indirectly due to this code
   --> src/main.rs:23:13
    |
 23 | /             thread::spawn(move || {
 24 | |                 for _ in 0..rounds {
 25 | |                     counter.bump();
 26 | |                 }
 27 | |             })
    | |______________^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- It compiles. Four threads each get a `Counter` that shares one `Cell`, and bump it 100000 times.
- The runs print two different counts, both far short of 400000: `get` and `set` on the `Cell` are plain reads and writes, so the threads lose each other's additions.
- Miri finds a data race before the count does: "non-atomic write on thread `main`", at `Rc::clone(&total)`, and "non-atomic read on thread `unnamed-1`", in `Cell::<usize>::get`. That `Cell<usize>` is the `Rc`'s own reference count. The main thread raises it for the next counter while the first thread drops its counter at the end of the closure, line 27, and reads it.
- The threads' code is safe code. The bug is in the `unsafe impl`, and it lets safe code elsewhere race: "Incorrectly implementing Send or Sync can cause Undefined Behavior."

## Unsafe traits of your own

The Reference: "An unsafe trait is a trait that comes with extra safety conditions that must be upheld by implementations of the trait. The unsafe trait should come with documentation explaining what those extra safety conditions are." And on the other side: "Unsafe trait implementations are the logical dual to unsafe traits: where unsafe traits define a proof obligation that implementations must uphold, unsafe implementations state that all relevant proof obligations have been discharged."

Lesson 6 found that `mem::zeroed` makes a valid value only for some types. `Zeroable` is a trait for those types, and `zeroed` is a safe function that trusts it:

```console runnable
$ cat src/main.rs
use std::mem;

/// A type whose value with every byte zero is valid.
///
/// # Safety
///
/// An implementation promises that all-zero bytes are a valid value of the type.
unsafe trait Zeroable {}

// SAFETY: zero is a valid u8
unsafe impl Zeroable for u8 {}

// SAFETY: zero is a valid u32
unsafe impl Zeroable for u32 {}

// SAFETY: an all-zero array is all-zero elements, each of them valid
unsafe impl<T: Zeroable, const N: usize> Zeroable for [T; N] {}

/// A value of `T` with every byte zero.
fn zeroed<T: Zeroable>() -> T {
    // SAFETY: T: Zeroable promises that all-zero bytes are a valid T
    unsafe { mem::zeroed() }
}

struct Header {
    version: u32,
    flags: [u8; 4],
}

// SAFETY: both fields are Zeroable, so a Header with every byte zero is valid
unsafe impl Zeroable for Header {}

fn main() {
    let count: u32 = zeroed();
    let header: Header = zeroed();
    println!("{count} {} {:?}", header.version, header.flags);
}
$ cargo run -q
0 0 [0, 0, 0, 0]
```

- The trait's doc comment has a `# Safety` section with the condition: all-zero bytes are a valid value of the type.
- `zeroed` isn't an `unsafe fn`. Its `unsafe` block calls `mem::zeroed`, and its `SAFETY` comment rests on the bound `T: Zeroable`. Callers can't get it wrong.
- `u8` and `u32` are zeroable, since zero is a valid integer. `[T; N]` is, for any zeroable `T`: one generic impl covers every array.
- `Header`'s two fields are zeroable, so it is too, and `zeroed` makes one: `0 0 [0, 0, 0, 0]`.

An impl without `unsafe` doesn't compile:

```console runnable
$ cat src/main.rs
/// A type whose value with every byte zero is valid.
///
/// # Safety
///
/// An implementation promises that all-zero bytes are a valid value of the type.
unsafe trait Zeroable {}

impl Zeroable for u64 {}

fn main() {}
$ cargo build -q
error[E0200]: the trait `Zeroable` requires an `unsafe impl` declaration
 --> src/main.rs:8:1
  |
8 | impl Zeroable for u64 {}
  | ^^^^^^^^^^^^^^^^^^^^^
  |
  = note: the trait `Zeroable` enforces invariants that the compiler can't check. Review the trait documentation and make sure this implementation upholds those invariants before adding the `unsafe` keyword
help: add `unsafe` to this trait implementation
  |
8 | unsafe impl Zeroable for u64 {}
  | ++++++

For more information about this error, try `rustc --explain E0200`.
error: could not compile `sharing` (bin "sharing") due to 1 previous error
```

- E0200: "the trait `Zeroable` requires an `unsafe impl` declaration". The note says what to do before adding the keyword: "Review the trait documentation and make sure this implementation upholds those invariants".

`unsafe impl` makes the promise. Nothing checks it:

```console runnable
$ cat src/main.rs
use std::mem;
use std::num::NonZeroU32;

/// A type whose value with every byte zero is valid.
///
/// # Safety
///
/// An implementation promises that all-zero bytes are a valid value of the type.
unsafe trait Zeroable {}

// SAFETY: zero is a valid u32
unsafe impl Zeroable for u32 {}

// Wrong: a NonZeroU32 is never zero
unsafe impl Zeroable for NonZeroU32 {}

/// A value of `T` with every byte zero.
fn zeroed<T: Zeroable>() -> T {
    // SAFETY: T: Zeroable promises that all-zero bytes are a valid T
    unsafe { mem::zeroed() }
}

fn main() {
    let count: u32 = zeroed();
    println!("{count}");
    let id: NonZeroU32 = zeroed();
    println!("{id}");
}
$ cargo run -q
0

thread 'main' (41437) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:225:5:
attempted to zero-initialize type `core::num::nonzero::NonZero<u32>`, which is invalid
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- `NonZeroU32` is never zero, so the `unsafe impl` is false. It compiles, and so does every call.
- `zeroed::<u32>()` prints 0. `zeroed::<NonZeroU32>()` reaches `mem::zeroed`'s own check: "attempted to zero-initialize type `core::num::nonzero::NonZero<u32>`, which is invalid". That check panics where a panic can't unwind, so the process stops: "thread caused non-unwinding panic. aborting."
- The check knows only the language's rules, and catches types like `NonZeroU32` and references, whose zero is never valid. A false impl for a type whose zero breaks only the type's own rules gets past it: a zeroed `Buffer` has a null `ptr`, which a `*mut u8` may be, and its `Drop` would hand that null to `Box::from_raw`, undefined behaviour.
- `zeroed` and `main` are correct. The bug is in the `unsafe impl`, which is where a reviewer looks.

`ExactSizeIterator` in lesson 5 was the opposite case: a safe trait, so `Liar` could report a wrong length in safe code, and `collect_exact` had to survive it. Making a trait `unsafe` is what lets unsafe code rely on it.

## Unions

A union is a struct whose fields share one place. The Reference: "The key property of unions is that all fields of a union share common storage. As a result, writes to one field of a union can overwrite its other fields, and size of a union is determined by the size of its largest field."

```console runnable
$ cat src/main.rs
use std::mem::size_of;

#[repr(C)]
union Bits {
    float: f32,
    int: u32,
    bytes: [u8; 4],
}

#[allow(dead_code)]
union Slot {
    small: u8,
    big: u64,
}

fn main() {
    let mut bits = Bits { float: 1.5 };
    // SAFETY: any 4 bytes are a valid u32 and a valid [u8; 4]
    let (int, bytes) = unsafe { (bits.int, bits.bytes) };
    println!("{int:#010x} {bytes:?}");
    bits.int = 0x4049_0fdb;
    // SAFETY: any 4 bytes are a valid f32
    println!("{}", unsafe { bits.float });
    println!("{} {}", size_of::<Bits>(), size_of::<Slot>());
}
$ cargo run -q
0x3fc00000 [0, 0, 192, 63]
3.1415927
4 8
```

- `Bits { float: 1.5 }` names exactly one field, the one that's written.
- `bits.int` reads the same 4 bytes as a `u32`: `0x3fc00000`, the bits of 1.5. `bits.bytes` reads them as `[u8; 4]`, lowest byte first on this little-endian machine: `0x00`, `0x00`, `0xc0` (192) and `0x3f` (63). "Unions have no notion of an “active field”. Instead, every union access just interprets the storage as the type of the field used for the access."
- `bits.int = 0x4049_0fdb` has no `unsafe`: "In contrast, writes to union fields are safe, since they just overwrite arbitrary data, but cannot cause undefined behavior." Read back as a float, those bits are `3.1415927`, π as an `f32`.
- `#[repr(C)]` puts every field at offset 0: "Fields might have a non-zero offset (except when the C representation is used)". With it, the Reference says, "writing to and then reading from a union with the C representation is analogous to a transmute from the type used for writing to the type used for reading."
- `Bits` is 4 bytes, and `Slot`, with a `u8` and a `u64`, is 8: the size of its largest field.

Reading a field needs `unsafe`, since the compiler can't know which field was written:

```console runnable
$ cat src/main.rs
#[repr(C)]
union Bits {
    float: f32,
    int: u32,
}

fn main() {
    let bits = Bits { float: 1.5 };
    let int = bits.int;
    println!("{int:#x}");
}
$ cargo build -q
error[E0133]: access to union field is unsafe and requires unsafe block
 --> src/main.rs:9:15
  |
9 |     let int = bits.int;
  |               ^^^^^^^^ access to union field
  |
  = note: the field may not be properly initialized: using uninitialized data will cause undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `sharing` (bin "sharing") due to 1 previous error
```

- E0133: "access to union field is unsafe and requires unsafe block", and the note: "the field may not be properly initialized: using uninitialized data will cause undefined behavior".

A union doesn't know which of its fields holds a value, so it can't drop one. The Reference limits its fields to "Copy types", "References (&T and &mut T for arbitrary T)", "ManuallyDrop<T> (for arbitrary T)", and "Tuples and arrays containing only allowed union field types". "This restriction ensures, in particular, that union fields never need to be dropped."

```console runnable
$ cat src/main.rs
union Name {
    short: [u8; 8],
    long: String,
}

fn main() {
    let name = Name {
        short: *b"ada\0\0\0\0\0",
    };
    println!("{:?}", unsafe { name.short });
}
$ cargo build -q
error[E0740]: field must implement `Copy` or be wrapped in `ManuallyDrop<...>` to be used in a union
 --> src/main.rs:3:5
  |
3 |     long: String,
  |     ^^^^^^^^^^^^
  |
  = note: union fields must not have drop side-effects, which is currently enforced via either `Copy` or `ManuallyDrop<...>`
help: wrap the field type in `ManuallyDrop<...>`
  |
3 |     long: std::mem::ManuallyDrop<String>,
  |           +++++++++++++++++++++++      +

For more information about this error, try `rustc --explain E0740`.
error: could not compile `sharing` (bin "sharing") due to 1 previous error
```

- E0740: "field must implement `Copy` or be wrapped in `ManuallyDrop<...>` to be used in a union". With `ManuallyDrop<String>`, the code that knows the `String` is there drops it.
- Lesson 6's `MaybeUninit<T>` is a union: its docs declare it `pub union MaybeUninit<T>`, with private fields. That's why dropping one drops nothing.

A union field is read at its type, and the value read must be valid for that type. The Reference: "It is the programmer’s responsibility to make sure that the data is valid at the field’s type. Failing to do so results in undefined behavior. For example, reading the value 3 from a field of the boolean type is undefined behavior."

```console runnable
$ cat src/main.rs
union Flag {
    byte: u8,
    set: bool,
}

fn main() {
    let flag = Flag { byte: 3 };
    // Wrong: 3 isn't a bool
    let set = unsafe { flag.set };
    println!("{set}");
}
$ cargo run -q
true
$ cargo +nightly miri run -q
error: Undefined Behavior: constructing invalid value of type bool: encountered 0x03, but expected a boolean
 --> src/main.rs:9:24
  |
9 |     let set = unsafe { flag.set };
  |                        ^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- The run prints `true`, from a byte that's neither 0 nor 1.
- Miri stops at the read: "constructing invalid value of type bool: encountered 0x03, but expected a boolean", lesson 3's invalid value, through a union instead of `transmute`.

The Book: "Unions are primarily used to interface with unions in C code." C keeps a tag beside its unions, saying which field was written. The Reference's advice for reading one: "match on the tag first and read the union field within the matched arm".

```console runnable
$ cat src/main.rs
use std::mem::size_of;

#[derive(Clone, Copy)]
#[repr(C)]
union Payload {
    int: i64,
    float: f64,
}

#[derive(Clone, Copy)]
#[repr(u8)]
enum Kind {
    Int,
    Float,
}

/// A number, laid out as a C struct with a tag and a union.
#[repr(C)]
struct Value {
    kind: Kind,
    payload: Payload,
}

impl Value {
    fn int(n: i64) -> Value {
        Value {
            kind: Kind::Int,
            payload: Payload { int: n },
        }
    }

    fn float(x: f64) -> Value {
        Value {
            kind: Kind::Float,
            payload: Payload { float: x },
        }
    }

    fn as_f64(&self) -> f64 {
        match self.kind {
            // SAFETY: kind is Int only when payload was written as int
            Kind::Int => unsafe { self.payload.int as f64 },
            // SAFETY: kind is Float only when payload was written as float
            Kind::Float => unsafe { self.payload.float },
        }
    }
}

#[allow(dead_code)]
enum Number {
    Int(i64),
    Float(f64),
}

fn main() {
    let values = [Value::int(3), Value::float(0.25)];
    let total: f64 = values.iter().map(Value::as_f64).sum();
    println!("{total}");
    println!("{} {}", size_of::<Value>(), size_of::<Number>());
}
$ cargo run -q
3.25
16 16
```

- `Value` is a `#[repr(C)]` struct with a `Kind` tag and a `Payload` union, the layout a C library would use.
- `Value::int` and `Value::float` are the only ways to make one, so `kind` always names the field that was written. The `SAFETY` comments in `as_f64` rest on that.
- `as_f64` matches on `kind`, and reads `payload.int` or `payload.float` only inside the arm for it. 3 and 0.25 add up to `3.25`.
- Both `Value` and the enum `Number` are 16 bytes. An enum is a tagged union the compiler checks: outside of C's layouts, it's the one to use.

## Statics

The Reference: "A static item is similar to a constant, except that it represents an allocation in the program that is initialized with the initializer expression. All references and raw pointers to the static refer to the same allocation." And: "All access to a static is safe, but there are a number of restrictions on statics:", the first of them "The type must have the Sync trait bound to allow thread-safe access."

```console runnable
$ cat src/main.rs
use std::cell::Cell;

static HITS: Cell<u32> = Cell::new(0);

fn main() {
    HITS.set(HITS.get() + 1);
    println!("{}", HITS.get());
}
$ cargo build -q
error[E0277]: `Cell<u32>` cannot be shared between threads safely
 --> src/main.rs:3:14
  |
3 | static HITS: Cell<u32> = Cell::new(0);
  |              ^^^^^^^^^ `Cell<u32>` cannot be shared between threads safely
  |
  = help: the trait `Sync` is not implemented for `Cell<u32>`
  = note: if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` or `std::sync::atomic::AtomicU32` instead
  = note: shared static variables must have a type that implements `Sync`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `sharing` (bin "sharing") due to 1 previous error
```

- E0277: "`Cell<u32>` cannot be shared between threads safely", with the note "shared static variables must have a type that implements `Sync`". Any thread can reach a static, so a static is shared from the start.
- The other note names the alternatives this section uses: "use `std::sync::RwLock` or `std::sync::atomic::AtomicU32` instead".

A `static mut` gets past that: "Mutable statics have the same restrictions as normal statics, except that the type does not have to implement the Sync trait." Instead, "an unsafe block is required when either reading or writing a mutable static variable." And since the 2024 edition, a reference to one doesn't compile:

```console runnable
$ cat src/main.rs
static mut NAMES: Vec<String> = Vec::new();

fn main() {
    unsafe {
        NAMES.push(String::from("ada"));
        println!("{}", NAMES.len());
    }
}
$ cargo build -q
error: creating a mutable reference to mutable static
 --> src/main.rs:5:9
  |
5 |         NAMES.push(String::from("ada"));
  |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ mutable reference to mutable static
  |
  = note: mutable references to mutable statics are dangerous; it's undefined behavior if any other pointer to the static is used or if any other reference is created for the static while the mutable reference lives
  = help: use a type that relies on "interior mutability" instead; to read more on this, visit <https://doc.rust-lang.org/reference/interior-mutability.html>
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>
  = note: `#[deny(static_mut_refs)]` (part of `#[deny(rust_2024_compatibility)]`) on by default

error: creating a shared reference to mutable static
 --> src/main.rs:6:24
  |
6 |         println!("{}", NAMES.len());
  |                        ^^^^^^^^^^^ shared reference to mutable static
  |
  = note: shared references to mutable statics are dangerous; it's undefined behavior if the static is mutated or if a mutable reference is created for it while the shared reference lives
  = help: use a type that relies on "interior mutability" instead; to read more on this, visit <https://doc.rust-lang.org/reference/interior-mutability.html>
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html>

error: could not compile `sharing` (bin "sharing") due to 2 previous errors
```

- `NAMES.push(...)` calls a method that takes `&mut self`, so it makes a `&mut NAMES` without an `&` in sight: "creating a mutable reference to mutable static". `NAMES.len()` makes a `&NAMES`: "creating a shared reference to mutable static".
- `static_mut_refs` is `deny` by default. The Edition Guide: "Merely taking such a reference in violation of Rust’s mutability XOR aliasing requirement has always been instantaneous undefined behavior, even if the reference is never read from or written to. Furthermore, upholding mutability XOR aliasing for a static mut requires reasoning about your code globally, which can be particularly difficult in the face of reentrancy and/or multithreading."
- `&raw mut NAMES` makes a raw pointer without a reference, and compiles. Lesson 3's counter did that, and was a data race.

The guide's advice: "Wherever possible, it is strongly recommended to use instead an immutable static of a type that provides interior mutability behind some locally-reasoned abstraction". The rest of this section does that, four ways.

### An atomic

Lesson 3's counter, with `static COUNT: AtomicU64` in place of `static mut COUNT: u64`:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;

static COUNT: AtomicU64 = AtomicU64::new(0);

fn main() {
    let rounds = if cfg!(miri) { 10 } else { 100_000 };
    let handles: Vec<_> = (0..4)
        .map(|_| {
            thread::spawn(move || {
                for _ in 0..rounds {
                    COUNT.fetch_add(1, Ordering::Relaxed);
                }
            })
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    println!("{} of {}", COUNT.load(Ordering::Relaxed), 4 * rounds);
}
$ cargo run -q
400000 of 400000
$ cargo run -q
400000 of 400000
$ cargo +nightly miri run -q
40 of 40
```

- `400000 of 400000`, twice, where lesson 3's runs lost more than half. `fetch_add` reads, adds and writes as one step no other thread can come between.
- No `mut` and no `unsafe`: `fetch_add` takes `&self`, and `AtomicU64` is `Sync`. The `std::sync::atomic` docs: "Atomic types may be stored in static variables, initialized using the constant initializers like AtomicBool::new."
- `Ordering::Relaxed` is enough for a count. As the docs say of their own counter, "Relaxed ordering doesn't synchronize anything except the global thread counter itself." The `join`s make every addition visible to the final `load`.
- Miri: `40 of 40`, and no data race.

### A Mutex

For more than a number, the guide's suggestion is a lock:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;
use std::thread;

static NAMES: Mutex<Vec<String>> = Mutex::new(Vec::new());

fn main() {
    thread::scope(|s| {
        for name in ["ada", "grace", "barbara"] {
            s.spawn(move || NAMES.lock().unwrap().push(name.to_string()));
        }
    });
    let mut names = NAMES.lock().unwrap();
    names.sort();
    println!("{names:?}");
}
$ cargo run -q
["ada", "barbara", "grace"]
$ cargo +nightly miri run -q
["ada", "barbara", "grace"]
```

- `Mutex::new` and `Vec::new` are `const fn`s, so `Mutex::new(Vec::new())` can initialize a static.
- Each thread locks `NAMES`, pushes, and unlocks when the guard is dropped, at the end of its closure. The threads run in any order, so `main` sorts before printing.
- Miri finds nothing to report.

### LazyLock and OnceLock

The Reference: "The static initializer is a constant expression evaluated at compile time." It can't call a function like `HashMap::from`, which isn't a `const fn`. `LazyLock` runs a closure instead, on first use: "A value which is initialized on the first access."

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::sync::LazyLock;
use std::thread;

static PORTS: LazyLock<HashMap<&str, u16>> = LazyLock::new(|| {
    println!("building the table");
    HashMap::from([("http", 80), ("https", 443), ("ssh", 22)])
});

fn main() {
    println!("start");
    thread::scope(|s| {
        for name in ["http", "ssh", "https"] {
            s.spawn(move || println!("{name} {}", PORTS[name]));
        }
    });
}
$ cargo run -q
start
building the table
http 80
ssh 22
https 443
```

- `start` comes first: nothing builds the table until a thread reads `PORTS`.
- `building the table` is printed once, though three threads read `PORTS`, maybe at the same time: "Since initialization may be called from multiple threads, any dereferencing call will block the calling thread if another initialization routine is currently running."
- The three lookups print in the order the threads ran, which can change from run to run.

`OnceLock` is set once, at run time, from whatever the program knows by then. The Edition Guide: "OnceLock is similar to LazyLock, but can be used if you need to pass information into the constructor".

```console runnable
$ cat src/main.rs
use std::sync::OnceLock;

static LEVEL: OnceLock<String> = OnceLock::new();

fn level() -> &'static str {
    LEVEL.get().map_or("info", String::as_str)
}

fn main() {
    println!("{}", level());
    let from_args = std::env::args().nth(1).unwrap_or(String::from("warn"));
    println!("{:?}", LEVEL.set(from_args));
    println!("{}", level());
    println!("{:?}", LEVEL.set(String::from("debug")));
    println!("{}", level());
}
$ cargo run -q
info
Ok(())
warn
Err("debug")
warn
```

- Before it's set, `LEVEL.get()` is `None`, and `level` falls back to `info`.
- The first `set` stores `warn`, the default when no argument is given, and returns `Ok(())`.
- The second `set` changes nothing, and hands its value back: `Err("debug")`. The level stays `warn`.
- The docs: "A OnceLock can be thought of as a safe abstraction over uninitialized data that becomes initialized once written."

A `static mut` still has a use: C code that expects a global it can write through a pointer. The Edition Guide's example hands one to C with `&raw mut STATE`, a pointer and never a reference.

## Check yourself

```quiz
id: auto
question: "`struct Buffer { ptr: *mut u8, len: usize }`. Why isn't `Buffer` `Send`?"
options:
  - text: "`Send` is implemented automatically only when every field is `Send`, and a raw pointer isn't"
    correct: true
  - text: "No struct is `Send` until it has an `unsafe impl Send`"
    why: "Most are, automatically: \"if a type is composed entirely of Send or Sync types, then it is Send or Sync.\""
  - text: "`usize` isn't `Send`"
    why: "Integers are. The error named the pointer: \"the trait `Send` is not implemented for `*mut u8`\"."
explain: "Raw pointers aren't `Send` \"to prevent types that contain them from being automatically marked as thread-safe\"."
```

```quiz
id: sync
question: "What does `T: Sync` mean?"
options:
  - text: "`&T` is `Send`: threads may share references to a `T`"
    correct: true
  - text: "A `T` can be moved to another thread"
    why: "That's `Send`."
  - text: "Every method of `T` takes a lock"
    why: "`u8` and `String` are `Sync` without any lock: through a `&` they're only read."
explain: "\"The precise definition is: a type T is Sync if and only if &T is Send.\""
```

```quiz
id: blame
question: "`struct Counter(Rc<Cell<u64>>)` has `unsafe impl Send for Counter {}`, and four threads race on it, in safe code. Where is the bug?"
options:
  - text: "In the `unsafe impl`: it promises something `Rc` and `Cell` don't do"
    correct: true
  - text: "In the threads' code, which should lock the `Cell`"
    why: "It's safe code, and safe code relies on `Send` being true. The compiler accepted it because of the impl."
  - text: "Nowhere: `Send` is only a hint"
    why: "Miri reported a data race, on the `Rc`'s own count. \"Incorrectly implementing Send or Sync can cause Undefined Behavior.\""
explain: "An `unsafe impl` is a promise the compiler can't check, like an `unsafe` block."
```

```quiz
id: unsafe-trait
question: "`fn zeroed<T: Zeroable>() -> T` calls `mem::zeroed` in an `unsafe` block, and isn't an `unsafe fn`. Why is that sound?"
options:
  - text: "`Zeroable` is an `unsafe trait`, and every `unsafe impl` of it promises that zero bytes are a valid value"
    correct: true
  - text: "`mem::zeroed` checks every type, and panics on the wrong ones"
    why: "It catches only types whose zero the language forbids. A zeroed `Buffer` gets past it, with a null pointer its `Drop` would free."
  - text: "It isn't: every caller has to check `T`"
    why: "That would make it an `unsafe fn`. The trait moves the check to the one place a type's author writes it."
explain: "A wrong `unsafe impl Zeroable for NonZeroU32` is the bug, not `zeroed`."
```

```quiz
id: union-access
question: "`let mut bits = Bits { float: 1.5 };` Which of these needs `unsafe`?"
options:
  - text: "`let n = bits.int;`"
    correct: true
  - text: "`bits.int = 7;`"
    why: "\"writes to union fields are safe, since they just overwrite arbitrary data, but cannot cause undefined behavior.\""
  - text: "`let size = size_of::<Bits>();`"
    why: "The size is known at compile time: that of the largest field."
explain: "E0133: \"access to union field is unsafe and requires unsafe block\". The compiler can't know which field was written."
```

```quiz
id: union-drop
question: "Why can't a union have a `String` field?"
options:
  - text: "A union doesn't know which field holds a value, so it can't know whether to drop the `String`"
    correct: true
  - text: "A `String` is bigger than the other fields"
    why: "A union is as big as its largest field, whatever that is."
  - text: "It can, inside an `unsafe` block"
    why: "It's E0740, at the declaration: \"field must implement `Copy` or be wrapped in `ManuallyDrop<...>`\"."
explain: "With `ManuallyDrop<String>`, the code that knows the `String` is there drops it."
```

```quiz
id: static-mut-ref
question: "`static mut NAMES: Vec<String>`. Why doesn't `unsafe { NAMES.len() }` compile in the 2024 edition?"
options:
  - text: "`len` takes `&self`, so the call makes a shared reference to the `static mut`, which `static_mut_refs` denies"
    correct: true
  - text: "Reading a `static mut` needs `&raw const`"
    why: "A plain read of a `Copy` value, `unsafe { COUNT }`, is allowed. The problem is the reference."
  - text: "`Vec::len` isn't `const`"
    why: "Calling it at run time is fine. The error was \"creating a shared reference to mutable static\"."
explain: "Even an unused reference to a `static mut` breaks the rules if anything mutates it while the reference lives."
```

```quiz
id: lazy-once
question: "A global table built from a `HashMap` literal, and a log level read from the command line in `main`. Which types?"
options:
  - text: "A `LazyLock` for the table, a `OnceLock` for the level"
    correct: true
  - text: "A `OnceLock` for the table, a `LazyLock` for the level"
    why: "`LazyLock`'s closure is fixed in the static's declaration, and can't be given `main`'s arguments. `OnceLock::set` can."
  - text: "`static mut` for both, written once at the start of `main`"
    why: "That's the pattern these types replace: every read would need `unsafe`, and every reference would be denied."
explain: "\"OnceLock is similar to LazyLock, but can be used if you need to pass information into the constructor\"."
```

```command
id: explain-e0200
question: "Show the compiler's long explanation of error E0200."
accept: [rustc --explain E0200]
pattern: '^rustc --explain E0200$'
placeholder: rustc …
```

## Practice

```task
id: carton
title: Send and Sync for a box of your own
goal: |
  `~/lab/carton` is a library with `Carton<T>`, one value on the heap owned through a `NonNull<T>`, like a `Box<T>`: `new`, `into_inner`, `Deref`, `DerefMut` and `Drop`. A `NonNull` isn't `Send` or `Sync`, so neither is `Carton`, and the crate's test, in `src/lib.rs`, which moves one to a thread, doesn't compile.

  Implement `Send` and `Sync` for `Carton<T>` by hand, each with a `SAFETY` comment, so that a `Carton<T>` is `Send` exactly when a `Box<T>` is, and `Sync` exactly when a `Box<T>` is. The crate's test has to pass under Miri.
hints:
  - "An impl can have bounds: `unsafe impl<T: …> Send for Carton<T> {}`."
  - "`Send`: moving a `Carton` to another thread moves its `T` there, and drops it there. `Sync`: a `&Carton` gives out a `&T`, and nothing else."
  - "A `MutexGuard` is `Sync`, but not `Send`. A `Cell` is `Send`, but not `Sync`. A `Box` of either is the same."
folder: /home/learner/lab/carton
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/carton/Cargo.toml ]; then
    pkg /home/learner/lab/carton
    cat > /home/learner/lab/carton/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::ops::{Deref, DerefMut};
  use std::ptr::NonNull;

  /// One value on the heap, owned through a raw pointer, like a `Box`.
  pub struct Carton<T>(NonNull<T>);

  impl<T> Carton<T> {
      /// Moves `value` to the heap.
      pub fn new(value: T) -> Self {
          Carton(NonNull::from(Box::leak(Box::new(value))))
      }

      /// Moves the value back out, and frees the heap memory.
      pub fn into_inner(self) -> T {
          let ptr = self.0;
          std::mem::forget(self);
          // SAFETY: the pointer came from Box::leak, and forget keeps drop from freeing it again
          *unsafe { Box::from_raw(ptr.as_ptr()) }
      }
  }

  impl<T> Deref for Carton<T> {
      type Target = T;

      fn deref(&self) -> &T {
          // SAFETY: the pointer is valid while the Carton lives, and &self rules out a &mut
          unsafe { self.0.as_ref() }
      }
  }

  impl<T> DerefMut for Carton<T> {
      fn deref_mut(&mut self) -> &mut T {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { self.0.as_mut() }
      }
  }

  impl<T> Drop for Carton<T> {
      fn drop(&mut self) {
          // SAFETY: the pointer came from Box::leak, and is freed once, here
          drop(unsafe { Box::from_raw(self.0.as_ptr()) });
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Carton;
      use std::thread;

      #[test]
      fn moves_to_a_thread() {
          let mut numbers = Carton::new(vec![1, 2, 3]);
          numbers.push(4);
          let sum = thread::spawn(move || numbers.iter().sum::<i32>());
          assert_eq!(sum.join().unwrap(), 10);
      }
  }
  RS
  fi
checks:
  - name: A Carton moves to threads, and is shared between them
    run: |
      sy-test /home/learner/lab/carton <<'RS'
      use carton::Carton;
      use std::thread;

      #[test]
      fn moves_and_shares() {
          let mut names = Carton::new(vec![String::from("ada")]);
          names.push(String::from("grace"));
          let names = thread::spawn(move || {
              names.push(String::from("barbara"));
              names
          });
          let numbers = Carton::new((1..=100).collect::<Vec<u64>>());
          let (low, high) = thread::scope(|s| {
              let low = s.spawn(|| numbers[..50].iter().sum::<u64>());
              let high = s.spawn(|| numbers[50..].iter().sum::<u64>());
              (low.join().unwrap(), high.join().unwrap())
          });
          assert_eq!(low + high, 5050);
          assert_eq!(names.join().unwrap().into_inner(), ["ada", "grace", "barbara"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Carton<T> is Send and Sync exactly when Box<T> is
    run: |
      sy-test /home/learner/lab/carton <<'RS'
      use carton::Carton;
      use std::cell::Cell;
      use std::marker::PhantomData;
      use std::rc::Rc;
      use std::sync::MutexGuard;

      struct SendProbe<T>(PhantomData<T>);
      struct SyncProbe<T>(PhantomData<T>);

      trait Neither {
          fn send(&self) -> bool {
              false
          }
          fn sync(&self) -> bool {
              false
          }
      }

      impl<T> Neither for SendProbe<T> {}
      impl<T> Neither for SyncProbe<T> {}

      impl<T: Send> SendProbe<T> {
          fn send(&self) -> bool {
              true
          }
      }

      impl<T: Sync> SyncProbe<T> {
          fn sync(&self) -> bool {
              true
          }
      }

      macro_rules! traits {
          ($t:ty) => {
              (SendProbe::<$t>(PhantomData).send(), SyncProbe::<$t>(PhantomData).sync())
          };
      }

      #[test]
      fn follows_box() {
          assert_eq!(traits!(Carton<String>), traits!(Box<String>));
          assert_eq!(traits!(Carton<Rc<u8>>), traits!(Box<Rc<u8>>));
          assert_eq!(traits!(Carton<Cell<u8>>), traits!(Box<Cell<u8>>));
          assert_eq!(traits!(Carton<MutexGuard<'static, u8>>), traits!(Box<MutexGuard<'static, u8>>));
          assert_eq!(traits!(Box<Cell<u8>>), (true, false));
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/carton && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: Clippy and rustfmt are clean, with a SAFETY comment on each impl
    run: sy-lint /home/learner/lab/carton
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/carton
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::ops::{Deref, DerefMut};
  use std::ptr::NonNull;

  /// One value on the heap, owned through a raw pointer, like a `Box`.
  pub struct Carton<T>(NonNull<T>);

  // SAFETY: a Carton owns its value, and nothing else points to it, so moving the Carton to another
  // thread moves the T there, and drops it there, which T: Send allows
  unsafe impl<T: Send> Send for Carton<T> {}

  // SAFETY: a &Carton gives out only a &T, and changing the T takes a &mut Carton, so threads that
  // share a &Carton share a &T, which T: Sync allows
  unsafe impl<T: Sync> Sync for Carton<T> {}

  impl<T> Carton<T> {
      /// Moves `value` to the heap.
      pub fn new(value: T) -> Self {
          Carton(NonNull::from(Box::leak(Box::new(value))))
      }

      /// Moves the value back out, and frees the heap memory.
      pub fn into_inner(self) -> T {
          let ptr = self.0;
          std::mem::forget(self);
          // SAFETY: the pointer came from Box::leak, and forget keeps drop from freeing it again
          *unsafe { Box::from_raw(ptr.as_ptr()) }
      }
  }

  impl<T> Deref for Carton<T> {
      type Target = T;

      fn deref(&self) -> &T {
          // SAFETY: the pointer is valid while the Carton lives, and &self rules out a &mut
          unsafe { self.0.as_ref() }
      }
  }

  impl<T> DerefMut for Carton<T> {
      fn deref_mut(&mut self) -> &mut T {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { self.0.as_mut() }
      }
  }

  impl<T> Drop for Carton<T> {
      fn drop(&mut self) {
          // SAFETY: the pointer came from Box::leak, and is freed once, here
          drop(unsafe { Box::from_raw(self.0.as_ptr()) });
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Carton;
      use std::thread;

      #[test]
      fn moves_to_a_thread() {
          let mut numbers = Carton::new(vec![1, 2, 3]);
          numbers.push(4);
          let sum = thread::spawn(move || numbers.iter().sum::<i32>());
          assert_eq!(sum.join().unwrap(), 10);
      }
  }
  RS
  cargo build
```

```task
id: request-stats
title: Statics without static mut
goal: |
  `~/lab/stats` is a library that keeps request statistics in two globals: `record(path)` counts a request and keeps its path, `requests()` returns the count, and `paths()` the paths kept. Both globals are `static mut`, reached through `&raw mut`, so threads that record at once race. The crate's test, in `src/lib.rs`, records from four threads, and `cargo +nightly miri test` stops on a data race.

  Replace both `static mut`s with statics that are safe to share, and remove every `unsafe` block. The functions keep their signatures, and the crate's test has to pass under Miri.
hints:
  - "An `AtomicU64` counts with `fetch_add(1, Ordering::Relaxed)`, and reads with `load`."
  - "`Mutex::new(Vec::new())` is a constant expression, so a `Mutex<Vec<String>>` can be a `static`."
  - "`thread_local!` gives every thread its own copy, so `requests()` on the main thread would never see the other threads' counts."
folder: /home/learner/lab/stats
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/stats/Cargo.toml ]; then
    pkg /home/learner/lab/stats
    cat > /home/learner/lab/stats/src/lib.rs <<'RS'
  static mut REQUESTS: u64 = 0;
  static mut PATHS: Vec<String> = Vec::new();

  /// Counts a request for `path`, and keeps the path.
  pub fn record(path: &str) {
      unsafe {
          *(&raw mut REQUESTS) += 1;
          (*(&raw mut PATHS)).push(path.to_string());
      }
  }

  /// How many requests were recorded.
  pub fn requests() -> u64 {
      unsafe { *(&raw const REQUESTS) }
  }

  /// The paths recorded, oldest first.
  pub fn paths() -> Vec<String> {
      unsafe { (*(&raw const PATHS)).clone() }
  }

  #[cfg(test)]
  mod tests {
      use super::{paths, record, requests};
      use std::thread;

      #[test]
      fn records_from_threads() {
          thread::scope(|s| {
              for t in 0..4 {
                  s.spawn(move || {
                      for i in 0..5 {
                          record(&format!("/{t}/{i}"));
                      }
                  });
              }
          });
          assert_eq!(requests(), 20);
          assert_eq!(paths().len(), 20);
      }
  }
  RS
  fi
checks:
  - name: record counts and keeps every request, from any thread
    run: |
      sy-test /home/learner/lab/stats <<'RS'
      use stats::{paths, record, requests};
      use std::thread;

      #[test]
      fn many_threads() {
          assert_eq!(requests(), 0);
          record("/first");
          assert_eq!(requests(), 1);
          assert_eq!(paths(), ["/first"]);
          thread::scope(|s| {
              for t in 0..8 {
                  s.spawn(move || {
                      for i in 0..500 {
                          record(&format!("/{t}/{i}"));
                      }
                  });
              }
          });
          assert_eq!(requests(), 4001);
          let mut kept = paths();
          assert_eq!(kept.len(), 4001);
          assert_eq!(kept[0], "/first");
          kept.sort();
          kept.dedup();
          assert_eq!(kept.len(), 4001);
      }
      RS
    expect: ok
    timeout: 120
  - name: No static mut or unsafe is left
    run: grep -c -E 'static mut|unsafe' /home/learner/lab/stats/src/lib.rs
    expect: "0"
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/stats && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/stats
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/stats
  cat > src/lib.rs <<'RS'
  use std::sync::Mutex;
  use std::sync::atomic::{AtomicU64, Ordering};

  static REQUESTS: AtomicU64 = AtomicU64::new(0);
  static PATHS: Mutex<Vec<String>> = Mutex::new(Vec::new());

  /// Counts a request for `path`, and keeps the path.
  pub fn record(path: &str) {
      REQUESTS.fetch_add(1, Ordering::Relaxed);
      PATHS.lock().unwrap().push(path.to_string());
  }

  /// How many requests were recorded.
  pub fn requests() -> u64 {
      REQUESTS.load(Ordering::Relaxed)
  }

  /// The paths recorded, oldest first.
  pub fn paths() -> Vec<String> {
      PATHS.lock().unwrap().clone()
  }

  #[cfg(test)]
  mod tests {
      use super::{paths, record, requests};
      use std::thread;

      #[test]
      fn records_from_threads() {
          thread::scope(|s| {
              for t in 0..4 {
                  s.spawn(move || {
                      for i in 0..5 {
                          record(&format!("/{t}/{i}"));
                      }
                  });
              }
          });
          assert_eq!(requests(), 20);
          assert_eq!(paths().len(), 20);
      }
  }
  RS
  cargo build
```
