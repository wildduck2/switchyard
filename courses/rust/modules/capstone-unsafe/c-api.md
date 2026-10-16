---
id: c-api
title: "A C API"
summary: "The last lesson of the capstone gives the ring a second caller: one the compiler cannot help. C has no generics, no `Option`, no destructors and no borrow checker, so the boundary is an opaque handle and seven `extern \"C\"` functions that answer in pointers, `bool` and out-parameters, each with the promise it needs written down. cbindgen writes the header from the Rust, a C program drives the queue, and a capacity of zero shows what a panic does on the way out: an `extern \"C\"` function that unwinds aborts the process, and the fix is to catch it at the edge and answer in C's own terms."
minutes: 70
objectives:
  - "Put an opaque handle over a generic structure, and say why a private field and no `repr(C)` is all that takes"
  - "Write `extern \"C\"` entry points that answer in pointers, `bool` and out-parameters, each with a `# Safety` section"
  - "Turn C's null pointer into an `Option` with `as_ref` and `as_mut`, and check an out-pointer before taking the element"
  - "Generate the header with cbindgen from a `cbindgen.toml`, and read what it made of each signature"
  - "Build a `staticlib` beside the `rlib`, link a C program against it with the libraries `rustc` names, and relink it when the library changes"
  - "Catch a panic at the boundary so a function gives C a null pointer instead of aborting the process"
  - "Drive the C API from Rust tests, so Miri watches the same calls C makes"
sources:
  - title: "The Rustonomicon, Foreign Function Interface"
    url: https://doc.rust-lang.org/nomicon/ffi.html
  - title: "The Rust Reference, Linkage"
    url: https://doc.rust-lang.org/reference/linkage.html
  - title: "The Rust Reference, extern function qualifiers"
    url: https://doc.rust-lang.org/reference/items/functions.html#extern-function-qualifiers
  - title: "cbindgen, the user docs"
    url: https://github.com/mozilla/cbindgen/blob/main/docs.md
  - title: "std::panic::catch_unwind"
    url: https://doc.rust-lang.org/std/panic/fn.catch_unwind.html
  - title: "pointer::as_ref"
    url: https://doc.rust-lang.org/std/primitive.pointer.html#method.as_ref
resources:
  - title: "RFC 2945, C unwind ABI"
    url: https://rust-lang.github.io/rfcs/2945-c-unwind-abi.html
    kind: reference
    note: "Why `extern \"C\"` aborts on an escaping unwind and what `extern \"C-unwind\"` is for, with the table of which ABI does what."
  - title: "cbindgen on GitHub"
    url: https://github.com/mozilla/cbindgen
    kind: tool
    note: "The README and the template `cbindgen.toml`, which lists every option with its default — `include_guard` and `usize_is_size_t` among them."
  - title: "The Rust Edition Guide, Unsafe attributes"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-attributes.html
    kind: reference
    note: "Why edition 2024 writes `#[unsafe(no_mangle)]`: a chosen symbol name can replace one the program already has."
---

Every caller the ring has had so far was Rust. The tests, the examples, the doc tests: all of them were compiled against the crate, and between them and every mistake stood a compiler that knew what `Ring<T>` was, which borrow each reference came from, and when to run the destructor. The safe API exists because of that compiler. It is what makes `get_mut` able to hand out an exclusive reference and know it is the only one.

This lesson adds a caller with none of that. C has no generics, so `Ring<T>` cannot cross the boundary. It has no `Option` and no `Result`, so there is nothing to give back a missing element in. It has no destructors, so nothing frees the ring when a variable goes out of scope. And it has no borrow checker, so every promise the compiler used to keep becomes a sentence in a comment that a person has to read.

What crosses instead is a pointer C cannot look inside, and seven functions that speak in pointers, `bool` and out-parameters. The invariants from the first lesson do not change — the ring is the same ring — but the question of who keeps them does. Inside the crate, the compiler. At the boundary, the caller, which is why every function here carries a `# Safety` section saying exactly what it is trusting.

Then two things that only happen at a boundary. The header, which has to say all of this in C, and which cbindgen writes from the Rust so the two cannot drift apart. And the panic, which has nowhere to go: an `extern "C"` function whose body unwinds does not return an error to C, it ends the process. The capstone finishes by making the one function that can panic answer instead.
## What C does not have

The crate is where the last lesson left it: the ring, its iterators, the unwind tests and two examples.

```console runnable
$ wc -l Cargo.toml src/*.rs tests/*.rs examples/*.rs
    6 Cargo.toml
   46 src/into_iter.rs
  167 src/iter.rs
   22 src/lib.rs
  631 src/ring.rs
  104 tests/unwind.rs
   26 examples/mean.rs
   24 examples/window.rs
 1026 total
$ cat Cargo.toml
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[dependencies]
$ cargo test -q --offline 2>&1 | grep -E '^test result'
test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.08s
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

A thousand lines over seven files, and a manifest of six: a name, a version, an edition and an empty dependency table. Twenty-three unit tests, three unwind tests and two doc tests, all passing. Nothing in this lesson changes `src/ring.rs` — the structure is finished, and what is left is a second way to reach it.

Start from what the other side cannot do, because every decision below follows from it.

- **No generics.** `Ring<T>` is one type for every `T`. C has no such idea, so a C API offers a concrete instance of it: this one is `Ring<i64>`, because `int64_t` is a type C has and 64-bit integers are what the examples in this capstone have been queueing. A crate that needs more element types writes more handles, and a crate that needs any element type ends up passing sizes and function pointers, which is what C libraries do.
- **No `Option` and no `Result`.** There is no shape in C that is either a value or nothing. The two ways round it are a sentinel — a null pointer for a ring that could not be made — and an out-parameter plus a `bool`: C passes somewhere to put the answer, and the function says whether it put one there.
- **No destructors.** Nothing runs when a C variable goes out of scope. A ring that crosses the boundary stays alive until C asks for it to be freed, by name, which means the API needs a function whose only job is that, and a sentence saying who may call it and when.
- **No borrow checker.** Inside the crate, invariant 1 — the allocation is live and came from this layout — is kept by the fact that only `Ring` can touch `ptr`. At the boundary nothing stops C from freeing a ring and then pushing to it. That cannot be prevented; it can only be written down, and written down is what a `# Safety` section is.

So: one opaque handle, seven functions, and a header that says all of this in C.

## An opaque handle, and five functions

The boundary goes in its own module. Nothing else in the crate changes, and nothing in the module reaches into `Ring`'s internals — it calls the same safe API the tests do.

```console runnable
$ cat src/capi.rs
//! The ring, as C sees it.
//!
//! C has no generics, no Option, no Result and no destructors, so this module speaks in pointers,
//! bool and out-parameters: one opaque handle, and one function for each thing the ring does.
//! Every function here is the edge of the crate, the line where an invariant stops being something
//! the compiler keeps and starts being something the caller promises, so every one of them says in
//! a Safety section what it expects. The doc comments are written for a C reader, because cbindgen
//! copies them into the header word for word.

use crate::ring::Ring;

/// A ring of 64-bit integers, as C holds it: a pointer it never looks inside.
///
/// The type is not repr(C) and its field is private, so cbindgen writes it as a struct with no
/// body. C can hold a RingI64 pointer and hand it back; it cannot read one.
pub struct RingI64 {
    inner: Ring<i64>,
}

/// A ring with room for capacity elements.
#[unsafe(no_mangle)]
pub extern "C" fn ring_i64_new(capacity: usize) -> *mut RingI64 {
    let ring = RingI64 {
        inner: Ring::with_capacity(capacity),
    };
    Box::into_raw(Box::new(ring))
}

/// Frees a ring that came from ring_i64_new.
///
/// # Safety
///
/// ring is null, or a pointer from ring_i64_new that has not been freed yet. After this call that
/// pointer is dangling, and handing it over a second time would free the same ring twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_free(ring: *mut RingI64) {
    if ring.is_null() {
        return;
    }
    // SAFETY: the caller promises a live pointer from `ring_i64_new`, which made it with
    // `Box::into_raw`, so the box takes that allocation back and drops the ring inside it.
    drop(unsafe { Box::from_raw(ring) });
}

/// How many elements the ring holds, or zero if ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_len(ring: *const RingI64) -> usize {
    // SAFETY: the caller promises null or a live pointer, and `as_ref` answers `None` for the
    // first. The shared reference it makes lives for this call only, and C is inside the call, so
    // nothing else can reach the ring while it exists.
    match unsafe { ring.as_ref() } {
        Some(ring) => ring.inner.len(),
        None => 0,
    }
}

/// How many elements the ring has room for, or zero if ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_capacity(ring: *const RingI64) -> usize {
    // SAFETY: as in `ring_i64_len`.
    match unsafe { ring.as_ref() } {
        Some(ring) => ring.inner.capacity(),
        None => 0,
    }
}

/// Puts value at the back of the ring; false if the ring is full, or ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_push(ring: *mut RingI64, value: i64) -> bool {
    // SAFETY: the caller promises null or a live pointer. `as_mut` answers `None` for null, and
    // the exclusive reference it makes is the only one there is: C handed the ring over for the
    // length of this call.
    let Some(ring) = (unsafe { ring.as_mut() }) else {
        return false;
    };
    ring.inner.push(value).is_ok()
}
$ cat src/lib.rs
//! `ring`: a queue with a fixed capacity, built twice.
//!
//! This capstone builds one data structure, and the spec is in the first lesson: a first in, first
//! out queue that holds at most the number of elements it was made with and never allocates again.
//! The first lesson wrote it in safe Rust, the second replaced the inside with one allocation and
//! one raw pointer, the third put a safe API with iterators over that core, and the fifth proved
//! the whole of it under Miri.
//!
//! This lesson adds a second API, for callers the compiler cannot help: [`capi`] is the same
//! queue, in the words C has. The `unsafe` stays in this crate either way — what changes is who
//! promises the invariants.
#![warn(missing_docs)]
#![deny(unsafe_op_in_unsafe_fn)]
#![warn(clippy::undocumented_unsafe_blocks)]

pub mod capi;
pub mod into_iter;
pub mod iter;
pub mod ring;

pub use crate::into_iter::IntoIter;
pub use crate::iter::{Iter, IterMut};
pub use crate::ring::Ring;
$ cat Cargo.toml
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[lib]
crate-type = ["lib", "staticlib", "cdylib"]

[dependencies]
$ cargo rustc -q --offline --lib --crate-type staticlib -- --print native-static-libs 2>&1 | grep -m 1 'native-static-libs:'
note: native-static-libs: -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
$ cargo build --offline 2>&1 | tail -2
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.37s
$ ls -l target/debug/libring.rlib target/debug/libring.a target/debug/libring.so | tr -s ' ' | cut -d ' ' -f 5,9
24595212 target/debug/libring.a
284302 target/debug/libring.rlib
4674752 target/debug/libring.so
$ nm -g --defined-only target/debug/libring.so | grep ring_i64
0000000000007e5c T ring_i64_capacity
0000000000007ed4 T ring_i64_free
0000000000007f48 T ring_i64_len
0000000000007fc0 T ring_i64_new
00000000000080b4 T ring_i64_push
```

`RingI64` is the handle, and the two things it does not have are what make it one. It is not `#[repr(C)]`, so its layout is Rust's business, and its field is private, so no code outside the module can read it. cbindgen turns a type like that into a struct with no body: C can hold a `RingI64 *`, pass it back, and compare it to `NULL`, and that is the whole of what C can do with it. It cannot ask for its size, allocate one, or read a field, because the header never tells it what is in there.

Inside the module the field is ordinary Rust, which is the point of wrapping rather than casting: `ring.inner.push(value)` is the same safe method the Rust tests call, so the boundary adds no new ways to break the invariants. It only adds new ways to be called.

Each function is then a translation.

`ring_i64_new` takes a `usize` and gives back a pointer. `Box::new` puts the ring on the heap — C needs an address that outlives the call, and the ring itself is only a pointer, a capacity, a head and a length, so what C holds is a pointer to those four fields rather than to the elements. `Box::into_raw` is the handover: it gives up the box's ownership and returns the raw pointer, so nothing on the Rust side will free it. From here on, that allocation is C's to give back.

Two attributes make it callable at all. `extern "C"` sets the calling convention, which is how the arguments and the return value are passed. `#[unsafe(no_mangle)]` keeps the symbol name as written, instead of the hashed name Rust gives its functions so that two crates can both have a `new`. The attribute is `unsafe` in edition 2024 for a reason worth knowing: a chosen symbol name can collide with one the program already has, and a crate that exports its own `malloc` by accident has replaced the allocator for the whole process without a line of unsafe code anywhere. The function itself is safe — it takes no pointer and makes no promise of the caller.

`ring_i64_free` is the first that does. Its `# Safety` section names the two things it accepts, null or a pointer from `ring_i64_new` that has not been freed, and says what the pointer is afterwards: dangling, because the allocation is gone and the value C holds is the old address. The body checks for null first, because C passes null for nothing and a library that aborts on it is unpleasant to use, and then `Box::from_raw` takes the allocation back. Dropping that box drops the `RingI64`, which drops the `Ring<i64>`, which runs the destructor from the last lesson: the guard, the elements, the allocation. One line of C gives all of that back.

`ring_i64_len` and `ring_i64_capacity` show the idiom the rest of the module is built on. `as_ref` on a `*const T` is an unsafe method that gives back `Option<&T>`: `None` for a null pointer, and `Some` of a shared reference otherwise. It does the null check and the dereference in one step, and it is the honest shape for an argument that is documented as nullable. The `SAFETY` comment has to answer the harder half: not just that the pointer is live — the caller promised that — but that the reference is sound, which it is because it lives only for this call, and C is inside this call for the whole of it, so no other reference to the ring can exist at the same time.

`ring_i64_push` is the same with `as_mut`, and then has something to throw away. `Ring::push` gives back `Result<(), T>`: the element comes back when the ring is full, because the ring will not drop a value the caller may still want. C has nowhere to put it, so `.is_ok()` turns the result into the `bool` the header promises and the value is dropped here. For `i64` that is nothing at all. For a handle holding a type with a destructor, this is the line where the API would have to say what happens to the element it could not take, and an out-parameter to give it back is usually the answer.

The last three pieces are around the module rather than in it. `src/lib.rs` gains `pub mod capi;` and a sentence about the second API. The module is public so that cbindgen can walk it and the integration test can call the functions by name; the symbols themselves would be exported from a private module just as well, which is another way of saying `no_mangle` ignores Rust's idea of privacy.

The manifest gains a `[lib]` section with three crate types, and one build produces all three. The `rlib` at 284 KB is for Rust: the test harnesses, the doc tests and the examples all link against it. The `staticlib` at 24 MB is an archive with the standard library inside it, for a C linker to copy the parts a program uses into that program. The `cdylib` at 4.6 MB is a shared object, for a program that would rather load it at run time. `nm -g --defined-only` on the shared object lists the five functions as `T` symbols — defined, in the text section, under exactly the names the header will use.

The line before the build is the one that makes the linking possible. `rustc --print native-static-libs` prints the list of system libraries the archive needs, and the note is the answer: `-lgcc_s -lutil -lrt -lpthread -lm -ldl -lc`. The standard library inside that archive calls into all of them, `rustc` knows which, and the C compiler does not. Note that the command has to be the one that compiles the archive: run after `cargo build` has already made it, there is no compilation left to print anything, and the output is empty.

## The header the crate writes

A header kept by hand drifts from the code it describes on the first afternoon somebody is in a hurry. cbindgen reads the crate instead and writes the header from it.

```console runnable
$ cat cbindgen.toml
language = "C"
include_guard = "RING_H"
autogen_warning = "/* Generated by cbindgen from src/capi.rs: don't edit it by hand. */"
usize_is_size_t = true
$ cbindgen --version
cbindgen 0.29.4
$ cbindgen -q --config cbindgen.toml --crate ring --output include/ring.h
$ cat include/ring.h
#ifndef RING_H
#define RING_H

/* Generated by cbindgen from src/capi.rs: don't edit it by hand. */

#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

/**
 * A ring of 64-bit integers, as C holds it: a pointer it never looks inside.
 *
 * The type is not repr(C) and its field is private, so cbindgen writes it as a struct with no
 * body. C can hold a RingI64 pointer and hand it back; it cannot read one.
 */
typedef struct RingI64 RingI64;

/**
 * A ring with room for capacity elements.
 */
struct RingI64 *ring_i64_new(size_t capacity);

/**
 * Frees a ring that came from ring_i64_new.
 *
 * # Safety
 *
 * ring is null, or a pointer from ring_i64_new that has not been freed yet. After this call that
 * pointer is dangling, and handing it over a second time would free the same ring twice.
 */
void ring_i64_free(struct RingI64 *ring);

/**
 * How many elements the ring holds, or zero if ring is null.
 *
 * # Safety
 *
 * ring is null, or a live pointer from ring_i64_new.
 */
size_t ring_i64_len(const struct RingI64 *ring);

/**
 * How many elements the ring has room for, or zero if ring is null.
 *
 * # Safety
 *
 * ring is null, or a live pointer from ring_i64_new.
 */
size_t ring_i64_capacity(const struct RingI64 *ring);

/**
 * Puts value at the back of the ring; false if the ring is full, or ring is null.
 *
 * # Safety
 *
 * ring is null, or a live pointer from ring_i64_new.
 */
bool ring_i64_push(struct RingI64 *ring, int64_t value);

#endif  /* RING_H */
```

Four options is the whole configuration. `language = "C"` is first because without it cbindgen writes C++. `include_guard` wraps the file in `#ifndef RING_H` and `#define RING_H`, so a translation unit that includes it twice reads it once. For this header the repetition would be harmless, because everything in it is a declaration and C has allowed an identical typedef and a repeated prototype since C11 — but a header that defines something, a struct body or an `enum` or a `static inline` function, is a redefinition error the second time round, and the guard is the convention that means nobody has to work out which kind of header they are holding. `autogen_warning` is a line of C put at the top of every generated header, where a person opening the file to edit it will read it. `usize_is_size_t` maps Rust's `usize` to C's `size_t` rather than to `uintptr_t`: both are pointer-sized on every platform this course runs on, and `size_t` is what a C programmer expects a count to be.

The command names the crate to read with `--crate ring` and the file to write with `--output`. What it reads is the source, not the compiled library: cbindgen parses `src/lib.rs`, follows the modules, and collects the `no_mangle` functions it finds along with the types their signatures mention. Nothing in the header came from the `.a` or the `.so`.

Read what it produced against what was written.

- The include guard and the warning are the two options, in the two places they belong.
- Five standard includes, chosen by what the signatures need: `stdbool.h` for `bool`, `stddef.h` for `size_t` — which is only there because of `usize_is_size_t` — `stdint.h` for `int64_t`, and `stdarg.h` and `stdlib.h` as cbindgen's defaults.
- `typedef struct RingI64 RingI64;` is the opaque handle: a struct declared and never defined, which C is happy to have pointers to and nothing else. The typedef is so C can write `RingI64 *` without the `struct` keyword, and the doc comment came along above it.
- Then one declaration per function, in the order the module declares them. `*mut RingI64` became `struct RingI64 *` and `*const RingI64` became `const struct RingI64 *`, so the header tells a C reader which functions change the ring. `usize` became `size_t`, `i64` became `int64_t`, and `bool` is C's `bool`.
- Every doc comment is in there, word for word, `# Safety` heading and all. That heading is Markdown and looks like nothing in C, but the sentence under it is the contract, and this is the only place a C programmer will ever read it. It is also why those comments are written without backticks or intra-doc links: in Rust's own documentation they would be formatting, and here they would be noise.

## A C program

```console runnable
$ cat c/drive.c
/* The ring from the other side: make one, fill it, ask how full it is, and give it back. */
#include <inttypes.h>
#include <stdio.h>

#include "ring.h"

int main(void) {
    RingI64 *ring = ring_i64_new(4);
    for (int64_t value = 10; value <= 50; value += 10) {
        printf("push %" PRId64 ": %s\n", value, ring_i64_push(ring, value) ? "in" : "full");
    }
    printf("holds %zu of %zu\n", ring_i64_len(ring), ring_i64_capacity(ring));
    ring_i64_free(ring);
    return 0;
}
$ gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
$ ./target/drive
push 10: in
push 20: in
push 30: in
push 40: in
push 50: full
holds 4 of 4
$ ldd target/drive
	linux-vdso.so.1 (0x0000ffffbb0ee000)
	libgcc_s.so.1 => /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 (0x0000ffffbaf50000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffbad80000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffbb0a0000)
```

The program is ordinary C. `inttypes.h` is for `PRId64`, the printf conversion for an `int64_t`, which is `%ld` on this platform and `%lld` on others — C's way of not having a portable format for a 64-bit integer. The crate's own header is included with quotes rather than angle brackets, and `-Iinclude` is how the compiler finds it.

The loop pushes five values into a ring with room for four and prints what each push answered: four `in`, then `full`. The last line asks the ring both of its sizes with `%zu`, the conversion for a `size_t`, which is what those two functions return because of one line in `cbindgen.toml`. Without `usize_is_size_t` they would come back as `uintptr_t`: the same width on this platform, and still the wrong thing for a count to be. Then the ring goes back.

The compile is where the pieces meet. `-Wall -Werror` is not decoration: a boundary is exactly where a warning means a mismatch between two languages' idea of a type, and the header is generated, so the only way a warning appears is if something is genuinely wrong. `-Iinclude` finds `ring.h`. Then the object file, the archive, and the seven libraries from the note. Order matters to a C linker: the archive comes after the file that needs symbols from it, and the system libraries after the archive that needs them.

`ldd` on the result lists `libgcc_s`, `libc` and the loader, and no `libring.so` anywhere. That is what a static library is: the parts of the Rust code this program uses were copied into the program, which now runs with no Rust artifact beside it. `libgcc_s` is in the list because that is where the unwinding machinery lives, which the next section is about.

## A capacity of zero

Everything so far was a call that worked. Here is one that does not.

```console runnable
$ cat c/zero.c
/* A capacity of zero: the one call the ring refuses. */
#include <stdio.h>

#include "ring.h"

int main(void) {
    RingI64 *ring = ring_i64_new(0);
    printf("ring: %s\n", ring == NULL ? "null" : "made");
    ring_i64_free(ring);
    return 0;
}
$ gcc -Wall -Werror -Iinclude -o target/zero c/zero.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
$ ./target/zero 2>&1 | grep -v -E '^ '; echo "exit ${PIPESTATUS[0]}"

thread '<unnamed>' (135035) panicked at src/ring.rs:65:9:
a ring holds at least one element
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread '<unnamed>' (135035) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:225:5:
panic in a function that cannot unwind
stack backtrace:
thread caused non-unwinding panic. aborting.
exit 134
```

`Ring::with_capacity` asserts that the capacity is at least one, and has since the second lesson of this capstone: a ring with no slots has nowhere to put an element and nothing sensible to answer about its head. The assert is the right behaviour for a Rust caller, who gets a panic with a message at the line that asked for the impossible thing.

What C gets is the process ending. Read the output in order: the assert panics, with its message and the note about `RUST_BACKTRACE` that every panic prints. Then a second panic, from `core`'s panicking module, whose message is that there is a panic in a function that cannot unwind. Then a backtrace — trimmed here by the grep, because the full one is forty lines of the standard library's own frames — ending in `ring_i64_new` at `src/capi.rs:22`, which is the `extern "C"` function the unwind tried to leave through. Then the line that says what happened: a thread caused a non-unwinding panic, so the process aborts. The shell reports the status as 134, which is 128 plus signal 6, `SIGABRT`.

The rule behind that is short. An `extern "C"` function may not unwind, because the C frame that called it has no idea what a Rust unwind is: there is nothing in a C function's calling convention that says how to run destructors on the way past. Rust does not leave it as undefined behaviour — it inserts a guard at the edge of every such function, and an unwind that reaches it aborts. That is a defined outcome, deliberately chosen, and it is still a terrible answer to give a caller: the program printed nothing of its own, because `printf` never ran, and from C's side an ordinary function call killed everything.

Two details in that output are worth noticing. The thread is `'<unnamed>'`, because the thread was made by the C runtime and Rust never gave it a name — the only sign in the message that the process did not start in Rust. And `ring_i64_free` was never reached, which is the general shape of the problem: an abort at a boundary skips every bit of cleanup on both sides.

Rust has an ABI for the other behaviour, `extern "C-unwind"`, for callers that are prepared to have a foreign exception pass through them. That is not this. A C program is not prepared, so the boundary has to answer in a value C can read, and the only function here that can panic is the one that makes a ring.

## The rest of the boundary

Three changes: a guard in `ring_i64_new`, and the two functions that answer with an out-parameter.

```console runnable
$ cat src/capi.rs
//! The ring, as C sees it.
//!
//! C has no generics, no Option, no Result and no destructors, so this module speaks in pointers,
//! bool and out-parameters: one opaque handle, and one function for each thing the ring does.
//! Every function here is the edge of the crate, the line where an invariant stops being something
//! the compiler keeps and starts being something the caller promises, so every one of them says in
//! a Safety section what it expects. The doc comments are written for a C reader, because cbindgen
//! copies them into the header word for word.
//!
//! Nothing here may unwind into C. An extern "C" function whose body panics aborts the process,
//! which is defined behaviour and a terrible answer, so the one function that can panic catches it
//! and says no in C's own terms.

use crate::ring::Ring;
use std::panic;
use std::ptr;

/// A ring of 64-bit integers, as C holds it: a pointer it never looks inside.
///
/// The type is not repr(C) and its field is private, so cbindgen writes it as a struct with no
/// body. C can hold a RingI64 pointer and hand it back; it cannot read one.
pub struct RingI64 {
    inner: Ring<i64>,
}

/// A ring with room for capacity elements, or null if there can be no such ring.
///
/// A capacity of zero, or one too large to fit in memory, gives null.
#[unsafe(no_mangle)]
pub extern "C" fn ring_i64_new(capacity: usize) -> *mut RingI64 {
    // `Ring::with_capacity` panics on a capacity of zero, and a panic that reaches C ends the
    // process. Catch it at the edge and answer in the only way C can read: a null pointer.
    let made = panic::catch_unwind(|| Ring::with_capacity(capacity));
    match made {
        Ok(inner) => Box::into_raw(Box::new(RingI64 { inner })),
        Err(_) => ptr::null_mut(),
    }
}

/// Frees a ring that came from ring_i64_new.
///
/// # Safety
///
/// ring is null, or a pointer from ring_i64_new that has not been freed yet. After this call that
/// pointer is dangling, and handing it over a second time would free the same ring twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_free(ring: *mut RingI64) {
    if ring.is_null() {
        return;
    }
    // SAFETY: the caller promises a live pointer from `ring_i64_new`, which made it with
    // `Box::into_raw`, so the box takes that allocation back and drops the ring inside it.
    drop(unsafe { Box::from_raw(ring) });
}

/// How many elements the ring holds, or zero if ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_len(ring: *const RingI64) -> usize {
    // SAFETY: the caller promises null or a live pointer, and `as_ref` answers `None` for the
    // first. The shared reference it makes lives for this call only, and C is inside the call, so
    // nothing else can reach the ring while it exists.
    match unsafe { ring.as_ref() } {
        Some(ring) => ring.inner.len(),
        None => 0,
    }
}

/// How many elements the ring has room for, or zero if ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_capacity(ring: *const RingI64) -> usize {
    // SAFETY: as in `ring_i64_len`.
    match unsafe { ring.as_ref() } {
        Some(ring) => ring.inner.capacity(),
        None => 0,
    }
}

/// Puts value at the back of the ring; false if the ring is full, or ring is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_push(ring: *mut RingI64, value: i64) -> bool {
    // SAFETY: the caller promises null or a live pointer. `as_mut` answers `None` for null, and
    // the exclusive reference it makes is the only one there is: C handed the ring over for the
    // length of this call.
    let Some(ring) = (unsafe { ring.as_mut() }) else {
        return false;
    };
    ring.inner.push(value).is_ok()
}

/// Takes the oldest element out of the ring and writes it to out; false if the ring is empty, or
/// either pointer is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new. out is null, or points to room for one
/// 64-bit integer, aligned as C aligns one.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_pop(ring: *mut RingI64, out: *mut i64) -> bool {
    // SAFETY: as in `ring_i64_push`.
    let Some(ring) = (unsafe { ring.as_mut() }) else {
        return false;
    };
    if out.is_null() {
        return false;
    }
    let Some(value) = ring.inner.pop() else {
        return false;
    };
    // SAFETY: `out` is not null, and the caller promises room there for one aligned `i64`. A
    // `write` does not read what those bytes held, so memory C has not written to is a fine
    // target.
    unsafe { out.write(value) };
    true
}

/// Writes the element index places after the oldest to out; false if there is no such element, or
/// either pointer is null.
///
/// # Safety
///
/// ring is null, or a live pointer from ring_i64_new. out is null, or points to room for one
/// 64-bit integer, aligned as C aligns one.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ring_i64_get(ring: *const RingI64, index: usize, out: *mut i64) -> bool {
    // SAFETY: as in `ring_i64_len`.
    let Some(ring) = (unsafe { ring.as_ref() }) else {
        return false;
    };
    if out.is_null() {
        return false;
    }
    let Some(value) = ring.inner.get(index) else {
        return false;
    };
    // SAFETY: as in `ring_i64_pop`.
    unsafe { out.write(*value) };
    true
}
$ cargo build --offline 2>&1 | tail -2
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.32s
$ nm -g --defined-only target/debug/libring.so | grep -c ring_i64
7
$ cbindgen -q --config cbindgen.toml --crate ring --output include/ring.h
$ grep -n -B 4 'ring_i64_new(size_t' include/ring.h
21- * A ring with room for capacity elements, or null if there can be no such ring.
22- *
23- * A capacity of zero, or one too large to fit in memory, gives null.
24- */
25:struct RingI64 *ring_i64_new(size_t capacity);
$ grep -n -E '^(typedef|void|bool|size_t|struct)' include/ring.h
18:typedef struct RingI64 RingI64;
25:struct RingI64 *ring_i64_new(size_t capacity);
35:void ring_i64_free(struct RingI64 *ring);
44:size_t ring_i64_len(const struct RingI64 *ring);
53:size_t ring_i64_capacity(const struct RingI64 *ring);
62:bool ring_i64_push(struct RingI64 *ring, int64_t value);
73:bool ring_i64_pop(struct RingI64 *ring, int64_t *out);
84:bool ring_i64_get(const struct RingI64 *ring, size_t index, int64_t *out);
$ ./target/zero 2>&1 | grep -v -E '^ '; echo "exit ${PIPESTATUS[0]}"

thread '<unnamed>' (135092) panicked at src/ring.rs:65:9:
a ring holds at least one element
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread '<unnamed>' (135092) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:225:5:
panic in a function that cannot unwind
stack backtrace:
thread caused non-unwinding panic. aborting.
exit 134
$ gcc -Wall -Werror -Iinclude -o target/zero c/zero.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
$ ./target/zero 2>&1 | grep -v -E '^ '; echo "exit ${PIPESTATUS[0]}"

thread '<unnamed>' (135101) panicked at src/ring.rs:65:9:
a ring holds at least one element
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
ring: null
exit 0
```

`panic::catch_unwind` runs a closure and gives back `Result<T, Box<dyn Any + Send>>`: the value if it returned, the panic payload if it unwound. Here the closure captures nothing but a `usize`, so there is no `AssertUnwindSafe` to argue about, and the two arms say what C gets: a pointer to a boxed ring, or `ptr::null_mut()`. The payload is dropped — it holds the panic message, and a larger boundary would stash it somewhere a `ring_last_error` function could find, which is how C libraries have always done this.

What `catch_unwind` is not is a general safety net. It catches an unwind, so it catches nothing in a crate built with `panic = "abort"`, and nothing from a panic that happens while another panic is unwinding. It is also not a substitute for knowing which functions can panic: the other six here cannot, and each one is a few lines you can read to the end, which is the only reason it is reasonable to leave them bare.

`ring_i64_pop` is the out-parameter idiom in full, and the order of its three checks is the whole design:

1. The ring pointer, through `as_mut`, which answers `None` for null.
2. The out pointer, for null, **before** anything is taken out of the ring. Checking it afterwards would mean an element had already left the queue with nowhere to go, and a caller who passed null by mistake would have lost it. A failed call must change nothing.
3. The element itself, through `Ring::pop`, which answers `None` for an empty ring.

Only then `out.write(value)`. A `write` through a raw pointer stores the value without reading what those bytes held and without dropping it, which is right in both directions: memory C has never written to is a fine target, and whatever happened to be in that variable was C's business, not a Rust value with a destructor. For a handle over a type that does have one, this is the second place the API would need a rule, and saying that `out` must point at uninitialised memory is the usual one.

`ring_i64_get` is the same shape with one difference: the index comes from C and may be anything at all, including `usize::MAX`, and nothing checks it here. It does not need to. `Ring::get` answers `None` for any index that is not in the live region, which is invariant 4 doing its job, and the boundary just passes that answer on as `false`. A bound check written again here would be a second copy of the rule that could disagree with the first.

One syntactic thing, because the compiler has an opinion about it. `let Some(ring) = unsafe { ring.as_mut() } else { … }` does not parse: a `let … else` statement may not have an expression that ends in a block, and the error says so with the fix, which is to put the `unsafe` block in parentheses. The alternative shape is the `match` that `ring_i64_len` uses, and either is fine — `let … else` reads better when there is work after it, and `match` reads better when there is not.

Then the three commands after the rebuild, which are the point of this section.

`nm` now counts seven, so the two new functions are in the library. cbindgen, run again, puts them in the header: `bool ring_i64_pop(struct RingI64 *ring, int64_t *out);`, with `int64_t *` for the out-parameter, and the comment above `ring_i64_new` now says what null means — the header followed the doc comment, because the doc comment is where that fact lives.

And then `./target/zero` aborts again, with the same message, from the same library that was just rebuilt. Nothing is wrong: a static library is copied into the program by the linker, so the program still holds the old `ring_i64_new`. Relinking it is the fix, and the second run prints `ring: null` and leaves with status 0. This is the cost of the `.a` that `ldd` showed: nothing to deploy beside the binary, and nothing updated underneath it either.

One thing that did not change is the panic message, which is still printed in the run that ends in `null`. Catching a panic does not silence it: the hook runs first, while the panic is still happening, and only then does the unwind start looking for a `catch_unwind`. A boundary that must be quiet replaces the hook, which is what the tests below do for the one call that needs it.

## The queue, from C

```console runnable
$ cat c/drive.c
/* The ring from the other side: fill it, read it, drain it, and give it back. */
#include <inttypes.h>
#include <stdio.h>

#include "ring.h"

int main(void) {
    RingI64 *ring = ring_i64_new(4);
    if (ring == NULL) {
        printf("no ring\n");
        return 1;
    }
    for (int64_t value = 10; value <= 50; value += 10) {
        printf("push %" PRId64 ": %s\n", value, ring_i64_push(ring, value) ? "in" : "full");
    }
    printf("holds %zu of %zu\n", ring_i64_len(ring), ring_i64_capacity(ring));
    int64_t second = -1;
    if (ring_i64_get(ring, 1, &second)) {
        printf("one place after the oldest: %" PRId64 "\n", second);
    }
    int64_t value = -1;
    while (ring_i64_pop(ring, &value)) {
        printf("pop %" PRId64 ", %zu left\n", value, ring_i64_len(ring));
    }
    printf("an empty ring pops: %s\n", ring_i64_pop(ring, &value) ? "something" : "nothing");
    printf("an empty ring reads: %s\n", ring_i64_get(ring, 0, &value) ? "something" : "nothing");
    printf("and value is still %" PRId64 "\n", value);
    ring_i64_free(ring);
    return 0;
}
$ gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
$ ./target/drive
push 10: in
push 20: in
push 30: in
push 40: in
push 50: full
holds 4 of 4
one place after the oldest: 20
pop 10, 3 left
pop 20, 2 left
pop 30, 1 left
pop 40, 0 left
an empty ring pops: nothing
an empty ring reads: nothing
and value is still 40
$ cat c/twice.c
/* The header, twice in one file: what the include guard is for. */
#include "ring.h"
#include "ring.h"

size_t (*how_many)(const RingI64 *) = ring_i64_len;
$ gcc -Wall -Werror -Iinclude -fsyntax-only c/twice.c && echo 'the second include was skipped'
the second include was skipped
```

The full program is the API's own summary. The null check first, because that is what the header promises. The fill, the read at index 1 — twenty, one place after the oldest, which is the ring's own idea of an index and not a slot in the allocation. The drain, with the length printed after each pop, counting down to zero. Then the two calls on an empty ring, both answering nothing.

The last line is the contract being pinned: `value` is still 40, the last element the ring did hand over. Neither of the two failed calls wrote to it. A C programmer reading this output learns something the header only implies — that a `false` means the out-parameter was left alone — and the tests in the next section are what keep it true.

`twice.c` is three lines and a check. The header is included twice in one translation unit, the compile is syntax-only, and it passes because the include guard made the second include expand to nothing. The function-pointer line gives the file something to declare, and it declares it with the header's own prototype, so a header whose signatures were wrong would fail here too.

## The same calls, where Miri can watch them

The C program is the real test of a C API: it is the one that goes through the C compiler, the real calling convention and the linker. What it cannot do is run under Miri, which is the only thing in this capstone that can see a write one byte past the end of an allocation. So the calls get a second caller, in Rust.

```console runnable
$ cat tests/capi.rs
//! The C API, driven from Rust, where Miri can watch it.
//!
//! The functions here are the ones C calls: the same names, the same pointers, the same answers. A
//! C program is the real test of a C API, but it runs outside the interpreter. These run inside
//! it, so a write past the end of the allocation or a second free is caught rather than printed.

use ring::capi::{
    RingI64, ring_i64_capacity, ring_i64_free, ring_i64_get, ring_i64_len, ring_i64_new,
    ring_i64_pop, ring_i64_push,
};
use std::panic;
use std::ptr;

/// Runs `f` with the panic message turned off, for the one call that panics inside and catches it
fn quietly<R>(f: impl FnOnce() -> R) -> R {
    let hook = panic::take_hook();
    panic::set_hook(Box::new(|_| {}));
    let out = f();
    panic::set_hook(hook);
    out
}

#[test]
fn a_ring_crosses_the_boundary_and_comes_back() {
    let ring = ring_i64_new(3);
    assert!(!ring.is_null());
    // SAFETY: the pointer came from `ring_i64_new` and is freed once, at the end.
    unsafe {
        assert!(ring_i64_push(ring, 10));
        assert!(ring_i64_push(ring, 20));
        assert!(ring_i64_push(ring, 30));
        assert!(!ring_i64_push(ring, 40), "there is room for three");
        assert_eq!(ring_i64_len(ring), 3);
        assert_eq!(ring_i64_capacity(ring), 3);
        let mut value = 0;
        assert!(ring_i64_get(ring, 1, &mut value));
        assert_eq!(value, 20, "one place after the oldest");
        assert!(ring_i64_pop(ring, &mut value));
        assert_eq!(value, 10, "the oldest comes out first");
        assert_eq!(ring_i64_len(ring), 2);
        ring_i64_free(ring);
    }
}

#[test]
fn a_capacity_of_zero_is_a_null_pointer_and_not_a_panic() {
    let ring = quietly(|| ring_i64_new(0));
    assert!(ring.is_null());
    // SAFETY: null is one of the two things `ring_i64_free` takes, and it does nothing with it.
    unsafe { ring_i64_free(ring) };
}

#[test]
fn a_null_ring_answers_every_question() {
    let ring: *mut RingI64 = ptr::null_mut();
    let mut value = -1;
    // SAFETY: null is one of the two things every one of these functions takes.
    unsafe {
        assert_eq!(ring_i64_len(ring), 0);
        assert_eq!(ring_i64_capacity(ring), 0);
        assert!(!ring_i64_push(ring, 10));
        assert!(!ring_i64_pop(ring, &mut value));
        assert!(!ring_i64_get(ring, 0, &mut value));
        ring_i64_free(ring);
    }
    assert_eq!(value, -1, "and writes nothing on the way");
}

#[test]
fn a_null_out_pointer_loses_nothing() {
    let ring = ring_i64_new(2);
    // SAFETY: the pointer came from `ring_i64_new` and is freed once, at the end.
    unsafe {
        assert!(ring_i64_push(ring, 10));
        assert!(
            !ring_i64_pop(ring, ptr::null_mut()),
            "there is nowhere to put it"
        );
        assert_eq!(ring_i64_len(ring), 1, "so the element is still in the ring");
        let mut value = 0;
        assert!(ring_i64_pop(ring, &mut value));
        assert_eq!(value, 10);
        ring_i64_free(ring);
    }
}

#[test]
fn an_index_past_the_end_writes_nothing() {
    let ring = ring_i64_new(2);
    let mut value = -1;
    // SAFETY: the pointer came from `ring_i64_new` and is freed once, at the end.
    unsafe {
        assert!(ring_i64_push(ring, 10));
        assert!(
            !ring_i64_get(ring, 1, &mut value),
            "the second slot is empty"
        );
        assert!(!ring_i64_get(ring, usize::MAX, &mut value));
        ring_i64_free(ring);
    }
    assert_eq!(value, -1);
}
$ cargo test --offline --test capi 2>&1 | tail -8
test a_null_out_pointer_loses_nothing ... ok
test a_capacity_of_zero_is_a_null_pointer_and_not_a_panic ... ok
test a_null_ring_answers_every_question ... ok
test a_ring_crosses_the_boundary_and_comes_back ... ok
test an_index_past_the_end_writes_nothing ... ok

test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo +nightly miri test --offline --test capi 2>&1 | tail -6
test a_null_ring_answers_every_question ... ok
test a_ring_crosses_the_boundary_and_comes_back ... ok
test an_index_past_the_end_writes_nothing ... ok

test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.55s
```

The functions in `capi` are ordinary Rust functions with an unusual calling convention and a name that was not mangled, so an integration test can import them and call them like anything else. Every call needs `unsafe`, for the same reason C's calls do: the promises in those `# Safety` sections are now this test's to keep, and it keeps them by freeing each ring exactly once at the end.

`quietly` is there for one test. `panic::take_hook` gives back the current hook and leaves the default in place; setting a hook that does nothing, calling the function, and then putting the old one back means the one call that panics inside — and catches it — prints nothing. The same helper appeared in the last lesson's unwind tests, for the same reason: a test suite that prints a panic message on a passing run teaches a reader to ignore panic messages.

The five tests are the five sentences of the contract.

- A ring crosses the boundary and comes back: three pushes into a ring of three, a fourth refused, both sizes, a read at index 1, a pop, the length after it, and then `free`. This is the C program, in Rust, under the interpreter.
- A capacity of zero is a null pointer and not a panic. And freeing null does nothing, which the header promises and nothing else here would catch.
- A null ring answers every question: zero, zero, false, false, false, and `free` does nothing. The assertion at the end is the part that matters — `value` is untouched, so none of those failed calls wrote through the out-pointer it was given.
- A null out-pointer loses nothing: the push went in, the pop with a null out answered false, and the length is still one. Then a real pop gets the element. This is the test that fails if the two checks in `pop` are the other way round.
- An index past the end writes nothing, for the slot just past the live region and for `usize::MAX`, with the sentinel unchanged after both.

Both runs pass five tests. What Miri was watching, in those five: the `Box::into_raw` and `Box::from_raw` pair, which it checks is exactly one allocation freed exactly once; the three writes through out-pointers, against the bounds of the stack slots they point at; and the leak check at the end of every test, which is why a test that forgot its `free` would fail rather than pass quietly.

What the Rust tests cannot check is the half that is C's: the calling convention, the C compiler's alignment of an `int64_t`, the header, the linker. Those are what `./target/drive` is for. Two callers, two different things proved, and a boundary needs both.

## The capstone, finished

```console runnable
$ cargo fmt --check && echo 'the formatter has nothing to say'
the formatter has nothing to say
$ cargo clippy -q --offline --all-targets -- -D warnings && echo 'clippy has nothing to say'
clippy has nothing to say
$ cargo test --offline 2>&1 | grep -E 'Running|Doc-tests|^test result'
     Running unittests src/lib.rs (target/debug/deps/ring-559ef02b79bb3373)
test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running tests/capi.rs (target/debug/deps/capi-5e2068126063e161)
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running tests/unwind.rs (target/debug/deps/unwind-36e5cacb152586d0)
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.05s
   Doc-tests ring
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ grep -c -E 'unsafe \{' src/capi.rs
8
$ grep -c -E '^pub unsafe extern' src/capi.rs
6
$ wc -l Cargo.toml cbindgen.toml src/*.rs tests/*.rs examples/*.rs c/*.c include/ring.h
    9 Cargo.toml
    4 cbindgen.toml
  150 src/capi.rs
   46 src/into_iter.rs
  167 src/iter.rs
   23 src/lib.rs
  631 src/ring.rs
  102 tests/capi.rs
  104 tests/unwind.rs
   26 examples/mean.rs
   24 examples/window.rs
   30 c/drive.c
    5 c/twice.c
   11 c/zero.c
   86 include/ring.h
 1418 total
```

The formatter has nothing to say, clippy with `-D warnings` over every target has nothing to say, and the suite is 23 unit tests, 5 C-API tests, 3 unwind tests and 2 doc tests. Fourteen hundred lines over fifteen files, of which the ring itself is 631.

The two counts at the end are the honest summary of what a C boundary costs. `src/capi.rs` has eight `unsafe` blocks and six `unsafe` functions in 150 lines — against thirteen blocks in the 631 lines of `src/ring.rs`. The crate nearly doubled its unsafe blocks to add one API, and not one of those blocks is about the ring's own invariants: they are all about what the caller promised. That is the shape of unsafe code at a boundary. Inside the crate, `unsafe` is where a rule you wrote down is kept; at the edge, it is where a rule somebody else has to read is trusted.

And that is the structure, finished. One allocation made once and freed once, four invariants written down in the first lesson, a core of raw pointers that never reads a slot it has not written, a safe API with three iterators over it, a second one for a language with no types to speak of, 33 tests, a clean Miri run with four of its checkers turned on, and a C program that queues integers through all of it. Every `unsafe` block in the crate names the invariant that makes it sound. That is the whole of what this capstone was for: not that the code is clever, but that the reason it is correct is written down beside it, where the next person can check.
## Check yourself

```quiz
id: what-makes-the-handle-opaque
question: "`RingI64` holds a `Ring<i64>` in a private field and has no `repr(C)`. What does that get you in the header?"
options:
  - text: "A struct that is declared and never defined, so C can hold a `RingI64 *` and pass it back, and cannot ask for its size, allocate one, or read a field"
    correct: true
  - text: "A struct whose fields C can read but not write"
    why: "There is no such thing in a C header. A type is either defined, in which case everything about it is public, or declared, in which case only pointers to it exist."
  - text: "Nothing in the header — the handle only matters on the Rust side"
    why: "It is the first thing in the header: `typedef struct RingI64 RingI64;`. That line is the whole of what C is told about the type."
explain: "Opaque is not a keyword. It is what a C header says when it declares a struct and stops."
```

```quiz
id: the-order-of-the-two-checks
question: "`ring_i64_pop` checks `out` for null before it calls `Ring::pop`, not after. Why does the order matter?"
options:
  - text: "A call that answers false must change nothing: taking the element out first and then finding nowhere to put it loses it"
    correct: true
  - text: "It does not matter, because writing through a null pointer is undefined behaviour either way"
    why: "Neither order writes through null — both return false. What differs is whether the queue still holds the element afterwards."
  - text: "It matters only for element types with a destructor"
    why: "The element is gone from the queue whatever its type is. A destructor would make it worse, not different."
explain: "Checking every argument before the first side effect is the rule a C API lives by, because its caller has no other way to recover."
```

```quiz
id: what-a-panic-does-at-the-boundary
question: "A panic reaches the edge of an `extern \"C\"` function. What happens?"
options:
  - text: "A guard the compiler inserted turns it into an abort: a second panic saying there is a panic in a function that cannot unwind, then the process ends with `SIGABRT`"
    correct: true
  - text: "Undefined behaviour, so anything may happen"
    why: "It was undefined in older versions of Rust. It is now a defined abort, which is the whole reason the message is as specific as it is."
  - text: "The unwind carries on through the C frames, running no destructors"
    why: "That is what `extern \"C-unwind\"` is for, and only for callers prepared to have a foreign exception pass through them. Plain `extern \"C\"` stops it."
explain: "Defined and unacceptable are different things. The process ending is a defined outcome and still no answer to give a caller."
```

```quiz
id: why-the-program-still-aborted
question: "`src/capi.rs` was fixed, `cargo build` succeeded, and `./target/zero` aborted exactly as before. What was wrong?"
options:
  - text: "Nothing: the program was linked against the static library, so it holds its own copy of the old function and has to be relinked"
    correct: true
  - text: "The guard does not work, since `catch_unwind` cannot catch an assert"
    why: "`catch_unwind` catches any unwinding panic, assert or not. The relinked program proves it on the next line."
  - text: "`cargo build` does not rebuild a `staticlib` unless the manifest changes"
    why: "It rebuilt it — the `nm` count went from five symbols to seven on the same build."
explain: "A `.a` is a copy, not a link. That is the trade for a binary with no Rust artifact beside it."
```

```quiz
id: where-the-header-comes-from
question: "cbindgen is run with `--crate ring`. What does it read?"
options:
  - text: "The crate's source: it parses `src/lib.rs`, follows the modules, and collects the `no_mangle` functions and the types their signatures mention"
    correct: true
  - text: "The compiled `.so`, which is where the exported symbols are"
    why: "The symbols are in there, but not the types, the argument names or the doc comments. A header from `nm` output would be a list of names and nothing else."
  - text: "The `[lib]` section of the manifest"
    why: "That is what decides which artifacts are built. cbindgen needs the signatures, and those are in the source."
explain: "Which is why a doc comment is part of the API here: change the comment, regenerate, and the header says the new thing."
```

```quiz
id: what-the-rust-tests-add
question: "`tests/capi.rs` calls the same functions the C program calls. What does it prove that `./target/drive` does not, and what does it miss?"
options:
  - text: "It can run under Miri, which watches the allocation pair, the writes through out-pointers and the leak check — and it misses the C compiler, the real calling convention and the linker"
    correct: true
  - text: "It proves the same things, in a language that is easier to debug"
    why: "The calls are identical, but nothing in a Rust test goes through a C compiler or a linker, and nothing in a C program can be watched by an interpreter."
  - text: "It proves the header is right, since both use the same signatures"
    why: "The Rust test never reads the header. `twice.c` and the compile of `drive.c` are what check that."
explain: "Two callers, two different things proved. A boundary is the one place in a crate that needs both."
```
## Tasks

```task
id: the-other-end
title: The other end of the out-parameter
goal: |
  `~/lab/ring` holds this lesson's crate: the C boundary in `src/capi.rs`, the header, the two C programs and `tests/capi.rs`. Two bodies are missing. `ring_i64_pop` and `ring_i64_get` are the functions that answer with an out-parameter, and both are a `todo!`.

  - Write them. Each one takes a ring pointer that may be null, writes one `i64` through `out` and gives back `true`, or writes nothing and gives back `false`.
  - A call that answers `false` must leave the ring exactly as it was. `pop` takes an element out of the queue, so the order of its checks is the whole of its design.
  - `index` comes from C and may be any `usize` at all. The ring already answers that question correctly; the boundary does not need to ask it twice.
  - Every `unsafe` block gets a `SAFETY` comment, as the five around them do, and nothing outside those two bodies needs to change.
  - `cargo test` passes, `cargo +nightly miri test --test capi` passes, clippy with `-D warnings` is clean, and `c/drive.c` compiles and drains the ring.
hints:
  - "`as_mut` and `as_ref` are unsafe methods on a raw pointer that answer `Option`: `None` for null, `Some` of a reference otherwise. A `let … else` may not end its expression with a block, so the `unsafe` block goes in parentheses — the compiler says so if you forget."
  - "Check `out` for null before `Ring::pop`, not after. Afterwards the element has already left the queue, and `false` has become a lost element."
  - "`out.write(value)` stores without reading the old bytes and without dropping anything, which is what writing into C's memory needs."
  - "`Ring::get` answers `None` for every index that is not in the live region, including `usize::MAX`. Pass that answer on as `false`."
  - "`cargo +nightly miri test --test capi` is the run that sees a write through a pointer that was null, or one slot past the end."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-capi.sh
  ring_capi_todo
checks:
  - name: the five boundary tests and the rest of the suite pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn a_null_out_pointer_loses_nothing' tests/capi.rs && grep -q 'fn an_index_past_the_end_writes_nothing' tests/capi.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/capi.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/capi.test)"
      grep -c -E '^test result: ok\. (23|5|3|2) passed' /var/tmp/capi.test
    expect: |
      the tests are there
      tests pass
      4
    timeout: 300
  - name: the C program drives the ring through the boundary
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo build --offline > /var/tmp/capi.build 2>&1 && echo "the library is built" || echo "cargo build fails"
      gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc 2>&1 | head -n 3
      ./target/drive | grep -c -E '^(pop [0-9]+, [0-9] left|one place after the oldest: 20|an empty ring (pops|reads): nothing)$'
    expect: |
      the library is built
      7
    timeout: 300
  - name: miri watches the same calls, and the lint is clean
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --test capi > /var/tmp/capi.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/capi.miri)"
      grep -c -E '^test result: ok\. 5 passed' /var/tmp/capi.miri
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/capi.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/capi.clippy)"
    expect: |
      miri clean
      1
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/capi.rs"
  t = open(p).read()
  nl = chr(10)
  pop = [
      '    // SAFETY: as in `ring_i64_push`.',
      '    let Some(ring) = (unsafe { ring.as_mut() }) else {',
      '        return false;',
      '    };',
      '    if out.is_null() {',
      '        return false;',
      '    }',
      '    let Some(value) = ring.inner.pop() else {',
      '        return false;',
      '    };',
      '    // SAFETY: `out` is not null, and the caller promises room there for one aligned `i64`. A',
      '    // `write` does not read what those bytes held, so memory C has not written to is a fine',
      '    // target.',
      '    unsafe { out.write(value) };',
      '    true',
  ]
  get = [
      '    // SAFETY: as in `ring_i64_len`.',
      '    let Some(ring) = (unsafe { ring.as_ref() }) else {',
      '        return false;',
      '    };',
      '    if out.is_null() {',
      '        return false;',
      '    }',
      '    let Some(value) = ring.inner.get(index) else {',
      '        return false;',
      '    };',
      '    // SAFETY: as in `ring_i64_pop`.',
      '    unsafe { out.write(*value) };',
      '    true',
  ]
  holes = [
      ('    todo!("the oldest element, written to out")', nl.join(pop)),
      ('    todo!("the element index places after the oldest, written to out")', nl.join(get)),
  ]
  for hole, body in holes:
      assert t.count(hole) == 1
      t = t.replace(hole, body)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --test capi
  cargo clippy --all-targets -- -D warnings
  cargo build
  gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
  ./target/drive
```

```task
id: the-header-and-the-library
title: A header and a library for C
goal: |
  `~/lab/ring` holds the boundary complete — `src/capi.rs`, `tests/capi.rs`, and `c/drive.c`, `c/zero.c` and `c/twice.c` — and nothing to build it with. The manifest still makes an rlib and nothing else, there is no `cbindgen.toml`, and `include/` is empty, so no C file in there can even be compiled. Give the crate its C side.

  - Add a `[lib]` section that builds the archive a C linker reads and the shared object a program can load, and keep `lib` in the list: the tests, the examples and the doc tests all link against the rlib.
  - Write `cbindgen.toml`: C rather than C++, an include guard called `RING_H`, a line warning a reader that the file is generated, and `usize` as C's `size_t`.
  - Generate `include/ring.h` from the crate with cbindgen, build the library, then compile `c/drive.c` against the archive with `-Wall -Werror` and run it.
  - `c/twice.c` includes the header twice in one file on purpose, and has to compile. The include guard is what makes that a question nobody has to think about.
  - Nothing in `src/` needs to change.
hints:
  - "`crate-type = [\"lib\", \"staticlib\", \"cdylib\"]` in a `[lib]` section: one build, three artifacts — the rlib for Rust, the `.a` for a C linker, the `.so` for a program that loads it at run time."
  - "The four options are `language`, `include_guard`, `autogen_warning` and `usize_is_size_t`. Without the last one a count comes out as `uintptr_t`, which is the same width on this platform and not what a C programmer reads as a count."
  - "`cbindgen -q --config cbindgen.toml --crate ring --output include/ring.h` reads the source, so it needs no build first — and it has to be run again after any change to a signature or a doc comment."
  - "The system libraries the archive needs are the ones `cargo rustc -q --lib --crate-type staticlib -- --print native-static-libs` prints, and they go after the archive on the gcc command line: `-lgcc_s -lutil -lrt -lpthread -lm -ldl -lc`."
  - "`gcc -Wall -Werror -Iinclude -fsyntax-only c/twice.c` is the include-guard test, and it needs no library at all."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-capi.sh
  ring_capi_bare
checks:
  - name: one build makes the archive, and Rust can still link the crate
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo build --offline > /var/tmp/hdr.build 2>&1 && echo "the build works" || echo "cargo build fails: $(grep -m 1 -E '^error' /var/tmp/hdr.build)"
      ls target/debug/libring.a > /dev/null 2>&1 && echo "the archive is there" || echo "there is no archive"
      cargo test --offline > /var/tmp/hdr.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/hdr.test)"
      grep -c -E '^test result: ok\. (23|5|3|2) passed' /var/tmp/hdr.test
    expect: |
      the build works
      the archive is there
      tests pass
      4
    timeout: 300
  - name: the header says it in C
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q '^#ifndef RING_H' include/ring.h && echo "the guard is there" || echo "no include guard"
      grep -q '^typedef struct RingI64 RingI64;' include/ring.h && echo "the handle is opaque" || echo "the handle is not opaque"
      grep -c -E 'ring_i64_[a-z]+\(' include/ring.h
      grep -q '^size_t ring_i64_len' include/ring.h && echo "a count is a size_t" || echo "a count is not a size_t"
    expect: |
      the guard is there
      the handle is opaque
      7
      a count is a size_t
    timeout: 120
  - name: both C programs compile, and the drive runs
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo build --offline > /dev/null 2>&1
      gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc 2>&1 | head -n 3
      ./target/drive | grep -c -E '^(push [0-9]+: (in|full)|holds 4 of 4)$'
      gcc -Wall -Werror -Iinclude -fsyntax-only c/twice.c && echo "the second include was skipped" || echo "the header cannot be included twice"
    expect: |
      6
      the second include was skipped
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  t = open("Cargo.toml").read()
  lib = chr(10).join([
      "[lib]",
      'crate-type = ["lib", "staticlib", "cdylib"]',
      "",
      "[dependencies]",
  ])
  t = t.replace("[dependencies]", lib)
  open("Cargo.toml", "w").write(t)
  PY
  cat > cbindgen.toml <<'TOML'
  language = "C"
  include_guard = "RING_H"
  autogen_warning = "/* Generated by cbindgen from src/capi.rs: don't edit it by hand. */"
  usize_is_size_t = true
  TOML
  cbindgen -q --config cbindgen.toml --crate ring --output include/ring.h
  cat include/ring.h
  cargo build
  ls -l target/debug/libring.a target/debug/libring.so
  gcc -Wall -Werror -Iinclude -o target/drive c/drive.c target/debug/libring.a -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
  ./target/drive
  gcc -Wall -Werror -Iinclude -fsyntax-only c/twice.c
  cargo test
```
