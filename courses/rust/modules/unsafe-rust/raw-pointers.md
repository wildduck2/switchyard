---
id: raw-pointers
title: "Raw pointers"
summary: "A raw pointer is an address the compiler doesn't check. This lesson makes them five ways, measures them, dereferences null, misaligned and dangling ones and watches what debug builds, release builds and Miri do with each, moves them with `add`, `offset` and `offset_from`, and uses `ptr::read`, `ptr::write`, `ptr::copy` and `ptr::copy_nonoverlapping`, with what each one does and doesn't drop."
minutes: 50
objectives:
  - "Make raw pointers with `&raw`, casts, `Box::into_raw` and `ptr::null`, and know which of those are safe"
  - "Say when a pointer is valid for a read or a write: non-null, aligned, in a live allocation"
  - "Move a pointer with `add`, `offset` and `wrapping_add`, and measure with `offset_from`, in units of the type pointed to"
  - "Use `ptr::read`, `ptr::write`, `ptr::copy` and `ptr::copy_nonoverlapping`, and know which of them drops or duplicates a value"
  - "Recognise the debug-build checks for null, misaligned and overlapping pointers, and find the rest with Miri"
sources:
  - title: "The Rust Programming Language, Unsafe Rust"
    url: https://doc.rust-lang.org/book/ch20-01-unsafe-rust.html
  - title: "The Rust Reference, Pointer types"
    url: https://doc.rust-lang.org/reference/types/pointer.html
  - title: "std::ptr"
    url: https://doc.rust-lang.org/std/ptr/index.html
  - title: "Primitive type pointer"
    url: https://doc.rust-lang.org/std/primitive.pointer.html
  - title: "std::ptr::read"
    url: https://doc.rust-lang.org/std/ptr/fn.read.html
  - title: "std::ptr::write"
    url: https://doc.rust-lang.org/std/ptr/fn.write.html
  - title: "std::ptr::copy"
    url: https://doc.rust-lang.org/std/ptr/fn.copy.html
  - title: "std::ptr::copy_nonoverlapping"
    url: https://doc.rust-lang.org/std/ptr/fn.copy_nonoverlapping.html
resources:
  - title: "Learn Rust With Entirely Too Many Linked Lists"
    url: https://rust-unofficial.github.io/too-many-lists/
    kind: book
    note: "Builds linked lists in Rust, from safe ones with `Box` and `Rc` to an unsafe queue with raw pointers, checked with Miri. A long worked example of what this lesson and the next two are about."
---

## What a raw pointer is

The Reference: "Raw pointers are pointers without safety or liveness guarantees. Raw pointers are written as *const T or *mut T." The Book lists what sets them apart from references. Raw pointers:

- "Are allowed to ignore the borrowing rules by having both immutable and mutable pointers or multiple mutable pointers to the same location"
- "Aren’t guaranteed to point to valid memory"
- "Are allowed to be null"
- "Don’t implement any automatic cleanup"

The `*` is part of the type's name, not a dereference, and `const` is about the pointer, not the memory. The Book: "In the context of raw pointers, immutable means that the pointer can’t be directly assigned to after being dereferenced." A `*const T` and a `*mut T` convert to each other with `as` or `cast_mut` and `cast_const`. `~/lab/pointers` is a binary for trying them.

## Making them

Making a raw pointer is safe, however it's made. The Book: "We can create raw pointers in safe code; we just can’t dereference raw pointers outside an unsafe block". Five ways:

```console runnable
$ cargo new pointers
    Creating binary (application) `pointers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let num = 5;
    let boxed = Box::new(7);

    let from_raw = &raw const num;
    let from_ref = &num as *const i32;
    let from_box = Box::into_raw(boxed);
    let null = std::ptr::null::<i32>();
    let made_up = 0x012345usize as *const i32;

    println!("from_raw {from_raw:p}");
    println!("from_ref {from_ref:p}");
    println!("from_box {from_box:p}");
    println!("null     {null:p}, is_null: {}", null.is_null());
    println!("made_up  {made_up:p}");
    println!("from_raw == from_ref: {}", from_raw == from_ref);

    // SAFETY: from_box came from Box::into_raw, and goes back into a Box once
    drop(unsafe { Box::from_raw(from_box) });
}
$ cargo run -q
from_raw 0xffffc6138d04
from_ref 0xffffc6138d04
from_box 0xaaaaf7809d50
null     0x0, is_null: true
made_up  0x12345
from_raw == from_ref: true
```

- `&raw const num` and `&num as *const i32` point to the same `num`, so they're equal: raw pointers compare by address. The Reference: "When comparing raw pointers they are compared by their address, rather than by what they point to."
- `Box::into_raw(boxed)` gives up the `Box` and returns its pointer, on the heap: `0xaaaa…` here, against the stack's `0xffff…`. The `i32` isn't freed until something turns the pointer back into a `Box`, with `Box::from_raw`, which is `unsafe`: the program does that once, at the end. The pointer docs: "The into_raw function consumes a box and returns the raw pointer. It doesn’t destroy T or deallocate any memory."
- `std::ptr::null()` is address 0, and `is_null` says so.
- `0x012345usize as *const i32` is any number made into an address. The Book: "Trying to use arbitrary memory is undefined: There might be data at that address or there might not, the compiler might optimize the code so that there is no memory access, or the program might terminate with a segmentation fault."
- `{:p}` prints a pointer's address. The stack and heap addresses differ from run to run, since the kernel places them at random, and on another machine they look different again.

`&raw` is the one to reach for when the place can't have a reference. The pointer docs: "These operators allow you to create raw pointers to fields to which you cannot create a reference (without causing undefined behavior), such as an unaligned field."

```console runnable
$ cat src/main.rs
use std::fmt::Debug;
use std::mem::size_of;

fn main() {
    println!("*const i32         {}", size_of::<*const i32>());
    println!("*mut String        {}", size_of::<*mut String>());
    println!("*const [i32]       {}", size_of::<*const [i32]>());
    println!("*const str         {}", size_of::<*const str>());
    println!("*const dyn Debug   {}", size_of::<*const dyn Debug>());
    println!("Option<*const i32> {}", size_of::<Option<*const i32>>());
    println!("Option<&i32>       {}", size_of::<Option<&i32>>());

    let values = [1, 2, 3];
    let whole: *const [i32] = &raw const values;
    println!("whole.len()        {}", whole.len());
}
$ cargo run -q
*const i32         8
*mut String        8
*const [i32]       16
*const str         16
*const dyn Debug   16
Option<*const i32> 16
Option<&i32>       8
whole.len()        3
```

- A pointer to a sized type is 8 bytes, an address, whatever it points to.
- A pointer to a slice or a `str` is 16: the address, and the length. `whole.len()` reads that length without dereferencing anything.
- A pointer to a `dyn Debug` is 16 too: the address, and the vtable's.
- `Option<*const i32>` is 16, while `Option<&i32>` is 8. A reference is never null, so `None` can be the null address. A raw pointer may be null, so `Option` needs a byte of its own, padded to 8.

## Valid for what

A pointer can be dereferenced only if it's valid for that access. The `std::ptr` docs: "it makes no sense to ask “is this pointer valid”; one has to ask “is this pointer valid for a given access”." The rules they give:

- "A null pointer is never valid for reads/writes."
- The memory must be inside one allocation: "a pointer is dereferenceable if the memory range of the given size starting at the pointer is entirely contained within the bounds of that allocation. Note that in Rust, every (stack-allocated) variable is considered a separate allocation."
- It must be aligned: "*const T must be aligned to align_of::<T>()". An `i32`'s address is a multiple of 4.
- The allocation must be live: a pointer to freed memory, or to a local that's gone, is dangling. "We say that a pointer is “dangling” if it is not valid for any non-zero-sized accesses."

Debug builds check some of this as the program runs:

```console runnable
$ cat src/main.rs
fn main() {
    let null = std::ptr::null::<i32>();
    let value = unsafe { *null };
    println!("{value}");
}
$ cargo run -q

thread 'main' (11160) panicked at src/main.rs:3:26:
null pointer dereference occurred
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- "null pointer dereference occurred". The check is the compiler's, in debug builds only, and like the one in lesson 1, it aborts.

When a pointer may be null, `as_ref` checks for that, and gives an `Option<&T>`:

```console runnable
$ cat src/main.rs
fn describe(p: *const i32) -> String {
    // SAFETY: every caller passes null, or a pointer to a live i32
    match unsafe { p.as_ref() } {
        Some(value) => format!("points to {value}"),
        None => "null".to_string(),
    }
}

fn main() {
    let num = 5;
    println!("{}", describe(&raw const num));
    println!("{}", describe(std::ptr::null()));
}
$ cargo run -q
points to 5
null
```

- `as_ref` is still `unsafe`. Its condition: "you have to ensure that either the pointer is null or the pointer is convertible to a reference". It checks for null, and nothing else: given a dangling pointer, it would make a dangling reference, which is undefined behaviour.

The Book's pointer to an arbitrary address:

```console runnable
$ cat src/main.rs
fn main() {
    let address = 0x012345usize;
    let r = address as *const i32;
    let value = unsafe { *r };
    println!("{value}");
}
$ cargo run -q

thread 'main' (11229) panicked at src/main.rs:4:26:
misaligned pointer dereference: address must be a multiple of 0x4 but is 0x12345
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
$ cargo run -q --release
Segmentation fault
```

- A debug build checks the alignment, and stops: "misaligned pointer dereference: address must be a multiple of 0x4 but is 0x12345". `0x12345` is odd.
- A release build checks neither, and reads. Nothing is mapped at that address, so the kernel stops the process: `Segmentation fault`. That's the Book's "might terminate with a segmentation fault".

## Pointer arithmetic

`add`, `offset` and `sub` move a pointer by a number of elements, not bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let values = [10u16, 20, 30, 40];
    let start = values.as_ptr();
    // SAFETY: every pointer here is in the array, or one past its end, and only those in it are
    // read
    unsafe {
        let third = start.add(2);
        println!("start {start:p}");
        println!("third {third:p}, {} bytes on", third.addr() - start.addr());
        println!("*third {}", *third);
        println!("*third.offset(-1) {}", *third.offset(-1));
        let end = start.add(values.len());
        println!("end.offset_from(start) {}", end.offset_from(start));
    }
}
$ cargo run -q
start 0xffffc906a5a8
third 0xffffc906a5ac, 4 bytes on
*third 30
*third.offset(-1) 20
end.offset_from(start) 4
```

- `start.add(2)` is 4 bytes on, two `u16`s. The docs: "count is in units of T; e.g., a count of 3 represents a pointer offset of 3 * size_of::<T>() bytes."
- `offset` takes an `isize`, so it can go back: `third.offset(-1)` is the second element, 20.
- `end` is `start.add(values.len())`, one past the last element. Making it is fine, and reading through it isn't. The docs: "This implies, for instance, that vec.as_ptr().add(vec.len()) (for vec: Vec<T>) is always safe."
- `end.offset_from(start)` is the distance, in elements: 4. The docs: "The primary motivation of this method is for computing the len of an array/slice of T that you are currently representing as a “start” and “end” pointer".

They're `unsafe` because the result must stay in the allocation, even unread. `add`'s condition: "If the computed offset is non-zero, then self must be derived from a pointer to some allocation, and the entire memory range between self and result (i.e., self.addr()..result) must be in bounds of that allocation." `wrapping_add` has no such condition:

```console runnable
$ cat src/main.rs
fn main() {
    let values = [10u16, 20, 30, 40];
    let start = values.as_ptr();
    let wrapped = start.wrapping_add(5);
    println!("wrapped {wrapped:p}");
    let past = unsafe { start.add(5) };
    println!("past    {past:p}");
}
$ cargo run -q
wrapped 0xffffd4a350da
past    0xffffd4a350da
$ cargo +nightly miri run -q
wrapped 0x20f40
error: Undefined Behavior: in-bounds pointer arithmetic failed: attempting to offset pointer by 10 bytes, but got alloc207 which is only 8 bytes from the end of the allocation
 --> src/main.rs:6:25
  |
6 |     let past = unsafe { start.add(5) };
  |                         ^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
help: alloc207 was allocated here:
 --> src/main.rs:2:9
  |
2 |     let values = [10u16, 20, 30, 40];
  |         ^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- In a normal run, both pointers are made, and are the same address, 10 bytes past `start`. Nothing reads them, and nothing checks.
- Under Miri, `wrapping_add(5)` is fine, and `add(5)` isn't: "in-bounds pointer arithmetic failed: attempting to offset pointer by 10 bytes, but got alloc207 which is only 8 bytes from the end of the allocation". Miri names the allocation, `values`, and where it was made.
- Miri's addresses, `0x20f40`, are its own: it runs the program in an interpreter, with its own memory.
- `wrapping_add` delays the check to the read. The docs: "This operation itself is always safe, but using the resulting pointer is not." The pointer "remembers" its allocation: "it must not be used to read or write other allocations".

`cast` changes the type pointed to, and keeps the address. Reading a `u32` as bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let x: u32 = 0x0102_0304;
    let p = (&raw const x).cast::<u8>();
    // SAFETY: a u32 is 4 bytes, and any byte is a valid u8
    let bytes: Vec<u8> = (0..4).map(|i| unsafe { *p.add(i) }).collect();
    println!("{bytes:?}");
    println!("{:?}", x.to_ne_bytes());
}
$ cargo run -q
[4, 3, 2, 1]
[4, 3, 2, 1]
```

- `(&raw const x).cast::<u8>()` points at `x`'s first byte. `add(i)` now moves by 1 byte.
- The bytes are `[4, 3, 2, 1]`: the sandbox's CPU is little-endian, least significant byte first. `to_ne_bytes`, "native endian", gives the same, without `unsafe`.

## Read, write, assign

`*p = value` through a raw pointer is an assignment, and an assignment drops the old value first. The pointer docs: "Storing through a raw pointer using *ptr = data calls drop on the old value, so write must be used if the type has drop glue and memory is not already initialized - otherwise drop would be called on the uninitialized memory." `ptr::write` doesn't drop, and `ptr::read` copies the bits out:

```console runnable
$ cat src/main.rs
use std::ptr;

struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let mut slot = Noisy("a");
    let p = &raw mut slot;
    // SAFETY: p points to slot, which is live and holds a Noisy
    unsafe {
        println!("assign b");
        *p = Noisy("b");
        println!("write c");
        ptr::write(p, Noisy("c"));
        let copy = ptr::read(p);
        println!("read {}", copy.0);
        std::mem::forget(copy);
    }
    println!("end of main");
}
$ cargo run -q
assign b
drop a
write c
read c
end of main
drop c
```

- `*p = Noisy("b")` drops `a` first: "drop a".
- `ptr::write(p, Noisy("c"))` drops nothing. `b` is never dropped: it's leaked. The docs: "write does not drop the contents of dst. This is safe, but it could leak allocations or resources, so care should be taken not to overwrite an object that should be dropped." It's what initializes memory that holds no value yet, which lesson 6 does.
- `ptr::read(p)` returns a bitwise copy of `c`, and leaves `slot` as it is. The docs: "Reads the value from src without moving it. This leaves the memory in src unchanged." So there are now two `Noisy("c")`s, one in `copy` and one in `slot`, and both would be dropped. `mem::forget(copy)` makes sure only one is: "drop c" is printed once, by `slot`, at the end.

For a `String`, two copies of its bits are two owners of one heap buffer:

```console runnable
$ cat src/main.rs
fn main() {
    let name = String::from("ferris");
    let copy = unsafe { std::ptr::read(&name) };
    println!("{name} {copy}");
}
$ cargo run -q
ferris ferris
free(): double free detected in tcache 2
Aborted
$ cargo +nightly miri run -q
ferris ferris
error: Undefined Behavior: constructing invalid value of type &mut [u8]: encountered a dangling reference (use-after-free)
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs:843:24
    |
843 |     unsafe { drop_glue(&mut *to_drop) }
    |                        ^^^^^^^^^^^^^ Undefined Behavior occurred here
    |
    = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
    = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
    = note: stack backtrace:
            0: std::ptr::drop_in_place::<[u8]>
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs:843:24: 843:37
            1: std::ptr::mut_ptr::<impl *mut [u8]>::drop_in_place
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mut_ptr.rs:1384:18: 1384:37
            2: <std::vec::Vec<u8> as std::ops::Drop>::drop
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:4395:13: 4395:67
            3: std::ptr::drop_glue::<std::vec::Vec<u8>> - shim(Some(std::vec::Vec<u8>))
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs:848:1: 850:25
            4: std::ptr::drop_glue::<std::string::String> - shim(Some(std::string::String))
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs:848:1: 850:25
            5: main
                at src/main.rs:5:1: 5:2

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- Both print, then `copy` is dropped and frees the buffer, and `name` frees it again. glibc's allocator notices this time, "free(): double free detected in tcache 2", and aborts. The next double free might not be noticed.
- Miri finds it at the second drop: "constructing invalid value of type &mut [u8]: encountered a dangling reference (use-after-free)". The stack goes from `main`'s closing brace, through `String`'s and `Vec<u8>`'s drops, to `drop_in_place`.

`ptr::read`'s safety section has three conditions, `src` valid for reads, aligned, and "src must point to a properly initialized value of type T". Using both copies isn't in it, since it isn't `read` that breaks the rules: the drops are. The `ptr::copy` docs warn of the same: "If T is not Copy, using both the values in the region beginning at *src and the region beginning at *dst can violate memory safety."

## Copying ranges

`ptr::copy(src, dst, count)` copies `count` elements, and "The source and destination may overlap." It's C's `memmove`, "but with the source and destination arguments swapped, and count counting the number of Ts instead of bytes". Inserting `9` at index 1 by shifting three elements right:

```console runnable
$ cat src/main.rs
use std::ptr;

fn main() {
    let mut values = [1, 2, 3, 4, 0];
    let p = values.as_mut_ptr();
    // SAFETY: 1..4 and 2..5 are both in the 5-element array, and copy allows them to overlap
    unsafe {
        ptr::copy(p.add(1), p.add(2), 3);
        ptr::write(p.add(1), 9);
    }
    println!("{values:?}");
}
$ cargo run -q
[1, 9, 2, 3, 4]
```

- `p.add(1)..p.add(4)` is copied to `p.add(2)..p.add(5)`, an overlap of two elements. `copy` copies "as if the bytes were copied from src to a temporary array and then copied from the array to dst", so `2, 3, 4` arrive whole.
- `ptr::write(p.add(1), 9)` fills the gap: `[1, 9, 2, 3, 4]`.

`ptr::copy_nonoverlapping` is C's `memcpy`, and may be faster, with one more condition: "The region of memory beginning at src with a size of count * size_of::<T>() bytes must not overlap with the region of memory beginning at dst with the same size."

```console runnable
$ cat src/main.rs
use std::ptr;

fn main() {
    let mut values = [1, 2, 3, 4, 0];
    let p = values.as_mut_ptr();
    unsafe {
        ptr::copy_nonoverlapping(p.add(1), p.add(2), 3);
        ptr::write(p.add(1), 9);
    }
    println!("{values:?}");
}
$ cargo run -q

thread 'main' (11519) panicked at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs:553:5:
unsafe precondition(s) violated: ptr::copy_nonoverlapping requires that both pointer arguments are aligned and non-null and the specified memory ranges do not overlap

This indicates a bug in the program. This Undefined Behavior check is optional, and cannot be relied on for safety.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- The debug build's precondition check catches the overlap: "ptr::copy_nonoverlapping requires that both pointer arguments are aligned and non-null and the specified memory ranges do not overlap".
- A release build skips the check, and what the copy leaves is then undefined: `memcpy` may copy in whatever order is fastest for the machine.

## Dangling pointers

A pointer to a local outlives the local, and the compiler can't stop it. It does warn:

```console runnable
$ cat src/main.rs
fn dangle() -> *const i32 {
    let x = 5;
    &raw const x
}

fn main() {
    let p = dangle();
    println!("{p:p}");
    let value = unsafe { *p };
    println!("{value}");
}
$ cargo run -q
warning: function returns a dangling pointer to dropped local variable `x`
 --> src/main.rs:3:5
  |
1 | fn dangle() -> *const i32 {
  |                ---------- return type is `*const i32`
2 |     let x = 5;
  |         - local variable `x` is dropped at the end of the function
3 |     &raw const x
  |     ^^^^^^^^^^^^
  |
  = note: a dangling pointer is safe, but dereferencing one is undefined behavior
  = note: for more information, see <https://doc.rust-lang.org/reference/destructors.html>
  = note: `#[warn(dangling_pointers_from_locals)]` on by default

0xffffd7701f2c
65535
$ cargo +nightly miri run -q
warning: function returns a dangling pointer to dropped local variable `x`
 --> src/main.rs:3:5
  |
1 | fn dangle() -> *const i32 {
  |                ---------- return type is `*const i32`
2 |     let x = 5;
  |         - local variable `x` is dropped at the end of the function
3 |     &raw const x
  |     ^^^^^^^^^^^^
  |
  = note: a dangling pointer is safe, but dereferencing one is undefined behavior
  = note: for more information, see <https://doc.rust-lang.org/reference/destructors.html>
  = note: `#[warn(dangling_pointers_from_locals)]` on by default

0x20f3c
error: Undefined Behavior: memory access failed: alloc206 has been freed, so this pointer is dangling
 --> src/main.rs:9:26
  |
9 |     let value = unsafe { *p };
  |                          ^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
help: alloc206 was allocated here:
 --> src/main.rs:2:9
  |
2 |     let x = 5;
  |         ^
help: alloc206 was deallocated here:
 --> src/main.rs:4:1
  |
4 | }
  | ^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error; 1 warning emitted
```

- The lint `dangling_pointers_from_locals`: "function returns a dangling pointer to dropped local variable `x`", and "a dangling pointer is safe, but dereferencing one is undefined behavior".
- The normal run reads whatever is in that stack slot now: `65535`, not 5.
- Miri: "memory access failed: alloc206 has been freed, so this pointer is dangling", with where `x` was made, `let x = 5;`, and where it was freed, `dangle`'s closing brace.

Null, misaligned, out of bounds, freed: each of these is undefined behaviour, which the next lesson is about. Debug builds catch some, at run time, and Miri catches far more, on the paths the program runs.

## Check yourself

```quiz
id: safe-to-make
question: "`let p = 0x1000usize as *const u8;` Which of these needs an `unsafe` block?"
options:
  - text: "`let b = *p;`"
    correct: true
  - text: "`let q = p.wrapping_add(3);`"
    why: "`wrapping_add` is safe: \"This operation itself is always safe, but using the resulting pointer is not.\""
  - text: "`let n = p.is_null();`"
    why: "`is_null` compares the address with 0, and reads nothing."
explain: "Making, copying, comparing and moving a pointer with `wrapping_add` are safe. Reading or writing through it is not."
```

```quiz
id: fat
question: "What is `size_of::<*const [u8]>()` on the sandbox?"
options:
  - text: "16: the address and the length"
    correct: true
  - text: "8: an address, whatever it points to"
    why: "That's a pointer to a sized type. A slice's length isn't in its type, so the pointer carries it."
  - text: "It doesn't compile: a pointer needs a sized type"
    why: "`*const [i32]` and `*const dyn Debug` are both pointers to unsized types, and both 16 bytes."
explain: "`whole.len()` read that length from the pointer, without dereferencing it."
```

```quiz
id: units
question: "`let start: *const u32 = values.as_ptr();` How many bytes past `start` is `start.add(3)`?"
options:
  - text: "12"
    correct: true
  - text: "3"
    why: "\"count is in units of T\". Bytes are `byte_add`'s unit."
  - text: "It depends on the alignment of `values`"
    why: "Only on the size of `u32`, 4. Alignment decides where `start` may be, not how far `add` moves."
explain: "\"a count of 3 represents a pointer offset of 3 * size_of::<T>() bytes\"."
```

```quiz
id: one-past
question: "`let end = unsafe { values.as_ptr().add(values.len()) };` Is this undefined behaviour?"
options:
  - text: "No: one past the end is in bounds for arithmetic, but reading `*end` would be"
    correct: true
  - text: "Yes: `end` points outside `values`"
    why: "`add` allows the end of the allocation: \"vec.as_ptr().add(vec.len()) (for vec: Vec<T>) is always safe\"."
  - text: "No, and `add(values.len() + 1)` would be fine too, as long as nothing reads it"
    why: "That's what Miri rejected for `add(5)` on four elements: \"in-bounds pointer arithmetic failed\". `wrapping_add` is the one that may go further."
explain: "`end.offset_from(start)` is then the length, the use the docs give for `offset_from`."
```

```quiz
id: assign-or-write
question: "`p` points to a live `Noisy(\"a\")`. What does `ptr::write(p, Noisy(\"b\"))` do with `a`?"
options:
  - text: "Nothing: `a` is overwritten without being dropped, and leaks"
    correct: true
  - text: "Drops it, as `*p = Noisy(\"b\")` would"
    why: "The assignment drops the old value. \"write does not drop the contents of dst.\""
  - text: "Returns it"
    why: "That's `ptr::replace`, or `mem::replace`. `write` returns `()`."
explain: "`write` is for memory with no value in it yet. Over a live value it's safe, but leaks it."
```

```quiz
id: read-string
question: "`let copy = unsafe { ptr::read(&name) };` for a `String` `name`. What goes wrong?"
options:
  - text: "`copy` and `name` own the same buffer, and when both are dropped it's freed twice"
    correct: true
  - text: "`ptr::read` moves the `String` out, and `name` is left empty"
    why: "\"Reads the value from src without moving it. This leaves the memory in src unchanged.\""
  - text: "Nothing: `ptr::read` copies the heap buffer too"
    why: "It copies `size_of::<String>()` bytes: the pointer, the capacity and the length. Both copies point to one buffer: \"free(): double free detected\"."
explain: "The usual fixes: `mem::forget` one copy, or overwrite the source with `ptr::write` before it's dropped."
```

```quiz
id: overlap
question: "Shifting `values[1..4]` to `values[2..5]` within one array: which function?"
options:
  - text: "`ptr::copy`"
    correct: true
  - text: "`ptr::copy_nonoverlapping`"
    why: "The ranges share two elements. The debug build stopped on \"the specified memory ranges do not overlap\"."
  - text: "Either: they differ only in speed"
    why: "Overlapping ranges are undefined behaviour for `copy_nonoverlapping`. `copy` copies \"as if the bytes were copied from src to a temporary array\"."
explain: "`copy` is C's `memmove`, and `copy_nonoverlapping` is `memcpy`, with the arguments swapped and counted in elements."
```

```quiz
id: as-ref
question: "Why is `p.as_ref()` an `unsafe fn`, though it checks for null?"
options:
  - text: "A non-null pointer may still be dangling or misaligned, and `as_ref` would make a reference from it"
    correct: true
  - text: "It isn't `unsafe`: it returns an `Option`"
    why: "It is: \"you have to ensure that either the pointer is null or the pointer is convertible to a reference\"."
  - text: "Because it may panic on a null pointer"
    why: "A null pointer gives `None`, and `describe` printed \"null\"."
explain: "`as_ref` checks the one condition it can check. Alignment, liveness and aliasing are the caller's."
```

```command
id: miri
question: "Run the binary in the current package under Miri, which needs the nightly toolchain."
accept: [cargo +nightly miri run]
pattern: '^cargo \+nightly miri run( -q)?$'
placeholder: cargo …
```

## Practice

```task
id: rotate
title: Rotate with raw pointers
goal: |
  `~/lab/rotate` is a library with `rotate_left_one`, which moves every element of a slice one place left, and the first to the end: `[1, 2, 3]` becomes `[2, 3, 1]`. It reads the first element out with `ptr::read`, moves the rest left in one copy, and writes the first into the last place with `ptr::write`.

  Its tests don't get far. Fix it so that it works for any slice, the empty one too, and keep the raw pointers: the copy, the read and the write, each with a `SAFETY` comment on its `unsafe` block.
hints:
  - "Elements `1..len` go to `0..len - 1`. For three or more elements those two ranges share some, which `copy_nonoverlapping` doesn't allow."
  - "For an empty slice, `len - 1` overflows, and `ptr::read(p)` reads from a pointer that's valid for no reads at all. A slice of one element has nothing to move either."
  - "`values.rotate_left(1)` does the same without `unsafe`, and is what you'd write outside this exercise. The check wants the raw pointers."
folder: /home/learner/lab/rotate
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/rotate/Cargo.toml ]; then
    pkg /home/learner/lab/rotate
    cat > /home/learner/lab/rotate/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::ptr;

  /// Moves every element one place to the left, and the first to the end: `[1, 2, 3]` becomes
  /// `[2, 3, 1]`.
  pub fn rotate_left_one<T>(values: &mut [T]) {
      let len = values.len();
      let p = values.as_mut_ptr();
      // SAFETY: the first element is read out, the others are copied one place left, and the first
      // is written to the last place, so each element is in the slice once at the end
      unsafe {
          let first = ptr::read(p);
          ptr::copy_nonoverlapping(p.add(1), p, len - 1);
          ptr::write(p.add(len - 1), first);
      }
  }
  RS
  fi
checks:
  - name: rotate_left_one rotates any slice
    run: |
      sy-test /home/learner/lab/rotate <<'RS'
      use rotate::rotate_left_one;

      #[test]
      fn numbers() {
          let mut values = [1, 2, 3, 4, 5];
          rotate_left_one(&mut values);
          assert_eq!(values, [2, 3, 4, 5, 1]);
          rotate_left_one(&mut values);
          assert_eq!(values, [3, 4, 5, 1, 2]);
      }

      #[test]
      fn strings() {
          let mut names: Vec<String> = ["ada", "grace", "barbara"].map(String::from).to_vec();
          rotate_left_one(&mut names);
          assert_eq!(names, ["grace", "barbara", "ada"]);
      }

      #[test]
      fn short_slices() {
          let mut empty: Vec<String> = Vec::new();
          rotate_left_one(&mut empty);
          assert!(empty.is_empty());
          let mut one = [String::from("solo")];
          rotate_left_one(&mut one);
          assert_eq!(one, ["solo"]);
          let mut two = [1, 2];
          rotate_left_one(&mut two);
          assert_eq!(two, [2, 1]);
      }
      RS
    expect: ok
    timeout: 120
  - name: No copy_nonoverlapping is left
    run: grep -c 'copy_nonoverlapping' /home/learner/lab/rotate/src/lib.rs
    expect: "0"
  - name: The slice is still moved through a raw pointer
    run: grep -c 'as_mut_ptr()' /home/learner/lab/rotate/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/rotate
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/rotate
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::ptr;

  /// Moves every element one place to the left, and the first to the end: `[1, 2, 3]` becomes
  /// `[2, 3, 1]`.
  pub fn rotate_left_one<T>(values: &mut [T]) {
      let len = values.len();
      if len < 2 {
          return;
      }
      let p = values.as_mut_ptr();
      // SAFETY: len is at least 2, so p is valid for reads, and 1..len and 0..len - 1 are both in
      // the slice. copy allows them to overlap. The first element is read out, the others are
      // copied one place left, and the first is written to the last place, so each element is in
      // the slice once at the end
      unsafe {
          let first = ptr::read(p);
          ptr::copy(p.add(1), p, len - 1);
          ptr::write(p.add(len - 1), first);
      }
  }
  RS
  cargo build
```

```task
id: position
title: Walk a slice by pointer
goal: |
  `~/lab/position` is a library with `position(values, target)`, which should return the index of the first element equal to `target`, or `None`. It's a `todo!()`.

  Write it by walking a raw pointer from the start of `values` to its end, one element at a time, and turn the pointer that finds `target` back into an index with `offset_from`. Each `unsafe` block gets a `SAFETY` comment, since the crate turns on `undocumented_unsafe_blocks`.
hints:
  - "`values.as_ptr_range()` gives `start..end`, two `*const i32`s, with `end` one past the last element."
  - "Loop while `p != end`. `*p` is then in the slice, and `p.add(1)` is at most `end`."
  - "`p.offset_from(start)` is an `isize`, never negative here. `p.offset_from_unsigned(start)` gives a `usize` directly."
folder: /home/learner/lab/position
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/position/Cargo.toml ]; then
    pkg /home/learner/lab/position
    cat > /home/learner/lab/position/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// The index of the first element equal to `target`, found by walking a raw pointer from the
  /// start of `values` to its end, or `None` if there's none.
  pub fn position(values: &[i32], target: i32) -> Option<usize> {
      let _ = (values, target);
      todo!()
  }
  RS
  fi
checks:
  - name: position finds the first match, or None
    run: |
      sy-test /home/learner/lab/position <<'RS'
      use position::position;

      #[test]
      fn found() {
          let values = [4, 8, 15, 16, 23, 42];
          assert_eq!(position(&values, 4), Some(0));
          assert_eq!(position(&values, 16), Some(3));
          assert_eq!(position(&values, 42), Some(5));
      }

      #[test]
      fn first_of_several() {
          assert_eq!(position(&[7, 1, 7, 1], 1), Some(1));
          assert_eq!(position(&[7, 7, 7], 7), Some(0));
      }

      #[test]
      fn not_found() {
          assert_eq!(position(&[1, 2, 3], 4), None);
          assert_eq!(position(&[], 0), None);
      }
      RS
    expect: ok
    timeout: 120
  - name: The index comes from offset_from
    run: grep -q 'offset_from' /home/learner/lab/position/src/lib.rs && echo yes
    expect: "yes"
  - name: No slice iterator does the walking
    run: grep -c -E '\.iter\(\)|\.position\(' /home/learner/lab/position/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/position
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/position
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// The index of the first element equal to `target`, found by walking a raw pointer from the
  /// start of `values` to its end, or `None` if there's none.
  pub fn position(values: &[i32], target: i32) -> Option<usize> {
      let range = values.as_ptr_range();
      let mut p = range.start;
      while p != range.end {
          // SAFETY: p is in start..end, so it points to an element of values
          if unsafe { *p } == target {
              // SAFETY: p and start are in the same slice, and p is not before start
              return Some(unsafe { p.offset_from_unsigned(range.start) });
          }
          // SAFETY: p is before end, so p.add(1) is at most end, one past the last element
          p = unsafe { p.add(1) };
      }
      None
  }
  RS
  cargo build
```
