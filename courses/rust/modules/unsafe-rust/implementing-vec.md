---
id: implementing-vec
title: "Implementing Vec"
summary: "The Rustonomicon ends by writing `Vec` from scratch, and this lesson follows it: a pointer, a capacity and a length; memory from the global allocator; `ptr::write` and `ptr::read` for pushing and popping; a `Drop` that frees only what was allocated; slices through `Deref`; `ptr::copy` for insert and remove; and an `IntoIter` that takes the buffer over. Three bugs on the way, each one line, show what Miri catches that a normal run doesn't."
minutes: 50
objectives:
  - "Lay out a `Vec` with `NonNull`, and say why a `*mut T` would make it invariant"
  - "Allocate, grow and free a buffer with `Layout::array`, `alloc`, `realloc` and `dealloc`, and leave an empty `Vec` unallocated"
  - "Move values in and out of uninitialized slots with `ptr::write`, `ptr::read` and `ptr::copy`"
  - "Give the `Vec` every slice method with `Deref`, and an owning iterator with `ManuallyDrop`"
  - "Test the `Vec` under Miri, and read what Miri says when one line of it is wrong"
sources:
  - title: "The Rustonomicon, Example: Implementing Vec"
    url: https://doc.rust-lang.org/nomicon/vec/vec.html
  - title: "The Rustonomicon, Layout"
    url: https://doc.rust-lang.org/nomicon/vec/vec-layout.html
  - title: "The Rustonomicon, Allocating Memory"
    url: https://doc.rust-lang.org/nomicon/vec/vec-alloc.html
  - title: "The Rustonomicon, Push and Pop"
    url: https://doc.rust-lang.org/nomicon/vec/vec-push-pop.html
  - title: "The Rustonomicon, Deallocating"
    url: https://doc.rust-lang.org/nomicon/vec/vec-dealloc.html
  - title: "The Rustonomicon, Deref"
    url: https://doc.rust-lang.org/nomicon/vec/vec-deref.html
  - title: "The Rustonomicon, Insert and Remove"
    url: https://doc.rust-lang.org/nomicon/vec/vec-insert-remove.html
  - title: "The Rustonomicon, IntoIter"
    url: https://doc.rust-lang.org/nomicon/vec/vec-into-iter.html
  - title: "The Rustonomicon, Handling Zero-Sized Types"
    url: https://doc.rust-lang.org/nomicon/vec/vec-zsts.html
  - title: "std::alloc::Layout"
    url: https://doc.rust-lang.org/std/alloc/struct.Layout.html
resources:
  - title: "The Rustonomicon, RawVec"
    url: https://doc.rust-lang.org/nomicon/vec/vec-raw.html
    kind: guide
    note: "The buffer and its growing and freeing, moved into a type of their own, which `Vec` and `IntoIter` then share."
  - title: "The Rustonomicon, Drain"
    url: https://doc.rust-lang.org/nomicon/vec/vec-drain.html
    kind: guide
    note: "An iterator that borrows the `Vec` and empties it, and why it has to be safe even when it's leaked."
  - title: "The Rustonomicon, The Final Code"
    url: https://doc.rust-lang.org/nomicon/vec/vec-final.html
    kind: guide
    note: "The whole `Vec`, with zero-sized types, `RawVec`, `IntoIter` and `Drain`, in one file."
---

## Three parts

The Rustonomicon's last chapter writes `Vec` from scratch: "To bring everything together, we’re going to write std::Vec from scratch. We will limit ourselves to stable Rust." This lesson follows it, step by step, in `~/lab/myvec`, a package with a library, `src/lib.rs`, that defines `MyVec<T>`, and a binary, `src/main.rs`, that uses it.

"A Vec has three parts: a pointer to the allocation, the size of the allocation, and the number of elements that have been initialized." The obvious pointer is a `*mut T`, and the Nomicon warns: "Unfortunately, it would be too strict. The compiler will give us too strict variance. So a &Vec<&'static str> couldn’t be used where a &Vec<&'a str> was expected." Two versions of the three parts, one with each pointer:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::ptr::NonNull;

/// A Vec's three parts, with a raw pointer to the buffer.
struct RawParts<T> {
    ptr: *mut T,
    cap: usize,
    len: usize,
}

/// The same three parts, with a NonNull.
struct NonNullParts<T> {
    ptr: NonNull<T>,
    cap: usize,
    len: usize,
}

/// Parts holding `&'static str`s, used where parts holding shorter-lived `&str`s are wanted.
fn shorten<'a>(v: &'a NonNullParts<&'static str>) -> &'a NonNullParts<&'a str> {
    v
}

/// The same with RawParts.
fn shorten_raw<'a>(v: &'a RawParts<&'static str>) -> &'a RawParts<&'a str> {
    v
}

fn main() {}
$ cargo build -q
error: lifetime may not live long enough
  --> src/main.rs:26:5
   |
25 | fn shorten_raw<'a>(v: &'a RawParts<&'static str>) -> &'a RawParts<&'a str> {
   |                -- lifetime `'a` defined here
26 |     v
   |     ^ returning this value requires that `'a` must outlive `'static`
   |
   = note: requirement occurs because of the type `RawParts<&str>`, which makes the generic argument `&str` invariant
   = note: the struct `RawParts<T>` is invariant over the parameter `T`
   = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: could not compile `myvec` (bin "myvec") due to 1 previous error
```

- `shorten` and `shorten_raw` hand back a reference to parts holding `&'static str`s as one to parts holding `&'a str`s. Strings that live for the whole program can always be used for a shorter time, so both should be fine.
- `shorten`, with the `NonNull`, compiles. `shorten_raw` doesn't: "the struct `RawParts<T>` is invariant over the parameter `T`", because a `*mut T` is. An invariant type is accepted only with exactly its own `T`, and `&'static str` isn't `&'a str`.
- `NonNull<T>` is a raw pointer that's covariant, like `&T`, and never null. The Nomicon: it "gives us two of the above properties, namely it is covariant over T and is declared to never be null."

Never null gives `Option` somewhere to keep its `None`:

```console runnable
$ cat src/main.rs
#![allow(dead_code)]

use std::mem::size_of;
use std::ptr::NonNull;

struct RawParts<T> {
    ptr: *mut T,
    cap: usize,
    len: usize,
}

struct NonNullParts<T> {
    ptr: NonNull<T>,
    cap: usize,
    len: usize,
}

fn main() {
    println!("{:>2}  Vec<u64>", size_of::<Vec<u64>>());
    println!("{:>2}  Option<Vec<u64>>", size_of::<Option<Vec<u64>>>());
    println!("{:>2}  RawParts<u64>", size_of::<RawParts<u64>>());
    println!(
        "{:>2}  Option<RawParts<u64>>",
        size_of::<Option<RawParts<u64>>>()
    );
    println!("{:>2}  NonNullParts<u64>", size_of::<NonNullParts<u64>>());
    println!(
        "{:>2}  Option<NonNullParts<u64>>",
        size_of::<Option<NonNullParts<u64>>>()
    );
}
$ cargo run -q
24  Vec<u64>
24  Option<Vec<u64>>
24  RawParts<u64>
32  Option<RawParts<u64>>
24  NonNullParts<u64>
24  Option<NonNullParts<u64>>
```

- All three are 24 bytes: a pointer and two `usize`s.
- `Option<RawParts<u64>>` is 32. A `*mut T` may be null, so every value of the 24 bytes is a valid `RawParts`, and `Option` needs another word for its tag.
- `Option<NonNullParts<u64>>` is 24, like `Option<Vec<u64>>`: `None` is the null pointer, which a `NonNull` never is. The Nomicon lists it among what std wants from its pointer: "Our pointer is never null (so Option<Vec<T>> is null-pointer-optimized)".

A `NonNull` isn't `Send` or `Sync`, so `MyVec` gets both by hand, as lesson 7's `Carton` did: `unsafe impl<T: Send> Send` and `unsafe impl<T: Sync> Sync`, since a `MyVec<T>` owns its `T`s.

## Allocating

"creating an empty Vec doesn’t actually allocate at all. This is not the same as allocating a zero-sized memory block, which is not allowed by the global allocator (it results in undefined behavior!)." An empty `MyVec` has capacity 0 and no allocation. Its pointer can't be null, so it gets a dangling one: "The recommended Rust value to put here is mem::align_of::<T>(). NonNull provides a convenience for this: NonNull::dangling()." Its other tool is `Layout`, the size and alignment the allocator is asked for:

```console runnable
$ cat src/main.rs
use std::alloc::Layout;
use std::ptr::NonNull;

fn main() {
    println!("{:?}", NonNull::<u64>::dangling());
    println!("{:?}", NonNull::<u8>::dangling());
    println!("{:?}", Layout::array::<u64>(3));
    println!("{:?}", Layout::array::<String>(4));
    println!("{:?}", Layout::array::<String>(0));
    println!("{:?}", Layout::array::<u64>(usize::MAX / 8));
    if let Err(e) = Layout::array::<u64>(usize::MAX / 8) {
        println!("{e}");
    }
}
$ cargo run -q
0x8
0x1
Ok(Layout { size: 24, align: 8 (1 << 3) })
Ok(Layout { size: 96, align: 8 (1 << 3) })
Ok(Layout { size: 0, align: 8 (1 << 3) })
Err(LayoutError)
invalid parameters to Layout::from_size_align
```

- `NonNull::<u64>::dangling()` is `0x8`, the alignment of a `u64`, and `NonNull::<u8>::dangling()` is `0x1`. Neither points to anything: they're non-null, and aligned.
- `Layout::array::<u64>(3)` is 24 bytes, aligned to 8. `Layout::array::<String>(4)` is 96 bytes: four 24-byte `String`s.
- `Layout::array::<String>(0)` is a layout of 0 bytes: one that `alloc` mustn't be given.
- `Layout::array::<u64>(usize::MAX / 8)` is an `Err`, "invalid parameters to Layout::from_size_align": that many `u64`s is more than `isize::MAX` bytes. Pointer offsets are signed, so "std limits all allocations to isize::MAX bytes", and `Layout::array` checks it.

`grow` in `src/lib.rs` uses all of it:

- The first allocation is for 1 element, and each after it doubles: 1, 2, 4, 8.
- `Layout::array::<T>(new_cap)` gives the layout, and `.expect("Allocation too large")` stops on more than `isize::MAX` bytes.
- `alloc::alloc(new_layout)` allocates the first time. After that, `alloc::realloc` moves the buffer to a bigger allocation, copying its bytes. It needs the old layout, the one the buffer was allocated with, and the new size.
- Both return a null pointer when the allocator fails. `NonNull::new` turns that into `None`, and `alloc::handle_alloc_error` stops the program: "The reason we abort and don’t panic is because unwinding can cause allocations to happen, and that seems like a bad thing to do when your allocator just came back with “hey I don’t have any more memory”."
- `new` asserts that `T` isn't zero-sized. The end of this lesson comes back to it.

## Push and pop

The slots between `len` and `cap` hold no value. `push` writes to the first of them, and the Nomicon warns how not to: "Either way, we can’t just index to the memory and dereference it, because that will evaluate the memory as a valid instance of T. Worse, foo[idx] = x will try to call drop on the old value of foo[idx]!" Instead: "The correct way to do this is with ptr::write, which just blindly overwrites the target address with the bits of the value we provide. No evaluation involved."

`pop` takes `len` down by 1 and reads the last element out with `ptr::read`: "This will leave the memory at this address logically uninitialized, even though there is in fact a perfectly good instance of T there." The slot is past `len`, so nothing reads it again.

`src/lib.rs`, with everything so far, and a program that pushes and pops five `String`s:

```console runnable
$ cat src/lib.rs
//! A growable array, built the way the Rustonomicon builds `Vec`.

use std::alloc::{self, Layout};
use std::mem;
use std::ptr::{self, NonNull};

/// A growable array of `T`s on the heap.
pub struct MyVec<T> {
    ptr: NonNull<T>,
    cap: usize,
    len: usize,
}

// SAFETY: a MyVec owns its Ts, so sending it sends them, and sharing it shares them
unsafe impl<T: Send> Send for MyVec<T> {}
// SAFETY: as for Send
unsafe impl<T: Sync> Sync for MyVec<T> {}

impl<T> MyVec<T> {
    /// An empty `MyVec`, which allocates nothing.
    pub fn new() -> Self {
        assert!(mem::size_of::<T>() != 0, "We're not ready to handle ZSTs");
        MyVec {
            ptr: NonNull::dangling(),
            cap: 0,
            len: 0,
        }
    }

    /// The number of elements.
    pub fn len(&self) -> usize {
        self.len
    }

    /// The number of elements the allocation has room for.
    pub fn capacity(&self) -> usize {
        self.cap
    }

    fn grow(&mut self) {
        // This can't overflow, since cap * size_of::<T>() is at most isize::MAX
        let new_cap = if self.cap == 0 { 1 } else { 2 * self.cap };
        // Layout::array fails if new_cap elements would be more than isize::MAX bytes
        let new_layout = Layout::array::<T>(new_cap).expect("Allocation too large");
        let new_ptr = if self.cap == 0 {
            // SAFETY: new_layout isn't zero-sized: T isn't, and new_cap is 1
            unsafe { alloc::alloc(new_layout) }
        } else {
            let old_layout = Layout::array::<T>(self.cap).unwrap();
            // SAFETY: ptr was allocated with old_layout, and the new size isn't 0
            unsafe { alloc::realloc(self.ptr.as_ptr().cast(), old_layout, new_layout.size()) }
        };
        // A null pointer means the allocator failed: stop the program, as Vec does
        self.ptr = match NonNull::new(new_ptr.cast()) {
            Some(p) => p,
            None => alloc::handle_alloc_error(new_layout),
        };
        self.cap = new_cap;
    }

    /// Adds `elem` at the end.
    pub fn push(&mut self, elem: T) {
        if self.len == self.cap {
            self.grow();
        }
        // SAFETY: len < cap, so the slot is in the allocation, and it holds no value
        unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };
        self.len += 1;
    }

    /// Removes the last element and returns it, or `None` if there's none.
    pub fn pop(&mut self) -> Option<T> {
        if self.len == 0 {
            None
        } else {
            self.len -= 1;
            // SAFETY: the slot at the new len holds a value, which len no longer counts, so
            // it's read out once
            Some(unsafe { ptr::read(self.ptr.as_ptr().add(self.len)) })
        }
    }
}

impl<T> Drop for MyVec<T> {
    fn drop(&mut self) {
        if self.cap != 0 {
            while self.pop().is_some() {}
            let layout = Layout::array::<T>(self.cap).unwrap();
            // SAFETY: ptr was allocated with this layout, and every element was dropped
            unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
        }
    }
}
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let mut words = MyVec::new();
    for word in ["one", "two", "three", "four", "five"] {
        words.push(word.to_string());
        println!(
            "pushed {word}: len {}, capacity {}",
            words.len(),
            words.capacity()
        );
    }
    while let Some(word) = words.pop() {
        println!("popped {word}");
    }
    words.push(String::from("six"));
    println!("len {}, capacity {}", words.len(), words.capacity());
}
$ cargo run -q
pushed one: len 1, capacity 1
pushed two: len 2, capacity 2
pushed three: len 3, capacity 4
pushed four: len 4, capacity 4
pushed five: len 5, capacity 8
popped five
popped four
popped three
popped two
popped one
len 1, capacity 8
$ cargo +nightly miri run -q
pushed one: len 1, capacity 1
pushed two: len 2, capacity 2
pushed three: len 3, capacity 4
pushed four: len 4, capacity 4
pushed five: len 5, capacity 8
popped five
popped four
popped three
popped two
popped one
len 1, capacity 8
```

- The capacity goes 1, 2, 4, 4, 8: `grow` runs on the first, second, third and fifth push.
- The pops give the words back last first, and leave the capacity at 8: popping doesn't shrink the buffer.
- `words` holds `"six"` when `main` ends. `Drop` pops it, which drops it, and frees the buffer, with the layout it was allocated with.
- Miri runs the same program and finds nothing: no uninitialized read, no leak, no wrong layout.

Push with an assignment instead of `ptr::write`:

```console runnable
$ sed -i 's/unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };/unsafe { *self.ptr.as_ptr().add(self.len) = elem };/' src/lib.rs
$ grep -n 'self.len) = elem' src/lib.rs
67:        unsafe { *self.ptr.as_ptr().add(self.len) = elem };
$ cargo run -q
pushed one: len 1, capacity 1
pushed two: len 2, capacity 2
pushed three: len 3, capacity 4
pushed four: len 4, capacity 4
pushed five: len 5, capacity 8
popped five
popped four
popped three
popped two
popped one
len 1, capacity 8
free(): double free detected in tcache 2
Aborted
$ echo $?
134
$ cargo +nightly miri run -q
error: Undefined Behavior: reading memory at alloc343[0x8..0x10], but memory is uninitialized at [0x8..0x10], and this operation requires initialized memory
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
            7: myvec::MyVec::<std::string::String>::push
                at src/lib.rs:67:18: 67:50
            8: main
                at src/main.rs:6:9: 6:37

Uninitialized memory occurred at alloc343[0x8..0x10], in this allocation:
alloc343 (Rust heap, size: 24, align: 8) {
    0x00 │ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ │ ░░░░░░░░░░░░░░░░
    0x10 │ __ __ __ __ __ __ __ __                         │ ░░░░░░░░
}

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ sed -i 's/unsafe { \*self.ptr.as_ptr().add(self.len) = elem };/unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };/' src/lib.rs
```

- `sed` swaps the one line, and `grep` shows it: `*self.ptr.as_ptr().add(self.len) = elem`.
- The normal run prints everything, then stops on "free(): double free detected in tcache 2" with status 134, `SIGABRT`. The assignment dropped whatever bits were in the slot first. In slot 0, on the last push, those were the bits of `"one"`, popped and dropped already, so a buffer was freed twice. The earlier pushes went through, by luck.
- Miri stops at the first push: "reading memory at alloc343[0x8..0x10], but memory is uninitialized". The assignment drops the slot's `String`, and the drop reads its pointer, at bytes 8 to 16. Frame 7 is `MyVec::push`, at `src/lib.rs:67`, the changed line.
- The allocation is 24 bytes, room for one `String`, and every byte is `__`, uninitialized.
- The second `sed` puts `ptr::write` back.

## Drop

"We must not call alloc::dealloc when self.cap == 0, as in this case we haven’t actually allocated any memory." `Drop` checks `cap`. Without the check, an empty `MyVec` frees its dangling pointer:

```console runnable
$ sed -i 's/if self.cap != 0 {/if true {/' src/lib.rs
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let empty: MyVec<String> = MyVec::new();
    println!("capacity {}", empty.capacity());
    drop(empty);
    println!("dropped");
}
$ cargo run -q
capacity 0
free(): invalid pointer
Aborted
$ echo $?
134
$ cargo +nightly miri run -q
capacity 0
error: Undefined Behavior: pointer not dereferenceable: pointer must point to some allocation, but got 0x8[noalloc] which is a dangling pointer (it has no provenance)
  --> src/lib.rs:90:22
   |
90 |             unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
   |                      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
   |
   = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
   = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
   = note: stack backtrace:
           0: <myvec::MyVec<std::string::String> as std::ops::Drop>::drop
               at src/lib.rs:90:22: 90:70
           …
           3: main
               at src/main.rs:6:5: 6:16

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ sed -i 's/if true {/if self.cap != 0 {/' src/lib.rs
$ cargo run -q
capacity 0
dropped
```

- `if true` replaces the check.
- The normal run calls `free` on `0x8`, which the allocator never gave out: "free(): invalid pointer", and status 134.
- Miri: "pointer must point to some allocation, but got 0x8[noalloc] which is a dangling pointer (it has no provenance)", at the `dealloc` in `Drop`. A dangling pointer is non-null and aligned, and nothing was ever allocated there.
- With the check back, the empty `MyVec` is dropped without freeing anything.

`Drop` pops every element before freeing the buffer, so each is dropped. For a `T` with nothing to drop, the Nomicon says the loop costs nothing in practice: "LLVM is really good at removing simple side-effect free code like this".

## Slices, through Deref

"we have a proper array, but none of the slice functionality. That’s actually pretty easy to solve: we can implement Deref<Target=[T]>." `slice::from_raw_parts` makes the slice, from the pointer and `len`, and "It will correctly handle empty slices for us." `cat >> src/lib.rs` adds both impls at the end of the library:

```console runnable
$ cat >> src/lib.rs <<'RS'

use std::ops::{Deref, DerefMut};
use std::slice;

impl<T> Deref for MyVec<T> {
    type Target = [T];

    fn deref(&self) -> &[T] {
        // SAFETY: ptr is non-null and aligned, even while it's dangling, and the first len
        // slots hold values
        unsafe { slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
    }
}

impl<T> DerefMut for MyVec<T> {
    fn deref_mut(&mut self) -> &mut [T] {
        // SAFETY: as in deref, and &mut self makes this the only access
        unsafe { slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
    }
}
RS
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let mut numbers = MyVec::new();
    for n in [42, 7, 19, 3, 25] {
        numbers.push(n);
    }
    numbers.sort();
    println!("{:?}", &numbers[..]);
    println!("first {:?}, last {:?}", numbers.first(), numbers.last());
    println!("sum {}", numbers.iter().sum::<i32>());
    numbers[0] = 100;
    println!("contains 100: {}", numbers.contains(&100));
    let empty: MyVec<i32> = MyVec::new();
    println!("empty: {:?}, is_empty {}", &empty[..], empty.is_empty());
    println!("{}", numbers[9]);
}
$ cargo run -q
[3, 7, 19, 25, 42]
first Some(3), last Some(42)
sum 96
contains 100: true
empty: [], is_empty true

thread 'main' (50735) panicked at src/main.rs:16:20:
index out of bounds: the len is 5 but the index is 9
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo +nightly miri run -q
[3, 7, 19, 25, 42]
first Some(3), last Some(42)
sum 96
contains 100: true
empty: [], is_empty true

thread 'main' (1000) panicked at src/main.rs:16:20:
index out of bounds: the len is 5 but the index is 9
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
```

- `Deref` turns a `&MyVec<T>` into a `&[T]` of the first `len` elements, and `DerefMut` a `&mut MyVec<T>` into a `&mut [T]`.
- Every slice method works through them: `sort`, `first`, `last`, `iter`, `contains`, indexing, and `&numbers[..]`, which prints with the slice's `Debug`. The Nomicon: "Now we have len, first, last, indexing, slicing, sorting, iter, iter_mut, and all other sorts of bells and whistles provided by slice."
- `is_empty` comes from the slice too.
- The empty `MyVec` gives `[]`: a slice of length 0 at the dangling pointer, which is allowed, since it's non-null and aligned.
- `numbers[9]` panics with the slice's own message: "index out of bounds: the len is 5 but the index is 9". Under Miri, the same.

## Insert and remove

"Insert needs to shift all the elements at the target index to the right by one. To do this we need to use ptr::copy, which is our version of C’s memmove." The ranges overlap: "correctly handling the case where the source and destination overlap (which will definitely happen here)". Lesson 2's `copy_nonoverlapping` would be undefined behaviour here.

```console runnable
$ cat >> src/lib.rs <<'RS'

impl<T> MyVec<T> {
    /// Inserts `elem` at `index`, moving the elements after it one place right.
    pub fn insert(&mut self, index: usize, elem: T) {
        // `<=`, since inserting after the last element is a push
        assert!(index <= self.len, "index out of bounds");
        if self.len == self.cap {
            self.grow();
        }
        // SAFETY: len < cap, so index..len moved one place right is still in the allocation.
        // copy allows the two ranges to overlap, and the slot at index is then free to write
        unsafe {
            ptr::copy(
                self.ptr.as_ptr().add(index),
                self.ptr.as_ptr().add(index + 1),
                self.len - index,
            );
            ptr::write(self.ptr.as_ptr().add(index), elem);
        }
        self.len += 1;
    }

    /// Removes the element at `index` and returns it, moving the elements after it one place
    /// left.
    pub fn remove(&mut self, index: usize) -> T {
        // `<`, since there's no element after the last
        assert!(index < self.len, "index out of bounds");
        self.len -= 1;
        // SAFETY: index was below the old len, so the slot holds a value, which is read out,
        // and the elements after it are moved one place left, over it
        unsafe {
            let result = ptr::read(self.ptr.as_ptr().add(index));
            ptr::copy(
                self.ptr.as_ptr().add(index + 1),
                self.ptr.as_ptr().add(index),
                self.len - index,
            );
            result
        }
    }
}
RS
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let mut words = MyVec::new();
    for word in ["b", "d"] {
        words.push(word.to_string());
    }
    words.insert(0, String::from("a"));
    words.insert(2, String::from("c"));
    words.insert(4, String::from("e"));
    println!("{:?}, capacity {}", &words[..], words.capacity());
    println!("removed {}", words.remove(1));
    println!("removed {}", words.remove(3));
    println!("{:?}", &words[..]);
    words.insert(9, String::from("z"));
}
$ cargo run -q
["a", "b", "c", "d", "e"], capacity 8
removed b
removed e
["a", "c", "d"]

thread 'main' (50843) panicked at src/lib.rs:119:9:
index out of bounds
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo +nightly miri run -q
["a", "b", "c", "d", "e"], capacity 8
removed b
removed e
["a", "c", "d"]

thread 'main' (1000) panicked at src/lib.rs:119:9:
index out of bounds
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
```

- `insert` checks `index <= len`: inserting at `len` is a push. It grows when full, moves `index..len` one place right with `ptr::copy`, and writes the new element into the slot that frees. "If we insert at index i, we want to shift the [i .. len] to [i+1 .. len+1] using the old len."
- `remove` checks `index < len`, reads the element out with `ptr::read`, and moves the elements after it one place left, over its slot.
- `a`, `c` and `e` go in at 0, 2 and 4, the start, the middle and the end. The capacity is 8: the inserts grew the buffer twice, from 2.
- Removing at 1 and at 3 takes out `b` and `e`.
- `insert(9, …)` on 3 elements fails the assert: "index out of bounds", at `src/lib.rs:119`.
- Miri runs it all, and agrees.

## IntoIter

"IntoIter consumes the Vec by-value, and can consequently yield its elements by-value. In order to enable this, IntoIter needs to take control of Vec’s allocation." It keeps the buffer and the capacity to free it with, and two pointers: "We’ll make two pointers; one that points to the start of the array, and one that points to one-element past the end."

```console runnable
$ cat >> src/lib.rs <<'RS'

use std::mem::ManuallyDrop;

/// An iterator that moves the elements out of a `MyVec`, from either end.
pub struct IntoIter<T> {
    buf: NonNull<T>,
    cap: usize,
    start: *const T,
    end: *const T,
}

impl<T> IntoIterator for MyVec<T> {
    type Item = T;
    type IntoIter = IntoIter<T>;

    fn into_iter(self) -> IntoIter<T> {
        // The IntoIter takes the buffer and the elements: the MyVec mustn't drop them
        let vec = ManuallyDrop::new(self);
        IntoIter {
            buf: vec.ptr,
            cap: vec.cap,
            start: vec.ptr.as_ptr(),
            end: if vec.cap == 0 {
                // Nothing is allocated, so no offset from ptr is allowed
                vec.ptr.as_ptr()
            } else {
                // SAFETY: len <= cap, so this is at most one past the end of the allocation
                unsafe { vec.ptr.as_ptr().add(vec.len) }
            },
        }
    }
}

impl<T> Iterator for IntoIter<T> {
    type Item = T;

    fn next(&mut self) -> Option<T> {
        if self.start == self.end {
            None
        } else {
            // SAFETY: start is before end, so it points to an element not yet moved out
            unsafe {
                let result = ptr::read(self.start);
                self.start = self.start.add(1);
                Some(result)
            }
        }
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        // SAFETY: start and end are in one allocation, or equal, and start isn't after end
        let len = unsafe { self.end.offset_from_unsigned(self.start) };
        (len, Some(len))
    }
}

impl<T> DoubleEndedIterator for IntoIter<T> {
    fn next_back(&mut self) -> Option<T> {
        if self.start == self.end {
            None
        } else {
            // SAFETY: end is after start, so the slot before end holds an element not yet
            // moved out
            unsafe {
                self.end = self.end.sub(1);
                Some(ptr::read(self.end))
            }
        }
    }
}

impl<T> Drop for IntoIter<T> {
    fn drop(&mut self) {
        if self.cap != 0 {
            // Drop the elements not moved out yet
            for _ in &mut *self {}
            let layout = Layout::array::<T>(self.cap).unwrap();
            // SAFETY: buf was allocated with this layout, and every element is gone
            unsafe { alloc::dealloc(self.buf.as_ptr().cast(), layout) };
        }
    }
}
RS
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let mut words = MyVec::new();
    for word in ["one", "two", "three", "four", "five"] {
        words.push(word.to_string());
    }
    let mut iter = words.into_iter();
    println!("{:?}", iter.size_hint());
    println!("{:?} {:?}", iter.next(), iter.next_back());
    println!("{:?}", iter.size_hint());
    for word in iter.by_ref().take(1) {
        println!("for: {word}");
    }
    drop(iter);
    let empty: MyVec<String> = MyVec::new();
    println!("{}", empty.into_iter().count());
}
$ cargo run -q
(5, Some(5))
Some("one") Some("five")
(3, Some(3))
for: two
0
$ cargo +nightly miri run -q
(5, Some(5))
Some("one") Some("five")
(3, Some(3))
for: two
0
```

- `into_iter` wraps the `MyVec` in `ManuallyDrop`, so its `Drop` doesn't run: the elements and the buffer belong to the `IntoIter` now.
- `start` is the first element. `end` is one past the last, except when nothing is allocated: then it's the dangling pointer itself, since no offset from it is allowed.
- `next` reads at `start` and moves it forward. `next_back` moves `end` back and reads there. When they meet, the iterator is empty. "If E pointed directly at the element it wanted to yield next, it would be indistinguishable from the case where there are no more elements to yield."
- `size_hint` is the distance between them, with `offset_from_unsigned`, from lesson 2's `position` task: 5 at first, 3 after `next` and `next_back`.
- `iter.by_ref().take(1)` takes `two` without giving up `iter`. `drop(iter)` then runs `IntoIter`'s `Drop`, which reads out and drops `three` and `four`, and frees the buffer.
- The empty `MyVec` gives an iterator of 0 elements, which frees nothing.
- Miri finds no leak and no double drop.

Without `ManuallyDrop`, the `MyVec` is dropped at the end of `into_iter`:

```console runnable
$ sed -i 's/let vec = ManuallyDrop::new(self);/let vec = self;/' src/lib.rs
$ cargo run -q
warning: unused import: `std::mem::ManuallyDrop`
   --> src/lib.rs:156:5
    |
156 | use std::mem::ManuallyDrop;
    |     ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

(5, Some(5))
Segmentation fault
$ echo $?
139
$ cargo +nightly miri run -q
warning: unused import: `std::mem::ManuallyDrop`
   --> src/lib.rs:156:5
    |
156 | use std::mem::ManuallyDrop;
    |     ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

error: Undefined Behavior: `ptr_offset_from_unsigned` called on two different pointers where the memory range between them is not in-bounds of an allocation
   --> src/lib.rs:206:28
    |
206 |         let len = unsafe { self.end.offset_from_unsigned(self.start) };
    |                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
    |
    = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
    = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
    = note: stack backtrace:
            0: <myvec::IntoIter<std::string::String> as std::iter::Iterator>::size_hint
                at src/lib.rs:206:28: 206:69
            1: main
                at src/main.rs:9:22: 9:38

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ sed -i 's/let vec = self;/let vec = ManuallyDrop::new(self);/' src/lib.rs
```

- `let vec = self;` compiles, with a warning that `ManuallyDrop` isn't used any more.
- `vec`'s `Drop` runs when `into_iter` returns: it drops all five `String`s and frees the buffer. The `IntoIter` gets pointers into freed memory.
- The normal run prints the first `size_hint`, then stops on `Segmentation fault`, status 139, when `next` reads a `String` from the freed buffer.
- Miri stops earlier, at the first `size_hint`: "`ptr_offset_from_unsigned` called on two different pointers where the memory range between them is not in-bounds of an allocation". The allocation is gone, so the distance between the pointers is undefined, before anything is read.

## Zero-sized types

`MyVec::new` refuses a type of size 0:

```console runnable
$ cat src/main.rs
use myvec::MyVec;

fn main() {
    let units: MyVec<()> = MyVec::new();
    println!("{}", units.len());
}
$ cargo run -q

thread 'main' (51120) panicked at src/lib.rs:22:9:
We're not ready to handle ZSTs
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `()` is zero-sized, and `new`'s assert stops it: "We're not ready to handle ZSTs".
- Without it, `grow` would ask `alloc` for 0 bytes, and the Nomicon names two problems: "The raw allocator API has undefined behavior if you pass in 0 for an allocation size." and "raw pointer offsets are no-ops for zero-sized types, which will break our C-style pointer iterator." `IntoIter`'s `end`, `start` plus `len` elements of 0 bytes, would be `start`, and it would yield nothing.
- The Nomicon's fix sets the capacity of a `Vec` of zero-sized `T`s to `usize::MAX` from the start, so it never allocates, and makes the iterator's two pointers counters, adding 1 to their addresses instead of an element's size. Its last chapters also move the buffer into a `RawVec` that `Vec` and `IntoIter` share, since "we’ve duplicated the logic for specifying a buffer and freeing its memory in Vec and IntoIter."

## Tests under Miri

A normal run showed each bug above only as a crash, after the damage, and the first one only at the end of the program. Under Miri, a test stops at the operation that's wrong. Three tests, at the end of the library, cover the edges: growing, dropping with elements left, and an iterator dropped halfway:

```console runnable
$ cat >> src/lib.rs <<'RS'

#[cfg(test)]
mod tests {
    use super::MyVec;

    #[test]
    fn push_pop_and_drop() {
        let mut v = MyVec::new();
        for i in 0..100 {
            v.push(i.to_string());
        }
        assert_eq!(v.pop().as_deref(), Some("99"));
        assert_eq!(v.len(), 99);
        assert_eq!(v[42], "42");
    }

    #[test]
    fn insert_and_remove() {
        let mut v = MyVec::new();
        for i in 0..10 {
            v.insert(0, i.to_string());
        }
        assert_eq!(v.remove(9), "0");
        assert_eq!(v.remove(0), "9");
        assert_eq!(v.len(), 8);
    }

    #[test]
    fn into_iter_halfway() {
        let mut v = MyVec::new();
        for i in 0..10 {
            v.push(i.to_string());
        }
        let mut iter = v.into_iter();
        assert_eq!(iter.next().as_deref(), Some("0"));
        assert_eq!(iter.next_back().as_deref(), Some("9"));
    }
}
RS
$ cargo +nightly miri test -q --lib

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.65s
```

- `push_pop_and_drop` pushes 100 `String`s, through 8 grows, pops one and indexes another, and drops the rest.
- `insert_and_remove` inserts at the front ten times, which moves every element each time, and removes from both ends.
- `into_iter_halfway` takes one element from each end and drops the `IntoIter` with eight left.
- `cargo +nightly miri test -q --lib` runs the library's tests under Miri: `test result: ok. 3 passed`.

## Check yourself

```quiz
id: nonnull
question: "Why does `MyVec<T>` keep its buffer in a `NonNull<T>`, not a `*mut T`?"
options:
  - text: "A `NonNull` is covariant over `T` and never null: a `MyVec<&'static str>` can be used as a `MyVec<&'a str>`, and `Option<MyVec<T>>` needs no extra word"
    correct: true
  - text: "A `NonNull` can be dereferenced without `unsafe`"
    why: "`as_ref`, `as_mut` and reading through `as_ptr()` are all `unsafe`, as for a `*mut T`."
  - text: "A `NonNull` is `Send` and `Sync`, so `MyVec` gets both for free"
    why: "It's neither: `MyVec` implements both by hand, with `unsafe impl`."
explain: "With a `*mut T`, `shorten_raw` failed: \"the struct `RawParts<T>` is invariant over the parameter `T`\". And `Option<RawParts<u64>>` was 32 bytes, not 24."
```

```quiz
id: empty
question: "What does `MyVec::<String>::new()` allocate?"
options:
  - text: "Nothing: its capacity is 0, and its pointer is `NonNull::dangling()`"
    correct: true
  - text: "A zero-sized block, so the pointer points somewhere"
    why: "Asking the global allocator for 0 bytes \"results in undefined behavior!\""
  - text: "Room for one `String`, which the first push uses"
    why: "`grow` allocates on the first push. \"creating an empty Vec doesn’t actually allocate at all\"."
explain: "\"we already have cap == 0 as our sentinel for no allocation\"."
```

```quiz
id: write
question: "Why does `push` use `ptr::write(slot, elem)`, not `*slot = elem`?"
options:
  - text: "The assignment drops the old value at `slot` first, and the slot holds none: uninitialized memory, or the bits of a popped value"
    correct: true
  - text: "The assignment doesn't compile for a raw pointer"
    why: "It compiles in an `unsafe` block. That's how the bug got in: \"reading memory at alloc343[0x8..0x10], but memory is uninitialized\"."
  - text: "`ptr::write` is faster, and they're otherwise the same"
    why: "They differ in the drop: \"foo[idx] = x will try to call drop on the old value of foo[idx]!\""
explain: "\"The correct way to do this is with ptr::write, which just blindly overwrites the target address with the bits of the value we provide.\""
```

```quiz
id: read
question: "`pop` takes `len` down by 1, then `ptr::read`s the slot at `len`. Why isn't that value dropped twice, once by the caller and once by `MyVec`'s `Drop`?"
options:
  - text: "`len` no longer counts the slot, so `Drop` never reads it again"
    correct: true
  - text: "`ptr::read` clears the slot"
    why: "It copies the bits and leaves them: \"This will leave the memory at this address logically uninitialized, even though there is in fact a perfectly good instance of T there.\""
  - text: "It is dropped twice, and `String` allows that"
    why: "A `String` dropped twice frees its buffer twice: \"free(): double free detected in tcache 2\"."
explain: "The slots past `len` hold no values, whatever their bits are. That's what makes `ptr::write` there the right call too."
```

```quiz
id: dealloc
question: "Why does `MyVec`'s `Drop` check `self.cap != 0` before `dealloc`?"
options:
  - text: "With capacity 0 nothing was allocated, and freeing the dangling pointer is undefined behaviour"
    correct: true
  - text: "To skip the work of popping the elements, when there are none"
    why: "The check is for the `dealloc`. Without it: \"pointer must point to some allocation, but got 0x8[noalloc]\"."
  - text: "`Layout::array::<T>(0)` returns an `Err`, and the `unwrap` would panic"
    why: "It's `Ok`, a layout of size 0. The `dealloc` of a pointer never allocated is the problem."
explain: "\"We must not call alloc::dealloc when self.cap == 0, as in this case we haven’t actually allocated any memory.\""
```

```quiz
id: grow-layout
question: "`grow` calls `alloc::realloc(ptr, old_layout, new_size)`. What must `old_layout` be?"
options:
  - text: "The layout the buffer was allocated with: `Layout::array::<T>(self.cap)`, for the old capacity"
    correct: true
  - text: "The new layout: `realloc` only needs it to check the size"
    why: "The allocator frees the old block with the layout it's given, and it has to match the one it was allocated with."
  - text: "Any layout with `T`'s alignment"
    why: "Size and alignment both have to match the allocation's."
explain: "`Drop` uses `Layout::array::<T>(self.cap)` for the same reason: the capacity is what the buffer was allocated for."
```

```quiz
id: copy
question: "`insert` moves elements `index..len` one place right. Which function?"
options:
  - text: "`ptr::copy`, since the two ranges overlap"
    correct: true
  - text: "`ptr::copy_nonoverlapping`"
    why: "Source and destination share all but one element: \"correctly handling the case where the source and destination overlap (which will definitely happen here)\"."
  - text: "A loop of assignments, `*p.add(i + 1) = ptr::read(p.add(i))`"
    why: "Each assignment drops the value already in its slot, and the last slot holds none."
explain: "\"To do this we need to use ptr::copy, which is our version of C’s memmove.\""
```

```quiz
id: manually-drop
question: "Why does `into_iter` wrap `self` in `ManuallyDrop`?"
options:
  - text: "So `MyVec`'s `Drop` doesn't run when `into_iter` returns, and free the buffer and elements the `IntoIter` now owns"
    correct: true
  - text: "So the `IntoIter` can move fields out of a type that implements `Drop`"
    why: "The fields it takes, a `NonNull` and two `usize`s, are `Copy`. The `Drop` itself is the danger: without `ManuallyDrop`, the run ended in `Segmentation fault`."
  - text: "To keep the elements from being dropped at all"
    why: "`IntoIter`'s own `Drop` drops the elements not yet taken, and frees the buffer."
explain: "Miri: \"`ptr_offset_from_unsigned` called on two different pointers where the memory range between them is not in-bounds of an allocation\". The allocation was gone."
```

```command
id: miri-test
question: "Run the library's tests in the current package under Miri."
accept: [cargo +nightly miri test --lib]
pattern: '^cargo \+nightly miri test( -q)?( --lib)?( -q)?$'
placeholder: cargo …
```

## Practice

```task
id: grow
title: Grow the buffer
goal: |
  `~/lab/growvec` is a library with `MyVec<T>`, the lesson's `Vec`, with one difference: `grow` is a `todo!()`. `push` calls it when the buffer is full, so every push to an empty `MyVec` panics.

  Write `grow`: the first allocation holds 4 elements, and each after it twice as many as before, 4, 8, 16, 32, as `capacity()` reports. Allocate with `alloc` the first time, grow with `realloc` after that, and stop with `handle_alloc_error` if the allocator fails. The crate's test, in `src/lib.rs`, has to pass under Miri.
hints:
  - "`Layout::array::<T>(n)` is the layout for `n` elements of `T`, with `T`'s alignment, and fails past `isize::MAX` bytes."
  - "`realloc` takes the pointer as a `*mut u8`, the layout the buffer was allocated with, for the old capacity, and the new size in bytes. `Drop` uses `Layout::array::<T>(self.cap)` for the same reason."
  - "Both return a null pointer when the allocator fails. `NonNull::new` turns it into `None`."
  - "The lesson's `grow` started at 1. Only the first capacity differs."
folder: /home/learner/lab/growvec
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/growvec/Cargo.toml ]; then
    pkg /home/learner/lab/growvec
    cat > /home/learner/lab/growvec/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::alloc::{self, Layout};
  use std::mem;
  use std::ops::{Deref, DerefMut};
  use std::ptr::{self, NonNull};
  use std::slice;

  /// A growable array of `T`s on the heap.
  pub struct MyVec<T> {
      ptr: NonNull<T>,
      cap: usize,
      len: usize,
  }

  // SAFETY: a MyVec owns its Ts, so sending it sends them, and sharing it shares them
  unsafe impl<T: Send> Send for MyVec<T> {}
  // SAFETY: as for Send
  unsafe impl<T: Sync> Sync for MyVec<T> {}

  impl<T> MyVec<T> {
      /// An empty `MyVec`, which allocates nothing.
      pub fn new() -> Self {
          assert!(mem::size_of::<T>() != 0, "ZSTs aren't supported");
          MyVec {
              ptr: NonNull::dangling(),
              cap: 0,
              len: 0,
          }
      }

      /// The number of elements the allocation has room for.
      pub fn capacity(&self) -> usize {
          self.cap
      }

      /// Makes room for more elements: 4 the first time, then twice as many as before.
      fn grow(&mut self) {
          todo!()
      }

      /// Adds `elem` at the end.
      pub fn push(&mut self, elem: T) {
          if self.len == self.cap {
              self.grow();
          }
          // SAFETY: len < cap, so the slot is in the allocation, and it holds no value
          unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };
          self.len += 1;
      }

      /// Removes the last element and returns it, or `None` if there's none.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              None
          } else {
              self.len -= 1;
              // SAFETY: the slot at the new len holds a value, which len no longer counts, so
              // it's read out once
              Some(unsafe { ptr::read(self.ptr.as_ptr().add(self.len)) })
          }
      }
  }

  impl<T> Default for MyVec<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T> Drop for MyVec<T> {
      fn drop(&mut self) {
          if self.cap != 0 {
              while self.pop().is_some() {}
              let layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with this layout, and every element was dropped
              unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
          }
      }
  }

  impl<T> Deref for MyVec<T> {
      type Target = [T];

      fn deref(&self) -> &[T] {
          // SAFETY: ptr is non-null and aligned, even while it's dangling, and the first len
          // slots hold values
          unsafe { slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
      }
  }

  impl<T> DerefMut for MyVec<T> {
      fn deref_mut(&mut self) -> &mut [T] {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::MyVec;

      #[test]
      fn push_and_pop() {
          let mut v = MyVec::new();
          for i in 0..20 {
              v.push(i.to_string());
          }
          assert_eq!(v.len(), 20);
          assert_eq!(v.pop().as_deref(), Some("19"));
          assert_eq!(v[7], "7");
      }
  }
  RS
  fi
checks:
  - name: The capacity goes 4, 8, 16, and the elements survive each grow
    run: |
      sy-test /home/learner/lab/growvec <<'RS'
      use growvec::MyVec;

      #[test]
      fn capacity_doubles_from_4() {
          let mut v = MyVec::new();
          assert_eq!(v.capacity(), 0);
          let mut seen = Vec::new();
          for i in 0..40u64 {
              v.push(i);
              if seen.last() != Some(&v.capacity()) {
                  seen.push(v.capacity());
              }
          }
          assert_eq!(seen, [4, 8, 16, 32, 64]);
          assert_eq!(&v[..], (0..40).collect::<Vec<u64>>());
      }

      #[test]
      fn strings_survive_growing() {
          let mut v = MyVec::new();
          for i in 0..1000 {
              v.push(format!("item {i}"));
          }
          for i in (0..1000).rev() {
              assert_eq!(v.pop(), Some(format!("item {i}")));
          }
          assert_eq!(v.pop(), None);
      }

      #[test]
      fn aligned_for_any_type() {
          #[derive(Debug, PartialEq)]
          #[repr(align(64))]
          struct Wide(u8);
          let mut v = MyVec::new();
          for i in 0..20 {
              v.push(Wide(i));
              assert_eq!(v.as_ptr() as usize % 64, 0);
          }
          assert_eq!(v[19], Wide(19));
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/growvec && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The buffer grows with realloc
    run: grep -q 'realloc(' /home/learner/lab/growvec/src/lib.rs && echo yes
    expect: "yes"
  - name: The buffer comes from the allocator, not a Vec or a Box
    run: sed '/#\[cfg(test)\]/,$d' /home/learner/lab/growvec/src/lib.rs | grep -c -E '\bVec<|vec!|Box<'
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/growvec
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/growvec
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::alloc::{self, Layout};
  use std::mem;
  use std::ops::{Deref, DerefMut};
  use std::ptr::{self, NonNull};
  use std::slice;

  /// A growable array of `T`s on the heap.
  pub struct MyVec<T> {
      ptr: NonNull<T>,
      cap: usize,
      len: usize,
  }

  // SAFETY: a MyVec owns its Ts, so sending it sends them, and sharing it shares them
  unsafe impl<T: Send> Send for MyVec<T> {}
  // SAFETY: as for Send
  unsafe impl<T: Sync> Sync for MyVec<T> {}

  impl<T> MyVec<T> {
      /// An empty `MyVec`, which allocates nothing.
      pub fn new() -> Self {
          assert!(mem::size_of::<T>() != 0, "ZSTs aren't supported");
          MyVec {
              ptr: NonNull::dangling(),
              cap: 0,
              len: 0,
          }
      }

      /// The number of elements the allocation has room for.
      pub fn capacity(&self) -> usize {
          self.cap
      }

      /// Makes room for more elements: 4 the first time, then twice as many as before.
      fn grow(&mut self) {
          let new_cap = if self.cap == 0 { 4 } else { 2 * self.cap };
          let new_layout = Layout::array::<T>(new_cap).expect("Allocation too large");
          let new_ptr = if self.cap == 0 {
              // SAFETY: new_layout isn't zero-sized: T isn't, and new_cap is 4
              unsafe { alloc::alloc(new_layout) }
          } else {
              let old_layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with old_layout, and the new size isn't 0
              unsafe { alloc::realloc(self.ptr.as_ptr().cast(), old_layout, new_layout.size()) }
          };
          self.ptr = match NonNull::new(new_ptr.cast()) {
              Some(p) => p,
              None => alloc::handle_alloc_error(new_layout),
          };
          self.cap = new_cap;
      }

      /// Adds `elem` at the end.
      pub fn push(&mut self, elem: T) {
          if self.len == self.cap {
              self.grow();
          }
          // SAFETY: len < cap, so the slot is in the allocation, and it holds no value
          unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };
          self.len += 1;
      }

      /// Removes the last element and returns it, or `None` if there's none.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              None
          } else {
              self.len -= 1;
              // SAFETY: the slot at the new len holds a value, which len no longer counts, so
              // it's read out once
              Some(unsafe { ptr::read(self.ptr.as_ptr().add(self.len)) })
          }
      }
  }

  impl<T> Default for MyVec<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T> Drop for MyVec<T> {
      fn drop(&mut self) {
          if self.cap != 0 {
              while self.pop().is_some() {}
              let layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with this layout, and every element was dropped
              unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
          }
      }
  }

  impl<T> Deref for MyVec<T> {
      type Target = [T];

      fn deref(&self) -> &[T] {
          // SAFETY: ptr is non-null and aligned, even while it's dangling, and the first len
          // slots hold values
          unsafe { slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
      }
  }

  impl<T> DerefMut for MyVec<T> {
      fn deref_mut(&mut self) -> &mut [T] {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::MyVec;

      #[test]
      fn push_and_pop() {
          let mut v = MyVec::new();
          for i in 0..20 {
              v.push(i.to_string());
          }
          assert_eq!(v.len(), 20);
          assert_eq!(v.pop().as_deref(), Some("19"));
          assert_eq!(v[7], "7");
      }
  }
  RS
  cargo build
```

```task
id: shift
title: Insert and remove
goal: |
  `~/lab/shiftvec` is a library with `MyVec<T>`, the lesson's `Vec`, whose `insert` and `remove` are `todo!()`s.

  Write them: `insert(index, elem)` puts `elem` at `index` and moves the elements after it one place right, and `remove(index)` takes the element at `index` out and moves the ones after it one place left. Move them with one `ptr::copy` each, not one at a time. `insert` panics if `index` is greater than the length, and `remove` if it isn't less. The crate's test, in `src/lib.rs`, has to pass under Miri.
hints:
  - "`ptr::copy(src, dst, count)` copies `count` elements, and allows the two ranges to overlap. `insert` copies `index..len` to `index + 1`, before `len` changes."
  - "`insert` may need room first: when `len == cap`, `grow`, as `push` does."
  - "`remove` reads the element out with `ptr::read` before the copy writes over its slot."
  - "`Vec::insert` and `Vec::remove` are the model: the check's tests compare `MyVec` with a `Vec` over 2000 random inserts and removes."
folder: /home/learner/lab/shiftvec
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shiftvec/Cargo.toml ]; then
    pkg /home/learner/lab/shiftvec
    cat > /home/learner/lab/shiftvec/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::alloc::{self, Layout};
  use std::mem;
  use std::ops::{Deref, DerefMut};
  use std::ptr::{self, NonNull};
  use std::slice;

  /// A growable array of `T`s on the heap.
  pub struct MyVec<T> {
      ptr: NonNull<T>,
      cap: usize,
      len: usize,
  }

  // SAFETY: a MyVec owns its Ts, so sending it sends them, and sharing it shares them
  unsafe impl<T: Send> Send for MyVec<T> {}
  // SAFETY: as for Send
  unsafe impl<T: Sync> Sync for MyVec<T> {}

  impl<T> MyVec<T> {
      /// An empty `MyVec`, which allocates nothing.
      pub fn new() -> Self {
          assert!(mem::size_of::<T>() != 0, "ZSTs aren't supported");
          MyVec {
              ptr: NonNull::dangling(),
              cap: 0,
              len: 0,
          }
      }

      /// The number of elements the allocation has room for.
      pub fn capacity(&self) -> usize {
          self.cap
      }

      /// Makes room for more elements: 4 the first time, then twice as many as before.
      fn grow(&mut self) {
          let new_cap = if self.cap == 0 { 4 } else { 2 * self.cap };
          let new_layout = Layout::array::<T>(new_cap).expect("Allocation too large");
          let new_ptr = if self.cap == 0 {
              // SAFETY: new_layout isn't zero-sized: T isn't, and new_cap is 4
              unsafe { alloc::alloc(new_layout) }
          } else {
              let old_layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with old_layout, and the new size isn't 0
              unsafe { alloc::realloc(self.ptr.as_ptr().cast(), old_layout, new_layout.size()) }
          };
          self.ptr = match NonNull::new(new_ptr.cast()) {
              Some(p) => p,
              None => alloc::handle_alloc_error(new_layout),
          };
          self.cap = new_cap;
      }

      /// Adds `elem` at the end.
      pub fn push(&mut self, elem: T) {
          if self.len == self.cap {
              self.grow();
          }
          // SAFETY: len < cap, so the slot is in the allocation, and it holds no value
          unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };
          self.len += 1;
      }

      /// Removes the last element and returns it, or `None` if there's none.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              None
          } else {
              self.len -= 1;
              // SAFETY: the slot at the new len holds a value, which len no longer counts, so
              // it's read out once
              Some(unsafe { ptr::read(self.ptr.as_ptr().add(self.len)) })
          }
      }

      /// Inserts `elem` at `index`, moving the elements after it one place right. Panics if
      /// `index` is greater than the length.
      pub fn insert(&mut self, index: usize, elem: T) {
          let _ = (index, elem);
          todo!()
      }

      /// Removes the element at `index` and returns it, moving the elements after it one place
      /// left. Panics if `index` isn't less than the length.
      pub fn remove(&mut self, index: usize) -> T {
          let _ = index;
          todo!()
      }
  }

  impl<T> Default for MyVec<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T> Drop for MyVec<T> {
      fn drop(&mut self) {
          if self.cap != 0 {
              while self.pop().is_some() {}
              let layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with this layout, and every element was dropped
              unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
          }
      }
  }

  impl<T> Deref for MyVec<T> {
      type Target = [T];

      fn deref(&self) -> &[T] {
          // SAFETY: ptr is non-null and aligned, even while it's dangling, and the first len
          // slots hold values
          unsafe { slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
      }
  }

  impl<T> DerefMut for MyVec<T> {
      fn deref_mut(&mut self) -> &mut [T] {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::MyVec;

      #[test]
      fn insert_and_remove() {
          let mut v = MyVec::new();
          for i in 0..10 {
              v.insert(i / 2, i.to_string());
          }
          assert_eq!(v.len(), 10);
          let mut removed = Vec::new();
          while !v.is_empty() {
              removed.push(v.remove(v.len() / 2));
          }
          assert_eq!(removed.len(), 10);
      }
  }
  RS
  fi
checks:
  - name: insert and remove work at any index, as Vec's do
    run: |
      sy-test /home/learner/lab/shiftvec <<'RS'
      use shiftvec::MyVec;

      fn words(v: &MyVec<String>) -> Vec<&str> {
          v.iter().map(String::as_str).collect()
      }

      #[test]
      fn insert_anywhere() {
          let mut v = MyVec::new();
          v.insert(0, "c".to_string());
          v.insert(0, "a".to_string());
          v.insert(1, "b".to_string());
          v.insert(3, "e".to_string());
          v.insert(3, "d".to_string());
          assert_eq!(words(&v), ["a", "b", "c", "d", "e"]);
      }

      #[test]
      fn remove_anywhere() {
          let mut v = MyVec::new();
          for w in ["a", "b", "c", "d", "e"] {
              v.push(w.to_string());
          }
          assert_eq!(v.remove(4), "e");
          assert_eq!(v.remove(0), "a");
          assert_eq!(v.remove(1), "c");
          assert_eq!(words(&v), ["b", "d"]);
      }

      #[test]
      fn same_as_std() {
          let mut mine = MyVec::new();
          let mut model = Vec::new();
          let mut x: u64 = 12345;
          for step in 0..2000 {
              x ^= x << 13;
              x ^= x >> 7;
              x ^= x << 17;
              let len = model.len();
              if len == 0 || x % 3 != 0 {
                  let at = (x as usize / 3) % (len + 1);
                  mine.insert(at, step.to_string());
                  model.insert(at, step.to_string());
              } else {
                  let at = (x as usize / 3) % len;
                  assert_eq!(mine.remove(at), model.remove(at));
              }
              assert_eq!(&mine[..], &model[..]);
          }
      }

      #[test]
      #[should_panic]
      fn insert_past_the_end() {
          let mut v: MyVec<u8> = MyVec::new();
          v.push(1);
          v.insert(2, 2);
      }

      #[test]
      #[should_panic]
      fn remove_past_the_end() {
          let mut v: MyVec<u8> = MyVec::new();
          v.push(1);
          v.remove(1);
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/shiftvec && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The elements move with ptr::copy
    run: grep -q -E '\bcopy\(|\.copy_to\(|\.copy_from\(' /home/learner/lab/shiftvec/src/lib.rs && echo yes
    expect: "yes"
  - name: No copy_nonoverlapping, for ranges that overlap
    run: grep -c 'nonoverlapping' /home/learner/lab/shiftvec/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/shiftvec
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/shiftvec
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::alloc::{self, Layout};
  use std::mem;
  use std::ops::{Deref, DerefMut};
  use std::ptr::{self, NonNull};
  use std::slice;

  /// A growable array of `T`s on the heap.
  pub struct MyVec<T> {
      ptr: NonNull<T>,
      cap: usize,
      len: usize,
  }

  // SAFETY: a MyVec owns its Ts, so sending it sends them, and sharing it shares them
  unsafe impl<T: Send> Send for MyVec<T> {}
  // SAFETY: as for Send
  unsafe impl<T: Sync> Sync for MyVec<T> {}

  impl<T> MyVec<T> {
      /// An empty `MyVec`, which allocates nothing.
      pub fn new() -> Self {
          assert!(mem::size_of::<T>() != 0, "ZSTs aren't supported");
          MyVec {
              ptr: NonNull::dangling(),
              cap: 0,
              len: 0,
          }
      }

      /// The number of elements the allocation has room for.
      pub fn capacity(&self) -> usize {
          self.cap
      }

      /// Makes room for more elements: 4 the first time, then twice as many as before.
      fn grow(&mut self) {
          let new_cap = if self.cap == 0 { 4 } else { 2 * self.cap };
          let new_layout = Layout::array::<T>(new_cap).expect("Allocation too large");
          let new_ptr = if self.cap == 0 {
              // SAFETY: new_layout isn't zero-sized: T isn't, and new_cap is 4
              unsafe { alloc::alloc(new_layout) }
          } else {
              let old_layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with old_layout, and the new size isn't 0
              unsafe { alloc::realloc(self.ptr.as_ptr().cast(), old_layout, new_layout.size()) }
          };
          self.ptr = match NonNull::new(new_ptr.cast()) {
              Some(p) => p,
              None => alloc::handle_alloc_error(new_layout),
          };
          self.cap = new_cap;
      }

      /// Adds `elem` at the end.
      pub fn push(&mut self, elem: T) {
          if self.len == self.cap {
              self.grow();
          }
          // SAFETY: len < cap, so the slot is in the allocation, and it holds no value
          unsafe { ptr::write(self.ptr.as_ptr().add(self.len), elem) };
          self.len += 1;
      }

      /// Removes the last element and returns it, or `None` if there's none.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              None
          } else {
              self.len -= 1;
              // SAFETY: the slot at the new len holds a value, which len no longer counts, so
              // it's read out once
              Some(unsafe { ptr::read(self.ptr.as_ptr().add(self.len)) })
          }
      }

      /// Inserts `elem` at `index`, moving the elements after it one place right. Panics if
      /// `index` is greater than the length.
      pub fn insert(&mut self, index: usize, elem: T) {
          assert!(index <= self.len, "index out of bounds");
          if self.len == self.cap {
              self.grow();
          }
          // SAFETY: len < cap, so index..len moved one place right is still in the allocation.
          // copy allows the two ranges to overlap, and the slot at index is then free to write
          unsafe {
              ptr::copy(
                  self.ptr.as_ptr().add(index),
                  self.ptr.as_ptr().add(index + 1),
                  self.len - index,
              );
              ptr::write(self.ptr.as_ptr().add(index), elem);
          }
          self.len += 1;
      }

      /// Removes the element at `index` and returns it, moving the elements after it one place
      /// left. Panics if `index` isn't less than the length.
      pub fn remove(&mut self, index: usize) -> T {
          assert!(index < self.len, "index out of bounds");
          self.len -= 1;
          // SAFETY: index was below the old len, so the slot holds a value, which is read out,
          // and the elements after it are moved one place left, over it
          unsafe {
              let result = ptr::read(self.ptr.as_ptr().add(index));
              ptr::copy(
                  self.ptr.as_ptr().add(index + 1),
                  self.ptr.as_ptr().add(index),
                  self.len - index,
              );
              result
          }
      }
  }

  impl<T> Default for MyVec<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T> Drop for MyVec<T> {
      fn drop(&mut self) {
          if self.cap != 0 {
              while self.pop().is_some() {}
              let layout = Layout::array::<T>(self.cap).unwrap();
              // SAFETY: ptr was allocated with this layout, and every element was dropped
              unsafe { alloc::dealloc(self.ptr.as_ptr().cast(), layout) };
          }
      }
  }

  impl<T> Deref for MyVec<T> {
      type Target = [T];

      fn deref(&self) -> &[T] {
          // SAFETY: ptr is non-null and aligned, even while it's dangling, and the first len
          // slots hold values
          unsafe { slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
      }
  }

  impl<T> DerefMut for MyVec<T> {
      fn deref_mut(&mut self) -> &mut [T] {
          // SAFETY: as in deref, and &mut self makes this the only access
          unsafe { slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::MyVec;

      #[test]
      fn insert_and_remove() {
          let mut v = MyVec::new();
          for i in 0..10 {
              v.insert(i / 2, i.to_string());
          }
          assert_eq!(v.len(), 10);
          let mut removed = Vec::new();
          while !v.is_empty() {
              removed.push(v.remove(v.len() / 2));
          }
          assert_eq!(removed.len(), 10);
      }
  }
  RS
  cargo build
```
