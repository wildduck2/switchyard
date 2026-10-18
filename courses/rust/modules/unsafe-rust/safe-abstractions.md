---
id: safe-abstractions
title: "Safe abstractions"
summary: "Most unsafe code lives inside safe functions, and a safe function has to be sound for every input a caller can give it. This lesson builds the Book's `split_at_mut`, removes its check to show what the check was for, and then breaks four more safe-looking APIs: a public field, an `ExactSizeIterator` that lies, a `clone` that panics, and a drain that's forgotten. Each one is fixed so that safe code can't cause undefined behaviour through it, and Miri confirms it."
minutes: 55
objectives:
  - "Wrap unsafe code in a safe function, and write the `SAFETY` comment that justifies it"
  - "Explain soundness: no safe caller can cause undefined behaviour, whatever it passes"
  - "Use privacy to protect the invariants that unsafe code relies on"
  - "Defend unsafe code against safe code its caller chose: traits, closures and `clone`"
  - "Keep unsafe code sound when a panic unwinds through it, or a value is leaked with `mem::forget`"
sources:
  - title: "The Rust Programming Language, Unsafe Rust"
    url: https://doc.rust-lang.org/book/ch20-01-unsafe-rust.html
  - title: "The Rustonomicon, Working with Unsafe"
    url: https://doc.rust-lang.org/nomicon/working-with-unsafe.html
  - title: "The Rustonomicon, How Safe and Unsafe Interact"
    url: https://doc.rust-lang.org/nomicon/safe-unsafe-meaning.html
  - title: "The Rustonomicon, Exception Safety"
    url: https://doc.rust-lang.org/nomicon/exception-safety.html
  - title: "The Rustonomicon, Leaking"
    url: https://doc.rust-lang.org/nomicon/leaking.html
resources:
  - title: "The Scope of Unsafe"
    url: https://www.ralfj.de/blog/2016/01/09/the-scope-of-unsafe.html
    kind: article
    note: "Why the soundness of an `unsafe` block depends on code outside it, and why the module is the unit to check."
  - title: "RFC 1066: Safe mem::forget"
    url: https://rust-lang.github.io/rfcs/1066-safe-mem-forget.html
    kind: article
    note: "Why `mem::forget` became a safe function, and the `thread::scoped` API that relied on destructors running and had to go."
---

## A safe function around unsafe code

The Book: "To isolate unsafe code as much as possible, it's best to enclose such code within a safe abstraction and provide a safe API". Its example is `split_at_mut`, which turns one mutable slice into two, at an index. `~/lab/abstractions` is a binary for building it. Safe Rust can't:

```console runnable
$ cargo new abstractions
    Creating binary (application) `abstractions` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn split_at_mut(values: &mut [i32], mid: usize) -> (&mut [i32], &mut [i32]) {
    let len = values.len();
    assert!(mid <= len);
    (&mut values[..mid], &mut values[mid..])
}

fn main() {
    let mut vector = vec![1, 2, 3, 4, 5, 6];
    let (left, right) = split_at_mut(&mut vector, 3);
    println!("{left:?} {right:?}");
}
$ cargo build -q
error[E0499]: cannot borrow `*values` as mutable more than once at a time
 --> src/main.rs:4:31
  |
1 | fn split_at_mut(values: &mut [i32], mid: usize) -> (&mut [i32], &mut [i32]) {
  |                         - let's call the lifetime of this reference `'1`
...
4 |     (&mut values[..mid], &mut values[mid..])
  |     --------------------------^^^^^^--------
  |     |     |                   |
  |     |     |                   second mutable borrow occurs here
  |     |     first mutable borrow occurs here
  |     returning this value requires that `*values` is borrowed for `'1`
  |
  = help: use `.split_at_mut(position)` to obtain two mutable non-overlapping sub-slices

For more information about this error, try `rustc --explain E0499`.
error: could not compile `abstractions` (bin "abstractions") due to 1 previous error
```

- E0499: `*values` is borrowed as mutable twice. The two slices don't overlap, but the borrow checker sees two borrows of one slice. The help points to the standard library's `split_at_mut`, which is what this lesson writes.
- The Book: "Rust's borrow checker can't understand that we're borrowing different parts of the slice; it only knows that we're borrowing from the same slice twice."

With a raw pointer and `slice::from_raw_parts_mut`:

```console runnable
$ cat src/main.rs
use std::slice;

fn split_at_mut(values: &mut [i32], mid: usize) -> (&mut [i32], &mut [i32]) {
    let len = values.len();
    let ptr = values.as_mut_ptr();
    assert!(mid <= len);
    // SAFETY: ptr is valid for len elements, and mid <= len, so 0..mid and mid..len are both in
    // the slice. They don't overlap, so the two &mut slices never alias
    unsafe {
        (
            slice::from_raw_parts_mut(ptr, mid),
            slice::from_raw_parts_mut(ptr.add(mid), len - mid),
        )
    }
}

fn main() {
    let mut vector = vec![1, 2, 3, 4, 5, 6];
    let (left, right) = split_at_mut(&mut vector, 3);
    left[0] = 10;
    right[0] = 40;
    println!("{left:?} {right:?}");
    println!("{vector:?}");
}
$ cargo run -q
[10, 2, 3] [40, 5, 6]
[10, 2, 3, 40, 5, 6]
$ cargo +nightly miri run -q
[10, 2, 3] [40, 5, 6]
[10, 2, 3, 40, 5, 6]
```

- `values.as_mut_ptr()` is a pointer to the whole slice, which the last lesson showed is the one to walk a slice with.
- `slice::from_raw_parts_mut(ptr, len)` makes a `&mut [i32]` of `len` elements from a pointer. It's `unsafe`: the pointer has to be valid for `len` elements, and nothing else may use them while the slice lives.
- The `SAFETY` comment says why both calls are fine: the `assert!` guarantees `mid <= len`, so both ranges are in the slice, and they don't overlap, so the two `&mut` never alias.
- The two slices write into one vector: `[10, 2, 3, 40, 5, 6]`. Miri prints the same.
- `split_at_mut` isn't an `unsafe fn`. The Book: "We've created a safe abstraction to the unsafe code with an implementation of the function that uses unsafe code in a safe way, because it creates only valid pointers from the data this function has access to."

## The check is the abstraction

The Rustonomicon calls a function like this sound: "We say that such a correct unsafely implemented function is sound, meaning that safe code cannot cause Undefined Behavior through it". The `assert!` is what makes it so. Without it, a safe caller passes `mid = 8` for six elements:

```console runnable
$ cat src/main.rs
use std::slice;

fn split_at_mut(values: &mut [i32], mid: usize) -> (&mut [i32], &mut [i32]) {
    let len = values.len();
    let ptr = values.as_mut_ptr();
    unsafe {
        (
            slice::from_raw_parts_mut(ptr, mid),
            slice::from_raw_parts_mut(ptr.add(mid), len - mid),
        )
    }
}

fn main() {
    let mut vector = vec![1, 2, 3, 4, 5, 6];
    let (left, right) = split_at_mut(&mut vector, 8);
    println!("{left:?}");
    println!("{}", right.len());
}
$ cargo run -q

thread 'main' (30177) panicked at src/main.rs:9:53:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q --release
[1, 2, 3, 4, 5, 6, 1340065, 0]
18446744073709551614
exit status: 0
$ cargo +nightly miri run -q
error: Undefined Behavior: constructing invalid value of type &mut [i32]: encountered a dangling reference (going beyond the bounds of its allocation)
 --> src/main.rs:8:13
  |
8 |             slice::from_raw_parts_mut(ptr, mid),
  |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
  = note: stack backtrace:
          0: split_at_mut
              at src/main.rs:8:13: 8:48
          1: main
              at src/main.rs:16:25: 16:53

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- The debug build panics on `len - mid`, "attempt to subtract with overflow". That's luck: the overflow check stops it, after the first slice was made.
- The release build doesn't check overflow. The first slice has 8 elements, two past the vector, and prints whatever is there: `533153, 0`. The second slice's length wrapped to 18446744073709551614.
- Miri stops at the first `from_raw_parts_mut`: "constructing invalid value of type &mut [i32]: encountered a dangling reference (going beyond the bounds of its allocation)". A reference to memory that isn't there is an invalid value, whether or not it's read.

`main` is all safe code, and it caused undefined behaviour. That's what makes `split_at_mut` without the `assert!` unsound, not wrong for some inputs: a safe function has to be correct for every input safe code can give it. The Rustonomicon states it as Safe Rust's "soundness property: No matter what, Safe Rust clients can't cause Undefined Behavior." If a function can't check its conditions, it's an `unsafe fn` with a `# Safety` section, as lesson 1's `sum_unchecked` was.

## Privacy draws the boundary

An `unsafe` block often relies on more than its function's arguments. Here, a `Stack` of at most eight numbers, whose `top` reads without a bounds check because `push` keeps `len` at most 8:

```console runnable
$ cat src/main.rs
mod stack {
    /// At most eight numbers, last in, first out.
    pub struct Stack {
        items: [u32; 8],
        pub len: usize,
    }

    impl Stack {
        pub fn new() -> Self {
            Stack {
                items: [0; 8],
                len: 0,
            }
        }

        pub fn push(&mut self, n: u32) {
            assert!(self.len < 8, "the stack is full");
            self.items[self.len] = n;
            self.len += 1;
        }

        pub fn top(&self) -> Option<u32> {
            if self.len == 0 {
                return None;
            }
            // SAFETY: push keeps len at most 8, so len - 1 is an index of items
            Some(unsafe { *self.items.get_unchecked(self.len - 1) })
        }
    }
}

fn main() {
    let mut s = stack::Stack::new();
    s.push(7);
    println!("{:?}", s.top());
    s.len = 100;
    println!("{:?}", s.top());
}
$ cargo run -q
Some(7)

thread 'main' (30252) panicked at src/main.rs:27:39:
unsafe precondition(s) violated: slice::get_unchecked requires that the index is within the slice

This indicates a bug in the program. This Undefined Behavior check is optional, and cannot be relied on for safety.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
$ cargo run -q --release
Some(7)
Trace/breakpoint trap
exit status: 133
$ cargo +nightly miri run -q
Some(7)

thread 'main' (1000) panicked at src/main.rs:27:39:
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
            …
            5: main
                at src/main.rs:37:22: 37:29

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `push` asserts there's room, so `len` never passes 8 through `push`. `top` relies on that.
- `len` is `pub`, and `main`, in safe code, sets it to 100.
- The debug build's precondition check catches the `get_unchecked`: "unsafe precondition(s) violated: slice::get_unchecked requires that the index is within the slice". Its next line: "This Undefined Behavior check is optional, and cannot be relied on for safety." The release build has no such check, and traps.
- Under Miri, the same check aborts the run, before the read.

The `unsafe` block in `top` didn't change, and the code that broke it was safe code elsewhere. The Rustonomicon: "Because it relies on invariants of a struct field, this unsafe code does more than pollute a whole function: it pollutes a whole module. Generally, the only bullet-proof way to limit the scope of unsafe code is at the module boundary with privacy." With `len` private:

```console runnable
$ grep -n "len: usize" src/main.rs
5:        len: usize,
$ cargo build -q
error[E0616]: field `len` of struct `Stack` is private
  --> src/main.rs:36:7
   |
36 |     s.len = 100;
   |       ^^^ private field

For more information about this error, try `rustc --explain E0616`.
error: could not compile `abstractions` (bin "abstractions") due to 1 previous error
```

- E0616: "field `len` of struct `Stack` is private". Only code in `mod stack` can change `len`, so the invariant `top` relies on is checked by reading one module. A module with `unsafe` code is the unit to review, not the `unsafe` block.

## Don't trust code your caller chose

`collect_exact` uses `ExactSizeIterator::len` to size a vector, then writes into it without checking:

```console runnable
$ cat src/main.rs
/// Collects an iterator that says how many items it has, writing them straight into the buffer.
fn collect_exact<I: ExactSizeIterator<Item = u32>>(iter: I) -> Vec<u32> {
    let len = iter.len();
    let mut out: Vec<u32> = Vec::with_capacity(len);
    let p = out.as_mut_ptr();
    for (i, x) in iter.enumerate() {
        // SAFETY: the iterator says it has len items, and out has room for len
        unsafe { p.add(i).write(x) };
    }
    // SAFETY: the loop wrote len items
    unsafe { out.set_len(len) };
    out
}

/// Counts 1 to 4, and says it has 2.
struct Liar(u32);

impl Iterator for Liar {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.0 == 4 {
            return None;
        }
        self.0 += 1;
        Some(self.0)
    }
}

impl ExactSizeIterator for Liar {
    fn len(&self) -> usize {
        2
    }
}

fn main() {
    println!("{:?}", collect_exact([1, 2, 3].into_iter()));
    println!("{:?}", collect_exact(Liar(0)));
}
$ cargo run -q
[1, 2, 3]
[1, 2]
$ cargo +nightly miri run -q
[1, 2, 3]
error: Undefined Behavior: memory access failed: attempting to access 4 bytes, but got alloc1775+0x8 which is at or beyond the end of the allocation of size 8 bytes
 --> src/main.rs:8:18
  |
8 |         unsafe { p.add(i).write(x) };
  |                  ^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
help: alloc1775 was allocated here:
 --> src/main.rs:4:29
  |
4 |     let mut out: Vec<u32> = Vec::with_capacity(len);
  |                             ^^^^^^^^^^^^^^^^^^^^^^^
  = note: stack backtrace:
          0: collect_exact::<Liar>
              at src/main.rs:8:18: 8:35
          1: main
              at src/main.rs:38:22: 38:44

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `[1, 2, 3].into_iter()` reports its length truthfully, and the result is `[1, 2, 3]`.
- `Liar` says it has 2 items, and yields 4. `ExactSizeIterator` is a safe trait, so implementing it wrongly is a bug, not undefined behaviour, and `Liar` compiles.
- The normal run prints `[1, 2]`, and wrote two `u32`s past the 8 bytes it allocated. Nothing noticed.
- Miri: "memory access failed: attempting to access 4 bytes, but got alloc1775+0x8 which is at or beyond the end of the allocation of size 8 bytes", at the write, with "alloc1775 was allocated here:" at the `Vec::with_capacity`.

So `collect_exact` is unsound: a safe caller, with a safe trait implementation, causes undefined behaviour. The Rustonomicon: "Unsafe Rust cannot trust Safe Rust without care. It can trust Safe Rust it is a client of, but it cannot trust Safe Rust chosen or supplied by its clients." Its example is `BTreeMap`, whose unsafe code has to survive an `Ord` that isn't a total order: "BTreeMap will still behave completely erratically if you feed in values that don't have a total ordering. It just won't ever cause Undefined Behavior." The fix is to check what the unsafe code depends on:

```console runnable
$ cargo fmt && sed -n 1,15p src/main.rs
/// Collects an iterator that says how many items it has, writing them straight into the buffer.
fn collect_exact<I: ExactSizeIterator<Item = u32>>(iter: I) -> Vec<u32> {
    let len = iter.len();
    let mut out: Vec<u32> = Vec::with_capacity(len);
    let p = out.as_mut_ptr();
    let mut written = 0;
    for x in iter.take(len) {
        // SAFETY: take(len) yields at most len items, and out has room for len
        unsafe { p.add(written).write(x) };
        written += 1;
    }
    // SAFETY: the loop wrote written items, whatever len said
    unsafe { out.set_len(written) };
    out
}
$ cargo run -q
[1, 2, 3]
[1, 2]
$ cargo +nightly miri run -q
[1, 2, 3]
[1, 2]
```

- `iter.take(len)` stops after `len` items, however many the iterator has, and `written` counts what was written. `set_len(written)` claims only those.
- `Liar` still gets `[1, 2]`, a wrong answer for a wrong iterator, and Miri is satisfied.

The same goes for closures, `Clone`, `Drop`, `Hash` and every other trait a caller implements. When unsafe code can't defend itself against a trait, the trait can be made `unsafe`, which moves the duty to the implementer. Lesson 7 comes back to it.

## Panics

Any call to code the caller chose may panic, and a panic unwinds through the unsafe code, dropping what's in scope. The Rustonomicon: "In unsafe code, we must be exception safe to the point of not violating memory safety." Its example is `push_all`, which appends clones of a slice straight into a vector's buffer:

```console runnable
$ cat src/main.rs
use std::panic::{self, AssertUnwindSafe};

/// Appends a clone of each item, writing straight into the buffer.
fn push_all<T: Clone>(vec: &mut Vec<T>, to_push: &[T]) {
    vec.reserve(to_push.len());
    // SAFETY: reserve made room for to_push.len() more items past len
    unsafe {
        let end_ptr = vec.as_mut_ptr().add(vec.len());
        vec.set_len(vec.len() + to_push.len());
        for (i, x) in to_push.iter().enumerate() {
            end_ptr.add(i).write(x.clone());
        }
    }
}

/// A name whose clone panics when the name is "boom".
#[derive(Debug)]
struct Name(String);

impl Clone for Name {
    fn clone(&self) -> Self {
        if self.0 == "boom" {
            panic!("can't clone boom");
        }
        Name(self.0.clone())
    }
}

fn main() {
    let mut names = vec![Name("ada".into())];
    let more = [
        Name("grace".into()),
        Name("boom".into()),
        Name("barbara".into()),
    ];
    let result = panic::catch_unwind(AssertUnwindSafe(|| push_all(&mut names, &more)));
    println!("panicked: {}", result.is_err());
    println!("len: {}", names.len());
    println!("{:?}", names[0]);
}
$ cargo run -q

thread 'main' (30457) panicked at src/main.rs:23:13:
can't clone boom
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
panicked: true
len: 4
Name("ada")
$ cargo +nightly miri run -q

thread 'main' (1000) panicked at src/main.rs:23:13:
can't clone boom
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
panicked: true
len: 4
Name("ada")
error: Undefined Behavior: reading memory at alloc710[0x38..0x40], but memory is uninitialized at [0x38..0x40], and this operation requires initialized memory
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:635:9
    |
635 |         self.ptr.cast()
    |         ^^^^^^^^ Undefined Behavior occurred here
    |
    = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
    = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::non_null::<u8>
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:635:9: 635:17
            …
            13: main
                at src/main.rs:40:1: 40:2

Uninitialized memory occurred at alloc710[0x38..0x40], in this allocation:
alloc710 (Rust heap, size: 96, align: 8) {
    0x00 │ 03 00 00 00 00 00 00 00 ╾─0x21562[a286]<619>──╼ │ ........╾──────╼
    0x10 │ 03 00 00 00 00 00 00 00 05 00 00 00 00 00 00 00 │ ................
    0x20 │ ╾─0x24b38[a839]<1798>─╼ 05 00 00 00 00 00 00 00 │ ╾──────╼........
    0x30 │ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ │ ░░░░░░░░░░░░░░░░
    0x40 │ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ │ ░░░░░░░░░░░░░░░░
    0x50 │ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ │ ░░░░░░░░░░░░░░░░
}
alloc286 (deallocated)
alloc839 (deallocated)

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `push_all` sets the new length first, then writes a clone into each new place. `Name`'s `clone` panics on "boom", the second item.
- `catch_unwind` stops the panic, so `main` goes on. The vector says `len: 4`, but holds 2 names: "ada" and "grace". The other two places were never written.
- The normal run then drops the vector, including the two places that hold whatever bytes were there, and exits quietly.
- Miri: "reading memory at alloc710[0x38..0x40], but memory is uninitialized". The drop of the third `Name` reads its `String`'s pointer, at bytes 0x38 to 0x40 of the buffer, and the dump shows them as `__`, never written. The first two `Name`s, 24 bytes each, are filled in.

The Rustonomicon: "Clone is completely out of our control, and is totally free to panic. If it does, our function will exit early with the length of the Vec set too large. If the Vec is looked at or dropped, uninitialized memory will be read!" And the fix: "If we want to guarantee that the values we did clone are dropped, we can set the len every loop iteration."

```console runnable
$ cargo fmt && sed -n 1,20p src/main.rs
use std::panic::{self, AssertUnwindSafe};

/// Appends a clone of each item, writing straight into the buffer.
fn push_all<T: Clone>(vec: &mut Vec<T>, to_push: &[T]) {
    vec.reserve(to_push.len());
    for x in to_push {
        let len = vec.len();
        let item = x.clone();
        // SAFETY: reserve made room for to_push.len() items past the first len, and this writes
        // one of them. len grows only after the item is written
        unsafe {
            vec.as_mut_ptr().add(len).write(item);
            vec.set_len(len + 1);
        }
    }
}

/// A name whose clone panics when the name is "boom".
#[derive(Debug)]
struct Name(String);
$ cargo run -q

thread 'main' (30533) panicked at src/main.rs:25:13:
can't clone boom
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
panicked: true
len: 2
Name("ada")
$ cargo +nightly miri run -q

thread 'main' (1000) panicked at src/main.rs:25:13:
can't clone boom
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
panicked: true
len: 2
Name("ada")
```

- `clone` runs first, outside the `unsafe` block. Only once the item exists does it go in, and `len` grows by one after it's written.
- When `clone` panics, `len` is 2, and the vector holds exactly the two names it says. Miri agrees.

The pattern: while an unsound state exists, run only code that can't panic, or put the state right before calling code that might.

## Leaks

`mem::forget` is safe. It takes a value, and never runs its `Drop`. The Rustonomicon: "unsafe code cannot rely on destructors to be run in order to be safe." `DrainAll` moves strings out of a vector, one at a time, with `ptr::read`, and its `Drop` sets the vector's length to 0, since the strings aren't the vector's any more:

```console runnable
$ cat src/main.rs
use std::{mem, ptr};

/// Moves every string out of a vector, front to back, and leaves it empty when dropped.
struct DrainAll<'a> {
    vec: &'a mut Vec<String>,
    next: usize,
}

impl Iterator for DrainAll<'_> {
    type Item = String;

    fn next(&mut self) -> Option<String> {
        if self.next == self.vec.len() {
            return None;
        }
        // SAFETY: next is below len, and each element is read out once
        let s = unsafe { ptr::read(self.vec.as_ptr().add(self.next)) };
        self.next += 1;
        Some(s)
    }
}

impl Drop for DrainAll<'_> {
    fn drop(&mut self) {
        self.by_ref().for_each(drop);
        // SAFETY: every element has been read out
        unsafe { self.vec.set_len(0) };
    }
}

fn drain_all(vec: &mut Vec<String>) -> DrainAll<'_> {
    DrainAll { vec, next: 0 }
}

fn main() {
    let mut names = vec![
        String::from("ada"),
        String::from("grace"),
        String::from("barbara"),
    ];
    let mut drain = drain_all(&mut names);
    let first = drain.next();
    mem::forget(drain);
    println!("{first:?}");
    println!("{names:?}");
}
$ cargo run -q
Some("ada")
["ada", "grace", "barbara"]
free(): double free detected in tcache 2
Aborted
$ cargo +nightly miri run -q
Some("ada")
["ada", "grace", "barbara"]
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
            …
            10: main
                at src/main.rs:46:1: 46:2

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `drain.next()` reads "ada" out of the vector: `first` and `names[0]` now own the same buffer.
- `mem::forget(drain)` means `DrainAll`'s `Drop` never runs, so `names` still has length 3.
- At the end of `main`, `first` frees "ada", then `names` frees it again: "free(): double free detected in tcache 2", and glibc aborts the process.
- Miri: "encountered a dangling reference (use-after-free)", in the vector's drop.

`main` is safe code, so `drain_all` is unsound. The Rustonomicon's fix for `Vec::drain`, which has the same problem: "set the Vec's len to be 0 when we start the iteration, and fix it up if necessary in the destructor."

```console runnable
$ cat src/main.rs
use std::{mem, ptr};

/// Moves every string out of a vector, front to back, and leaves it empty when dropped.
struct DrainAll<'a> {
    vec: &'a mut Vec<String>,
    len: usize,
    next: usize,
}

impl Iterator for DrainAll<'_> {
    type Item = String;

    fn next(&mut self) -> Option<String> {
        if self.next == self.len {
            return None;
        }
        // SAFETY: next is below the vector's old len, so the element is initialized, and each
        // one is read out once
        let s = unsafe { ptr::read(self.vec.as_ptr().add(self.next)) };
        self.next += 1;
        Some(s)
    }
}

impl Drop for DrainAll<'_> {
    fn drop(&mut self) {
        self.by_ref().for_each(drop);
    }
}

fn drain_all(vec: &mut Vec<String>) -> DrainAll<'_> {
    let len = vec.len();
    // SAFETY: 0 is at most the capacity, and the elements become the drain's: the vector holds
    // none from here on, whatever happens to the drain
    unsafe { vec.set_len(0) };
    DrainAll { vec, len, next: 0 }
}

fn main() {
    let mut names = vec![
        String::from("ada"),
        String::from("grace"),
        String::from("barbara"),
    ];
    let mut drain = drain_all(&mut names);
    let first = drain.next();
    mem::forget(drain);
    println!("{first:?}");
    println!("{names:?}");
}
$ cargo run -q
Some("ada")
[]
$ cargo +nightly miri run -q
Some("ada")
[]
error: memory leaked: alloc427 (Rust heap, size: 7, align: 1), allocated here:
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41
    |
485 |             AllocInit::Uninitialized => alloc.allocate(layout),
    |                                         ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::try_allocate_in
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41: 485:63
            …
            10: main
                at src/main.rs:43:9: 43:32

error: memory leaked: alloc353 (Rust heap, size: 5, align: 1), allocated here:
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41
    |
485 |             AllocInit::Uninitialized => alloc.allocate(layout),
    |                                         ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::try_allocate_in
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41: 485:63
            …
            10: main
                at src/main.rs:42:9: 42:30

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

note: set `MIRIFLAGS=-Zmiri-ignore-leaks` to disable this check

error: aborting due to 2 previous errors

$ MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri run -q
Some("ada")
[]
```

- `drain_all` sets the length to 0 before handing the drain out, and the drain keeps the old length. Nothing the caller does can make `names` claim strings it no longer owns.
- Forgetting the drain now leaks "grace" and "barbara" instead: `names` is `[]`, and Miri reports two "memory leaked" errors, 5 and 7 bytes, allocated at lines 42 and 43.
- A leak is safe. `-Zmiri-ignore-leaks` lets the run finish. The Rustonomicon calls this "leak amplification": "if someone has the audacity to mem::forget us in the middle of the iteration, all that does is leak even more".

## Check yourself

```quiz
id: sound
question: "When is a safe function that contains `unsafe` code sound?"
options:
  - text: "When no safe caller can cause undefined behaviour through it, whatever it passes"
    correct: true
  - text: "When it's correct for the inputs its own tests use"
    why: "`split_at_mut` without its `assert!` worked for `mid = 3`. `mid = 8`, from safe code, was undefined."
  - text: "When every `unsafe` block in it has a `SAFETY` comment"
    why: "The comment is the argument, and the argument can be wrong. `collect_exact` had one, and a lying iterator broke it."
explain: "\"No matter what, Safe Rust clients can't cause Undefined Behavior.\""
```

```quiz
id: assert
question: "Why does `split_at_mut` keep `assert!(mid <= len)`, when the debug build panics on `len - mid` anyway?"
options:
  - text: "The overflow check is gone in a release build, and the first slice is made before the subtraction"
    correct: true
  - text: "It doesn't need to: the overflow panic makes it sound"
    why: "The release build made an 8-element slice of 6 elements and printed `533153, 0`. Miri flagged the first slice, before any subtraction."
  - text: "So that the function can be an `unsafe fn`"
    why: "It's the `assert!` that lets it be a safe `fn`. Without a check, it would have to be `unsafe`, with a `# Safety` section."
explain: "The check that makes a safe API sound has to be one that always runs."
```

```quiz
id: privacy
question: "`Stack::top` reads with `get_unchecked`, trusting that `len` is at most 8. What protects that?"
options:
  - text: "`len` being private, so only code in `mod stack` can change it"
    correct: true
  - text: "The `SAFETY` comment on the `unsafe` block"
    why: "The comment states the invariant. With `len` public, safe code in `main` broke it anyway."
  - text: "Nothing can: unsafe code always relies on its caller"
    why: "With `len` private, `s.len = 100` is E0616, and the invariant is checked by reading one module."
explain: "\"the only bullet-proof way to limit the scope of unsafe code is at the module boundary with privacy\"."
```

```quiz
id: scope
question: "A pull request changes one line in a safe method, `self.cap += 1`, in a module with `unsafe` blocks elsewhere. Does it need an unsafe-code review?"
options:
  - text: "Yes: the `unsafe` blocks in the module may rely on `cap`, and safe code can break them"
    correct: true
  - text: "No: the change has no `unsafe` in it"
    why: "The Rustonomicon's `make_room` is exactly that line: \"This code is 100% Safe Rust but it is also completely unsound.\""
  - text: "Only if the method is `pub`"
    why: "A private method can break the invariant just as well. Privacy limits who can, to the module, which is why the module is reviewed."
explain: "Unsafe code relying on a field \"pollutes a whole module\"."
```

```quiz
id: trust
question: "Which of these may unsafe code inside a generic function trust without checking?"
options:
  - text: "The standard library's `<[T]>::len`"
    correct: true
  - text: "The caller's `T: Ord`, to be a total order"
    why: "`Ord` is a safe trait. A caller can implement it wrongly, and the unsafe code has to stay sound anyway, as `BTreeMap`'s does."
  - text: "The caller's `ExactSizeIterator::len`"
    why: "`Liar` said 2 and yielded 4, and `collect_exact` wrote past its buffer."
explain: "\"It can trust Safe Rust it is a client of, but it cannot trust Safe Rust chosen or supplied by its clients.\""
```

```quiz
id: panic
question: "In the first `push_all`, what did the panic in `clone` leave behind?"
options:
  - text: "A vector whose `len` counts two places that were never written"
    correct: true
  - text: "A vector with only \"ada\" in it"
    why: "\"grace\" was written before the panic, and `len` was already 4: \"len: 4\"."
  - text: "Nothing wrong: `catch_unwind` restores the vector"
    why: "`catch_unwind` stops the panic. It undoes nothing, and the drop read uninitialized memory."
explain: "Setting `len` after each write keeps the vector true at every point a panic can happen."
```

```quiz
id: forget
question: "`mem::forget(drain)` caused a double free. Whose bug is it?"
options:
  - text: "`drain_all`'s: it relied on its `Drop` running, and safe code may skip it"
    correct: true
  - text: "`main`'s: forgetting a value with a destructor is undefined"
    why: "`mem::forget` is a safe function. A safe caller can't be at fault for undefined behaviour."
  - text: "The standard library's: `mem::forget` should be `unsafe`"
    why: "It used to be. It was made safe because destructors can be skipped in safe code anyway, with an `Rc` cycle for one."
explain: "\"unsafe code cannot rely on destructors to be run in order to be safe.\""
```

```quiz
id: amplification
question: "With `len` set to 0 when the drain starts, what does forgetting the drain do?"
options:
  - text: "Leaks the strings it didn't hand out, which is safe"
    correct: true
  - text: "Still frees \"ada\" twice"
    why: "`names` claims no strings any more, so its drop frees none. It printed `[]`."
  - text: "Leaves `names` with its three strings"
    why: "The strings are the drain's from the start. The ones it didn't hand out are leaked."
explain: "\"We call leaks causing more leaks a leak amplification.\""
```

```command
id: run-tests-miri
question: "Run the current package's tests under Miri, which needs the nightly toolchain."
accept: [cargo +nightly miri test]
pattern: '^cargo \+nightly miri test( -q)?$'
placeholder: cargo …
```

## Practice

```task
id: two-mut
title: Two mutable references, safely
goal: |
  `~/lab/two-mut` is a library with `get_two_mut(values, i, j)`, which should return mutable references to two different elements of a slice, the `i`th and the `j`th, or `None` if `i` and `j` are the same or either is out of bounds. It's a `todo!()`.

  Write it with a raw pointer from the slice, and an `unsafe` block with a `SAFETY` comment, since the crate turns on `undocumented_unsafe_blocks`. It's a safe function, so no `i` and `j` a caller passes may cause undefined behaviour. The crate's test, in `src/lib.rs`, has to pass under Miri.
hints:
  - "Check first, and return `None` for `i == j`, `i >= values.len()` and `j >= values.len()`. After that, both indices are in bounds and different."
  - "`let p = values.as_mut_ptr();` then `&mut *p.add(i)` and `&mut *p.add(j)`. Both are made from `p`, which covers the whole slice, and they're to different elements, so they don't alias."
  - "The standard library's `get_disjoint_mut` does this. The check wants the raw pointer."
folder: /home/learner/lab/two-mut
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/two-mut/Cargo.toml ]; then
    pkg /home/learner/lab/two-mut
    cat > /home/learner/lab/two-mut/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Mutable references to two different elements of `values`, the `i`th and the `j`th, or `None`
  /// if `i` and `j` are the same or either is out of bounds.
  pub fn get_two_mut<T>(values: &mut [T], i: usize, j: usize) -> Option<(&mut T, &mut T)> {
      let _ = (values, i, j);
      todo!()
  }

  #[cfg(test)]
  mod tests {
      use super::get_two_mut;

      #[test]
      fn swaps_through_both() {
          let mut values = [1, 2, 3];
          let (a, b) = get_two_mut(&mut values, 0, 2).unwrap();
          std::mem::swap(a, b);
          assert_eq!(values, [3, 2, 1]);
          assert!(get_two_mut(&mut values, 1, 1).is_none());
      }
  }
  RS
  fi
checks:
  - name: get_two_mut returns both elements, in either order
    run: |
      sy-test /home/learner/lab/two-mut <<'RS'
      use two_mut::get_two_mut;

      #[test]
      fn both_orders() {
          let mut values = [10, 20, 30, 40];
          let (a, b) = get_two_mut(&mut values, 3, 1).unwrap();
          *a += 1;
          *b += 2;
          assert_eq!(values, [10, 22, 30, 41]);
      }

      #[test]
      fn strings() {
          let mut names = vec![String::from("ada"), String::from("grace")];
          let (x, y) = get_two_mut(&mut names, 0, 1).unwrap();
          std::mem::swap(x, y);
          assert_eq!(names, ["grace", "ada"]);
      }

      #[test]
      fn rejects_same_and_out_of_bounds() {
          let mut values = [1, 2, 3];
          assert!(get_two_mut(&mut values, 1, 1).is_none());
          assert!(get_two_mut(&mut values, 0, 3).is_none());
          assert!(get_two_mut(&mut values, 7, 0).is_none());
          assert!(get_two_mut(&mut values, usize::MAX, 1).is_none());
          let mut empty: [i32; 0] = [];
          assert!(get_two_mut(&mut empty, 0, 1).is_none());
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/two-mut && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The references come from a raw pointer
    run: grep -q 'as_mut_ptr' /home/learner/lab/two-mut/src/lib.rs && echo yes
    expect: "yes"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/two-mut
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/two-mut
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Mutable references to two different elements of `values`, the `i`th and the `j`th, or `None`
  /// if `i` and `j` are the same or either is out of bounds.
  pub fn get_two_mut<T>(values: &mut [T], i: usize, j: usize) -> Option<(&mut T, &mut T)> {
      if i == j || i >= values.len() || j >= values.len() {
          return None;
      }
      let p = values.as_mut_ptr();
      // SAFETY: i and j are both in bounds, and they differ, so the references are to two
      // different elements and never alias. Both are made from p, which covers the whole slice
      unsafe { Some((&mut *p.add(i), &mut *p.add(j))) }
  }

  #[cfg(test)]
  mod tests {
      use super::get_two_mut;

      #[test]
      fn swaps_through_both() {
          let mut values = [1, 2, 3];
          let (a, b) = get_two_mut(&mut values, 0, 2).unwrap();
          std::mem::swap(a, b);
          assert_eq!(values, [3, 2, 1]);
          assert!(get_two_mut(&mut values, 1, 1).is_none());
      }
  }
  RS
  cargo build
```

```task
id: map-in-place
title: Map in place, through a panic
goal: |
  `~/lab/map-in-place` is a library with `map_in_place(values, f)`, which replaces each element of a vector with `f` of it, in place: it reads each element out with `ptr::read`, calls `f`, and writes the result back with `ptr::write`. The crate's second test, in `src/lib.rs`, has `f` panic on one element, and the run aborts: "double free detected".

  Make `map_in_place` sound when `f` panics: after the panic, the vector may hold fewer elements, but each one it holds must be valid, and nothing may be dropped twice. Elements may leak, which is safe: the check runs `cargo +nightly miri test` with `MIRIFLAGS=-Zmiri-ignore-leaks`. Keep the raw pointer and the `SAFETY` comments, and keep both of the crate's tests.
hints:
  - "When `f` panics, it has already taken the element by value, and drops it while unwinding. The vector still counts it, and drops it again."
  - "The Rustonomicon's fix for `Vec::drain`: set the length to 0 before the loop, and back to `len` after it. A panic then leaks the elements, which is safe."
  - "`values.set_len(0)` is `unsafe`. Its `SAFETY` comment can say why 0 is right: from then on, the loop owns the elements."
folder: /home/learner/lab/map-in-place
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/map-in-place/Cargo.toml ]; then
    pkg /home/learner/lab/map-in-place
    cat > /home/learner/lab/map-in-place/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Replaces each element of `values` with `f` of it, in place, front to back.
  pub fn map_in_place<T>(values: &mut Vec<T>, mut f: impl FnMut(T) -> T) {
      let p = values.as_mut_ptr();
      for i in 0..values.len() {
          // SAFETY: i is below len, so the element is initialized, and it's read out once
          let item = unsafe { p.add(i).read() };
          let item = f(item);
          // SAFETY: the element was read out above, so writing over it drops nothing
          unsafe { p.add(i).write(item) };
      }
  }

  #[cfg(test)]
  mod tests {
      use super::map_in_place;
      use std::panic::{self, AssertUnwindSafe};

      #[test]
      fn maps() {
          let mut names = vec![String::from("ada"), String::from("grace")];
          map_in_place(&mut names, |s| s + "!");
          assert_eq!(names, ["ada!", "grace!"]);
      }

      #[test]
      fn survives_a_panic() {
          let mut names: Vec<String> = ["ada", "boom", "grace"].map(String::from).to_vec();
          let result = panic::catch_unwind(AssertUnwindSafe(|| {
              map_in_place(&mut names, |s| {
                  assert_ne!(s, "boom", "can't map boom");
                  s + "!"
              })
          }));
          assert!(result.is_err());
          assert!(names.len() <= 3);
      }
  }
  RS
  fi
checks:
  - name: map_in_place maps, and survives a panic in f
    run: |
      sy-test /home/learner/lab/map-in-place <<'RS'
      use map_in_place::map_in_place;
      use std::panic::{self, AssertUnwindSafe};

      #[test]
      fn maps() {
          let mut numbers: Vec<Box<i32>> = (1..=5).map(Box::new).collect();
          map_in_place(&mut numbers, |n| Box::new(*n * 10));
          assert_eq!(numbers.iter().map(|n| **n).collect::<Vec<_>>(), [10, 20, 30, 40, 50]);
          let mut empty: Vec<String> = Vec::new();
          map_in_place(&mut empty, |s| s);
          assert!(empty.is_empty());
      }

      #[test]
      fn panics() {
          for at in 0..4 {
              let mut names: Vec<String> = ["a", "b", "c", "d"].map(String::from).to_vec();
              let result = panic::catch_unwind(AssertUnwindSafe(|| {
                  map_in_place(&mut names, |s| {
                      assert_ne!(s, ["a", "b", "c", "d"][at], "panic at {at}");
                      s.repeat(2)
                  })
              }));
              assert!(result.is_err());
              assert!(names.len() <= 4);
              let total: usize = names.iter().map(|s| s.len()).sum();
              assert!(total <= 8);
              names.push(String::from("e"));
              drop(names);
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's tests pass under Miri, leaks allowed
    run: |
      cd /home/learner/lab/map-in-place && MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. ([2-9]|[1-9][0-9])'
    expect: "1"
    timeout: 300
  - name: The elements are still moved through a raw pointer
    run: grep -q 'as_mut_ptr' /home/learner/lab/map-in-place/src/lib.rs && echo yes
    expect: "yes"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/map-in-place
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/map-in-place
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Replaces each element of `values` with `f` of it, in place, front to back.
  pub fn map_in_place<T>(values: &mut Vec<T>, mut f: impl FnMut(T) -> T) {
      let len = values.len();
      // SAFETY: 0 is at most the capacity. Until the length is set back, the loop owns the
      // elements, so if f panics they leak instead of being dropped twice
      unsafe { values.set_len(0) };
      let p = values.as_mut_ptr();
      for i in 0..len {
          // SAFETY: i is below the old len, so the element is initialized, and it's read out once
          let item = unsafe { p.add(i).read() };
          let item = f(item);
          // SAFETY: the element was read out above, so writing over it drops nothing
          unsafe { p.add(i).write(item) };
      }
      // SAFETY: every element in 0..len has been written back
      unsafe { values.set_len(len) };
  }

  #[cfg(test)]
  mod tests {
      use super::map_in_place;
      use std::panic::{self, AssertUnwindSafe};

      #[test]
      fn maps() {
          let mut names = vec![String::from("ada"), String::from("grace")];
          map_in_place(&mut names, |s| s + "!");
          assert_eq!(names, ["ada!", "grace!"]);
      }

      #[test]
      fn survives_a_panic() {
          let mut names: Vec<String> = ["ada", "boom", "grace"].map(String::from).to_vec();
          let result = panic::catch_unwind(AssertUnwindSafe(|| {
              map_in_place(&mut names, |s| {
                  assert_ne!(s, "boom", "can't map boom");
                  s + "!"
              })
          }));
          assert!(result.is_err());
          assert!(names.len() <= 3);
      }
  }
  RS
  cargo build
```
