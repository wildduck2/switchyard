---
id: unsafe-core
title: "The unsafe core"
summary: "The same `Ring<T>`, with `Box<[Option<T>]>` replaced by one call to `alloc` and a `NonNull<T>`. The elements move in and out with `write` and `read`, `Drop` frees what it dropped, `Send` and `Sync` are argued for rather than inherited, and every `unsafe` block carries the part of the invariants that makes it sound. The eleven tests from lesson 1 are not touched, three more arrive, and Miri runs the lot — including once with the `dealloc` taken out, to see what it says."
minutes: 70
objectives:
  - "Replace a safe container with one allocation, a `Layout` and a `NonNull<T>`"
  - "Move values into and out of raw memory with `write` and `read`, and know why the bookkeeping is what keeps it sound"
  - "Write `Drop` for a structure that owns part of its allocation, and free with the layout it was made with"
  - "Reason about `Send` and `Sync` for a type holding a raw pointer, and write the `unsafe impl`s"
  - "Put a `SAFETY` comment on every unsafe block that names the invariant it leans on"
  - "Run the suite under Miri, and read what it says about a leak"
sources:
  - title: "std::alloc::alloc"
    url: https://doc.rust-lang.org/std/alloc/fn.alloc.html
  - title: "Layout::array"
    url: https://doc.rust-lang.org/std/alloc/struct.Layout.html#method.array
  - title: "std::ptr::NonNull"
    url: https://doc.rust-lang.org/std/ptr/struct.NonNull.html
  - title: "The Rustonomicon: deallocating"
    url: https://doc.rust-lang.org/nomicon/vec/vec-dealloc.html
  - title: "The Rustonomicon: Send and Sync"
    url: https://doc.rust-lang.org/nomicon/send-and-sync.html
  - title: "The Reference: behavior considered undefined"
    url: https://doc.rust-lang.org/reference/behavior-considered-undefined.html
  - title: "Miri"
    url: https://github.com/rust-lang/miri
---

## Four changes, and a list of things that must not change

The ring from the last lesson works. Nothing about it is slow, and nothing about it is wrong. What it is, is honest about a cost: a `Box<[Option<T>]>` spends `size_of::<Option<T>>()` bytes per slot instead of `size_of::<T>()`, and for a `T` with no spare bit pattern — a `u64`, a `usize`, an `f64` — that is an extra eight bytes per element and a branch on every read. A ring of a million `u64`s pays eight megabytes for information the three fields already have.

So the slots go, and four things change with them:

1. `slots: Box<[Option<T>]>` becomes `ptr: NonNull<T>` and `cap: usize`: one allocation asked for by hand, freed by hand.
2. Writing a slot becomes `write`, reading one becomes `read` — the raw pointer versions, which neither drop what was there nor mark what is gone.
3. `Drop` has to exist, because nothing else will drop the elements or hand the memory back.
4. `Send` and `Sync` stop arriving on their own, because a raw pointer is neither, and the right answer has to be written out as an `unsafe impl` with a reason.

And the list of what may not change, which is the whole reason the last lesson existed:

- The four invariants. Not one of them is relaxed. One of them stops being checkable, which is a different thing.
- Every public signature, including the panics and the `Err(value)` on a full ring.
- The eleven tests, the doc test, and `examples/window.rs`, all of them character for character.

That last point is worth being stubborn about. Any of those tests could be made to pass by editing the test. A suite that the implementation is allowed to edit measures nothing, and the only way to keep that honest is to not touch it — so this lesson adds three tests and changes none.

## The crate, with its documentation brought up to date

```console runnable
$ cat src/lib.rs
//! `ring`: a queue with a fixed capacity, built twice.
//!
//! This capstone builds one data structure, and the spec is in the first lesson: a first in, first
//! out queue that holds at most the number of elements it was made with and never allocates again.
//! The first lesson wrote it in safe Rust, with the slots as `Option<T>`. This one keeps every
//! signature and every test and replaces the inside with one allocation and one raw pointer — so
//! the rules the first lesson could assert are rules this code has to keep on its own.
#![warn(missing_docs)]
#![deny(unsafe_op_in_unsafe_fn)]
#![warn(clippy::undocumented_unsafe_blocks)]

pub mod ring;

pub use crate::ring::Ring;
```

- Only the prose changed: the crate is still four lines of code and three lints. The first lesson's text said it wrote the ring in safe Rust with `Option<T>` slots, which is now the history rather than the description, so it says that instead.
- `#![deny(unsafe_op_in_unsafe_fn)]` has nothing to do in this lesson either — it only bites inside an `unsafe fn`, and `Ring` has no public unsafe functions, because none of its methods can be misused. That is the point of the whole exercise: the unsafety is inside, and the API is safe. The lint is there for lesson 6, where `extern "C"` functions that take a pointer from C really are unsafe to call.
- `#![warn(clippy::undocumented_unsafe_blocks)]` becomes real work from here on. Every `unsafe` block below has a comment above it that starts with the word SAFETY, and with `-D warnings` on the clippy run, a block without one is a build failure. It is a lint that turns a habit into a rule.

## A pointer, a capacity, and the same two indices

```console runnable
$ cat src/ring.rs
//! The queue itself: one allocation, one pointer, and four invariants kept by hand.

use std::alloc::{self, Layout, handle_alloc_error};
use std::fmt;
use std::ptr::NonNull;

/// A queue with a fixed capacity, first in, first out
///
/// A ring holds at most `capacity` elements. [`push`](Ring::push) adds one at the back and gives it
/// back when there is no room; [`pop`](Ring::pop) takes the oldest. Neither allocates: the room is
/// asked for once, by [`with_capacity`](Ring::with_capacity), and the elements go round it.
///
/// ```
/// use ring::Ring;
///
/// let mut ring = Ring::with_capacity(2);
/// ring.push("first").unwrap();
/// ring.push("second").unwrap();
/// assert_eq!(ring.push("third"), Err("third"));
/// assert_eq!(ring.pop(), Some("first"));
/// ring.push("third").unwrap();
/// assert_eq!(ring.pop(), Some("second"));
/// assert_eq!(ring.pop(), Some("third"));
/// assert_eq!(ring.pop(), None);
/// ```
///
/// # Invariants
///
/// What every method may assume on the way in, and has to leave true on the way out:
///
/// 1. `ptr` points at an allocation of exactly `cap` elements of `T`, made by
///    [`with_capacity`](Ring::with_capacity) and freed only by `Drop`, and `cap` is at least 1.
/// 2. `len` is at most `cap`.
/// 3. `head` is a slot index, so it is less than `cap`.
/// 4. The `len` slots from `head` onwards, counting round, hold initialised elements this ring
///    owns. Every other slot holds memory nothing may read.
///
/// `check` asserts the first three. Nothing asserts the fourth: finding out whether a slot holds an
/// element would mean reading memory that may be uninitialised, which is the undefined behaviour
/// the invariant exists to prevent. Instead, every `unsafe` block below names the part of it that
/// makes that block sound.
pub struct Ring<T> {
    /// The allocation: room for exactly `cap` elements, made once and freed in `Drop`
    ptr: NonNull<T>,
    /// How many elements there is room for
    cap: usize,
    /// Which slot the oldest element is in
    head: usize,
    /// How many slots from `head` onwards hold an element
    len: usize,
}
```

- `ptr: NonNull<T>` is a raw pointer that is never null. Three things make it the right choice over `*mut T`. It documents the invariant that the pointer always points somewhere, so no method has to check. It lets the compiler use the null pattern as a niche, so `Option<Ring<T>>` is the same size as `Ring<T>`. And `NonNull` carries the pointer methods — `add`, `read`, `write`, `as_ref` — which keeps the casts in one place.
- What `NonNull` does *not* do is make anything safe. Every one of those methods is `unsafe`, for the same reasons the raw pointer version is. It is a promise about one thing, null, and about nothing else.
- `cap: usize` is a field now, because there is no slice to ask. It is the length of the allocation in elements, and it is the number `Drop` will need to reconstruct the layout — which is the first reason it has to be exactly right.
- `head` and `len` are unchanged. The three fields that held the structure together in safe code are the same three fields here, which is what made the first lesson's design worth doing carefully.
- There is no `#[derive(Debug)]` any more. The derive would have printed the pointer's address: a number that differs on every run, tells a reader nothing, and would make a test that prints a ring impossible to write. A hand-written `Debug` comes later in the file.
- Invariant 4 is the only one whose words changed, and the change is the whole lesson. It used to say that the slots outside the live region hold `None`. Now it says they hold memory nothing may read. The rule is the same shape — the live region is `len` slots from `head`, counting round — and the consequence of breaking it is no longer a surprising `None`: it is reading uninitialised memory, which has no defined behaviour at all.
- The sentence under the list says what replaces the assertion that used to check invariant 4: a `SAFETY` comment on every unsafe block naming the part of the invariant that block relies on. Those comments are not decoration. They are the proof, written in the only place it can be checked by a human — next to the code it is about.

## The implementation, with the unsafe parts named

```console runnable
$ sed -n '/^impl<T> Ring<T>/,$p' src/ring.rs
impl<T> Ring<T> {
    /// A queue with room for `capacity` elements
    ///
    /// # Panics
    ///
    /// If `capacity` is zero, if `T` has a size of zero, or if `capacity` elements of `T` could not
    /// fit in memory. An allocator that has no memory left is not a panic: it is
    /// `handle_alloc_error`, which is what the standard library's own collections do.
    pub fn with_capacity(capacity: usize) -> Ring<T> {
        assert!(capacity > 0, "a ring holds at least one element");
        assert!(size_of::<T>() > 0, "a ring holds elements with a size");
        let layout = Layout::array::<T>(capacity).expect("a capacity that fits in memory");
        // SAFETY: the layout is for at least one element of a type with a size, so its size is not
        // zero, which is the one thing `alloc` must not be asked for.
        let ptr = unsafe { alloc::alloc(layout) };
        let Some(ptr) = NonNull::new(ptr.cast::<T>()) else {
            handle_alloc_error(layout)
        };
        Ring {
            ptr,
            cap: capacity,
            head: 0,
            len: 0,
        }
    }

    /// How many elements it can hold
    pub fn capacity(&self) -> usize {
        self.cap
    }

    /// How many elements it holds
    pub fn len(&self) -> usize {
        self.len
    }

    /// Whether it holds nothing
    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    /// Whether there is no room for another element
    pub fn is_full(&self) -> bool {
        self.len == self.cap
    }

    /// The slot `steps` places after the head, counting round
    fn slot(&self, steps: usize) -> usize {
        (self.head + steps) % self.cap
    }

    /// Add an element at the back, or give it back when there is no room
    pub fn push(&mut self, value: T) -> Result<(), T> {
        if self.is_full() {
            return Err(value);
        }
        let back = self.slot(self.len);
        // SAFETY: `back` is below `cap`, so it is inside the allocation of invariant 1. The ring is
        // not full, so by invariant 4 that slot is outside the live region: nothing is overwritten,
        // and writing it makes the slot the element `len` says is there, one line later.
        unsafe { self.ptr.add(back).write(value) };
        self.len += 1;
        self.check();
        Ok(())
    }

    /// Take the oldest element, if there is one
    pub fn pop(&mut self) -> Option<T> {
        if self.is_empty() {
            return None;
        }
        // SAFETY: `head` is below `cap` by invariant 3, and the ring is not empty, so by invariant
        // 4 the head slot holds an initialised element this ring owns. `read` moves it out; the two
        // lines below take that slot out of the live region, so nobody reads it again.
        let value = unsafe { self.ptr.add(self.head).read() };
        self.head = self.slot(1);
        self.len -= 1;
        self.check();
        Some(value)
    }

    /// A look at the oldest element
    pub fn front(&self) -> Option<&T> {
        if self.is_empty() {
            return None;
        }
        // SAFETY: a ring that is not empty holds an initialised element in its head slot, by
        // invariants 3 and 4. The reference borrows `self`, so the allocation outlives it.
        Some(unsafe { self.ptr.add(self.head).as_ref() })
    }

    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        if self.is_empty() {
            return None;
        }
        // SAFETY: as in `front`, and the borrow is exclusive, so no other reference to this element
        // exists while this one does.
        Some(unsafe { self.ptr.add(self.head).as_mut() })
    }

    /// Drop every element, and keep the room
    pub fn clear(&mut self) {
        while self.pop().is_some() {}
    }

    /// The invariants that can still be asserted
    ///
    /// The first three are arithmetic about three fields, and they cost three comparisons in a
    /// debug build and nothing in a release build. The fourth is not here, and cannot be: a slot
    /// outside the live region holds uninitialised memory, and reading it to find out whether it is
    /// initialised is exactly what invariant 4 forbids. What takes its place is the `SAFETY` comment
    /// on every `unsafe` block, which says which part of invariant 4 that block relies on.
    fn check(&self) {
        debug_assert!(self.cap > 0, "a ring with no slots");
        debug_assert!(
            self.len <= self.cap,
            "len {} over the capacity {}",
            self.len,
            self.cap
        );
        debug_assert!(self.head < self.cap, "head {} is not a slot", self.head);
    }
}
```

The constructor is where the allocation is made, and it is four steps:

- `Layout::array::<T>(capacity)` works out how many bytes `capacity` elements of `T` need and what alignment they want. It returns a `Result`, because the multiplication can overflow — a capacity near `usize::MAX` for a type of more than one byte — and `expect` turns that into the panic the documentation promises. Writing the multiplication by hand is the classic way to introduce a soundness bug, so nobody does: `Layout::array` is the one correct answer.
- `alloc::alloc(layout)` asks the global allocator for the bytes. It is unsafe for exactly one reason — a layout of size zero is forbidden — and the `SAFETY` comment says why this layout cannot be one: the capacity is at least 1 and `T` has a size of at least 1, both of which were asserted two lines above. The assertions are not there to be nice to the caller; they are there to make this line sound.
- `alloc` returns a `*mut u8` that is null when the allocator failed. `NonNull::new` turns that into an `Option`, and `handle_alloc_error` is what the standard library's collections do with the `None`: it prints a message and aborts, because there is nothing useful a data structure can do when the machine is out of memory. It returns `!`, which is why it can stand as the body of a `let … else`.
- The bytes that come back are uninitialised, and that is fine. Nothing reads a slot until `push` has written it, and invariant 4 is the rule that guarantees that.

Then the four questions and the one piece of arithmetic:

- `capacity` reads the field instead of a slice length, and `is_full` compares against it. These two lines are the whole visible difference in the easy half of the API.
- `slot` is unchanged, and it is now load-bearing in a new way: it is the only thing standing between `push` and a write outside the allocation. A raw pointer has no bounds check, so a `slot` that returned `cap` would not panic — it would write into memory belonging to something else.

`push` and `pop` are the two lines of real unsafe work:

- `self.ptr.add(back)` offsets the pointer by `back` elements, and `write(value)` moves the value into that memory *without reading or dropping what was there*. That is exactly right here, because by invariant 4 there is nothing there — and it is exactly wrong if the slot is live, which is what the `SAFETY` comment has to rule out. In safe code `self.slots[back] = Some(value)` would have dropped the old element; the raw version cannot, because it does not know whether there is one.
- `read` is the mirror: it copies the element out of the slot and leaves the bytes behind, untouched and now meaningless. Nothing marks that slot as empty — there is no `None` to put there — so the only thing that stops a second read is the two lines underneath, which move `head` on and take one off `len`. If a panic happened between the `read` and those two lines, the ring would still think the element was live and would drop it a second time. Nothing between them can panic, which is a fact worth checking every time you write a pair like this.
- Both methods still call `check` before returning, and `check` is still cheap.

The two ways to look at the front changed shape:

- `front` needs an explicit `is_empty` test now. In the safe version the head slot held `None` on an empty ring and `as_ref` gave the right answer for free; here an empty ring's head slot holds uninitialised memory, and handing out a `&T` to it would be undefined behaviour of the most quietly destructive kind. The branch is the price of the eight bytes per slot.
- `NonNull::as_ref` and `NonNull::as_mut` are the unsafe way to turn a pointer into a reference. They promise, on your behalf, that the memory is initialised, that it stays valid for the whole lifetime of the reference, and — for `as_mut` — that no other reference to it exists. The first comes from invariant 4; the second from the borrow of `self`, which keeps the ring, and so the allocation, alive; the third from `&mut self`.
- `clear` is untouched, and it is now the only thing that drops elements on purpose, which makes it the half of `Drop` that already existed.

And `check` lost its loop:

- Three assertions, three fields, and a doc comment that says what is missing and why. This is the shape of a mature piece of unsafe code: the checkable part is checked, the uncheckable part is written down, and nobody pretends the second is the first.

## Debug, Drop, and the two unsafe impls

```console runnable
$ sed -n '/^impl<T> fmt::Debug/,$p' src/ring.rs
impl<T> fmt::Debug for Ring<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Ring")
            .field("capacity", &self.cap)
            .field("len", &self.len)
            .finish_non_exhaustive()
    }
}

impl<T> Drop for Ring<T> {
    fn drop(&mut self) {
        self.clear();
        let layout = Layout::array::<T>(self.cap).expect("the layout this ring was made with");
        // SAFETY: `clear` has just dropped every element, so nothing in the allocation is live. By
        // invariant 1 the pointer came from `alloc` with this same layout and has not been freed,
        // and `self` is being dropped, so nothing can reach it again.
        unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };
    }
}

// SAFETY: a `Ring<T>` owns its elements and hands out references to them only through `&self` and
// `&mut self`, so sending the ring to another thread sends the elements and nothing else. A raw
// pointer is not `Send` on its own, which is the only reason this line has to be written.
unsafe impl<T: Send> Send for Ring<T> {}

// SAFETY: `&Ring<T>` can only read elements — `front_mut` and `pop` both need `&mut self` — so
// sharing a ring between threads shares `&T`, which is what `T: Sync` allows.
unsafe impl<T: Sync> Sync for Ring<T> {}
```

- `Debug` is written by hand because the derive would have printed an address. `debug_struct` with `finish_non_exhaustive` prints the capacity, the length, and two dots for the rest, which is a line a person can read in a log and a line a test can compare against. It also makes a promise worth making: printing a ring never reads an element, so it cannot be the thing that trips over invariant 4.
- `Drop` is two steps in the only order that works. `clear` drops every live element, through `pop`, which already knows which slots are live. Then the allocation goes back with `dealloc`, using a layout rebuilt from `cap` — and that layout has to be *the same* layout the memory was asked for, or the allocator is being lied to. Freeing with a different size or alignment is undefined behaviour even when the numbers look harmless.
- Rebuilding the layout rather than storing it is the usual choice: a `Layout` is two words, `cap` is one, and the array layout for a given `T` and `cap` is a pure function. The `expect` cannot fire, because a layout this big was already built successfully in the constructor.
- Note what `Drop` does not do: it does not touch `head` or `len`, and it does not try to drop every slot. A ring of four holding two elements drops two. The two drop tests from lesson 1 are what say whether that is true.
- `unsafe impl<T: Send> Send for Ring<T> {}` is needed because the compiler stops inferring auto traits once a raw pointer is in the struct — deliberately, since a pointer could be shared with anything. The reason this ring is `Send` when `T` is: it owns its elements, it hands out references only through `&self` and `&mut self`, and moving it to another thread moves the elements with it. That is the whole argument, and the `SAFETY` comment is where it lives.
- `Sync` follows the same shape with one extra observation: everything that can change an element — `pop`, `front_mut`, `clear`, `push` — takes `&mut self`, so a shared `&Ring<T>` can only read, and sharing a reader across threads is exactly what `T: Sync` permits.
- Getting these two bounds wrong is one of the easiest ways to write a sound-looking library with a data race in it. `unsafe impl<T> Send for Ring<T> {}`, with no bound, would let a `Ring<Rc<..>>` cross threads and corrupt a reference count that was never meant to be shared. The bound is the proof.

## Three tests this lesson is allowed to add

```console runnable
$ sed -n '/fn the_debug_line_says_the_size_and_not_the_address/,$p' src/ring.rs
    fn the_debug_line_says_the_size_and_not_the_address() {
        let mut ring = Ring::with_capacity(4);
        ring.push(1).unwrap();
        ring.push(2).unwrap();
        assert_eq!(format!("{ring:?}"), "Ring { capacity: 4, len: 2, .. }");
    }

    #[test]
    fn a_ring_is_sendable_and_shareable_when_its_elements_are() {
        fn needs_send<T: Send>() {}
        fn needs_sync<T: Sync>() {}
        needs_send::<Ring<String>>();
        needs_sync::<Ring<String>>();
    }

    #[test]
    fn a_ring_can_be_drained_on_another_thread() {
        let mut ring = Ring::with_capacity(3);
        for word in ["one", "two", "three"] {
            ring.push(String::from(word)).unwrap();
        }
        let drained = std::thread::spawn(move || {
            let mut out = Vec::new();
            while let Some(word) = ring.pop() {
                out.push(word);
            }
            out
        })
        .join()
        .expect("the thread panicked");
        assert_eq!(drained, ["one", "two", "three"]);
    }
}
```

- `the_debug_line_says_the_size_and_not_the_address` pins the `Debug` output exactly. It is a test that would have been impossible with the derive, which is itself the argument for the hand-written impl.
- `a_ring_is_sendable_and_shareable_when_its_elements_are` is a compile-time test: two empty generic functions with a bound, called with `Ring<String>`. If the `unsafe impl`s were missing or wrong, this test would not compile — which means a mistake in the most dangerous two lines in the file is caught by `cargo test` rather than by a user.
- `a_ring_can_be_drained_on_another_thread` is the runtime half: a ring of three `String`s is moved into a thread, drained there, and the order checked after the join. It is the test that proves the compile-time one is about something real.
- All three are new. The eleven below them in the file are the eleven from lesson 1, and the next section is what says so.

## The suite, unchanged and passing

```console runnable
$ cargo test
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.86s
     Running unittests src/lib.rs (target/debug/deps/ring-af15c7e36da9ff59)

running 14 tests
test ring::tests::a_new_ring_is_empty_and_knows_its_room ... ok
test ring::tests::a_full_ring_gives_the_element_back ... ok
test ring::tests::a_ring_can_be_drained_on_another_thread ... ok
test ring::tests::a_ring_is_sendable_and_shareable_when_its_elements_are ... ok
test ring::tests::a_ring_that_went_round_many_times_keeps_its_order ... ok
test ring::tests::a_ring_with_no_room_is_refused - should panic ... ok
test ring::tests::a_ring_of_nothing_is_refused - should panic ... ok
test ring::tests::an_empty_ring_pops_nothing_however_often_it_is_asked ... ok
test ring::tests::clear_takes_the_elements_and_keeps_the_room ... ok
test ring::tests::the_debug_line_says_the_size_and_not_the_address ... ok
test ring::tests::the_elements_are_dropped_with_the_ring ... ok
test ring::tests::the_elements_go_round_the_slots ... ok
test ring::tests::the_front_is_the_oldest_element ... ok
test ring::tests::what_goes_in_comes_out_in_the_order_it_went ... ok

test result: ok. 14 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests ring

running 1 test
test src/ring.rs - ring::Ring (line 13) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.44s; merged doctests compilation took 0.43s
```

- Fourteen tests and one doc test. Eleven of the fourteen are the ones lesson 1 wrote, running against an implementation that shares no code with the one they were written for.
- The two drop tests are the interesting ones. `the_elements_are_dropped_with_the_ring` passes only because `Drop` exists and drops exactly the live elements; before `Drop` was written it reported one drop instead of four, which is what a leak looks like from inside a test.
- `a_ring_that_went_round_many_times_keeps_its_order` pushes a thousand elements through four slots. With raw pointers, an off-by-one in `slot` or in the `head` update is no longer a wrong answer — it is a write outside the allocation — and this is the test most likely to catch it.
- The doc test runs the session in the type's documentation, which is unchanged too. The documentation describing a different implementation would have been the subtlest kind of stale.

```console runnable
$ cargo run -q --example window | tail -3
 9 in: 4 of 4, oldest Some(6)
10 in: 4 of 4, oldest Some(7)
the last four: 7 8 9 10
```

- The example was not opened. The window still fills, still slides, and still drains in order.

## Miri

Passing tests are evidence, not proof. The suite exercises one path through the pointer arithmetic on one machine with one allocator; undefined behaviour is free to work perfectly today and to stop working when the optimiser, the allocator or the alignment changes. What closes that gap is an interpreter that runs the program under the rules rather than under the hardware.

```console runnable
$ cargo +nightly miri test ring::tests::the_elements 2>&1 | tail -14
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running unittests src/lib.rs (target/miri/aarch64-unknown-linux-gnu/debug/build/ring/ed76e5ce76dc8eb7/out/ring-ed76e5ce76dc8eb7)

running 2 tests
test ring::tests::the_elements_are_dropped_with_the_ring ... ok
test ring::tests::the_elements_go_round_the_slots ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 12 filtered out; finished in 0.26s
```

- `cargo +nightly miri test` builds the test binary for Miri's interpreter and runs it. It needs nightly because Miri ships with the nightly toolchain, and the sandbox already has one with the component installed — the module [[unsafe-rust]] used it to look at aliasing.
- What it checks is the part the compiler cannot: out-of-bounds pointer arithmetic, reads of uninitialised memory, misaligned accesses, double frees, use after free, data races, and leaks. Each of those is a thing this lesson's code could have got wrong and the tests could have missed.
- Two tests, a quarter of a second. That is not a suite you run once before release; it is a suite you run every time you touch the unsafe code. Lesson 5 runs all fourteen under both of Miri's aliasing models and adds the tests that only exist for unsafe code.

## What a missing dealloc looks like

A clean run says nothing unless you have seen a dirty one. So, with the `dealloc` line taken out of `Drop` and nothing else changed:

```console runnable
$ sed -n '/^impl<T> Drop/,/^}/p' src/ring.rs
impl<T> Drop for Ring<T> {
    fn drop(&mut self) {
        self.clear();
        let layout = Layout::array::<T>(self.cap).expect("the layout this ring was made with");
        // SAFETY: `clear` has just dropped every element, so nothing in the allocation is live. By
        // invariant 1 the pointer came from `alloc` with this same layout and has not been freed,
        // and `self` is being dropped, so nothing can reach it again.
        let _ = layout;
    }
}
$ cargo +nightly miri test ring::tests::the_elements_are_dropped_with_the_ring 2>&1 | grep -m 1 -A 12 'error: memory leaked'
error: memory leaked: alloc45582 (Rust heap, size: 32, align: 8), allocated here:
  --> src/ring.rs:67:28
   |
67 |         let ptr = unsafe { alloc::alloc(layout) };
   |                            ^^^^^^^^^^^^^^^^^^^^
   |
   = note: stack backtrace:
           0: ring::Ring::<ring::tests::Noisy>::with_capacity
               at src/ring.rs:67:28: 67:48
           1: ring::tests::the_elements_are_dropped_with_the_ring
               at src/ring.rs:320:24: 320:46
           2: ring::tests::the_elements_are_dropped_with_the_ring::{closure#0}
               at src/ring.rs:318:48: 318:48
$ cargo +nightly miri test ring::tests::the_elements_are_dropped_with_the_ring 2>&1 | tail -5
running 1 test
test ring::tests::the_elements_are_dropped_with_the_ring ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 13 filtered out; finished in 0.14s
```

- The suite still passes. Every test is about elements and order, and the memory the ring forgot to give back is not something a test can see — the process exits, the operating system takes the pages, and nobody notices. A long-running program that makes rings in a loop notices.
- Miri does. It names the allocation, gives its size and alignment, and points at the line that asked for it, which is the constructor. That is the most useful thing a leak report can say: not where the leak was noticed, but where the memory came from.
- The note about `-Zmiri-ignore-leaks` is Miri saying this check can be turned off. It is the right flag for a program that leaks on purpose — a global cache, an arena — and the wrong flag for a data structure.
- Putting the line back makes the test pass under Miri again, which is the only kind of before-and-after that counts.

## Clean, and the shape of the file

```console runnable
$ cargo clippy -q --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs examples/*.rs Cargo.toml
   14 src/lib.rs
  375 src/ring.rs
   24 examples/window.rs
    6 Cargo.toml
  419 total
```

- Clippy with `-D warnings` passes, and that now includes `undocumented_unsafe_blocks`: six unsafe blocks and two unsafe impls, each with its `SAFETY` comment. Taking any one of those comments out turns the lint into a build error, which is how a convention survives contact with a hurry.
- 419 lines against 335, for the same behaviour. Most of the 84 is the `SAFETY` comments and the two impls that used to be inferred. Unsafe code is bigger than safe code that does the same thing, and the difference is almost all prose.

## Where this leaves lesson 3

The ring now holds its elements in memory it manages. What it does not have is any way to look at more than one of them at a time: `front` is the only way in, and the only way to see the rest is to `pop` them, which takes them out.

That is what lesson 3 is for — `iter`, `iter_mut`, `into_iter`, and the traits that come with them. Every one of those walks the live region without taking anything out of it, which means every one of them is a set of references handed out from raw memory under the rules invariant 4 lays down. The `Option` is gone, so there is nothing to ask whether a slot is live; the iterator will have to carry the same two numbers `check` relies on, and prove the same thing in its own `SAFETY` comments.

## Check yourself

```quiz
id: why-nonnull
question: "The ring holds a `NonNull<T>` rather than a `*mut T`. What does that buy, beyond documentation?"
options:
  - text: "The null pointer becomes a niche, so `Option<Ring<T>>` is the same size as `Ring<T>` — and the pointer methods come with it, which keeps the casts in one place"
    correct: true
  - text: "`NonNull` checks for null on every use, so the methods are safe to call"
    why: "Every one of them is still `unsafe`. The non-null promise is made once, by whoever built the `NonNull`, and never checked again."
  - text: "It makes the pointer `Send`, which a `*mut T` is not"
    why: "Neither is `Send`. That is why the lesson has to write two `unsafe impl`s by hand."
explain: "`NonNull` is one invariant, stated in the type: never null. It changes the layout and the API surface, and it changes nothing at all about safety."
```

```quiz
id: read-then-bookkeep
question: "`pop` does `read` on the head slot and then moves `head` and `len`. Why does the order of those three lines matter?"
options:
  - text: "`read` copies the element out and leaves the bytes behind, so until `head` and `len` move, the ring still believes that slot is live — and would drop the same element a second time"
    correct: true
  - text: "It does not matter, because nothing else can run between them on one thread"
    why: "A panic can. Nothing between these lines panics, which is a thing to check rather than to assume — and the reason the order is still worth getting right."
  - text: "`read` requires the slot to be outside the live region, so the fields have to move first"
    why: "The opposite: `read` requires the slot to be live, so the fields have to move after. Moving them first would make the read itself unsound."
explain: "There is no `None` to leave behind any more. The two numbers are the only record of which slots hold elements, and the window between the move and the update is exactly where a double drop would come from."
```

```quiz
id: drop-the-live-ones
question: "`Drop` calls `clear` before `dealloc`. What would dropping every slot instead of the live ones do?"
options:
  - text: "It would run `T`'s destructor on uninitialised memory — undefined behaviour, and for a `T` holding a pointer, a free of whatever bytes happened to be there"
    correct: true
  - text: "It would drop some elements twice, which is wasteful but harmless for most types"
    why: "A double drop is never harmless: a `String` dropped twice frees the same buffer twice. But the slots outside the live region were never initialised at all, which is worse."
  - text: "Nothing, because a slot that was never written holds zeroes"
    why: "`alloc` does not zero anything. The bytes are whatever was in that memory before."
explain: "The live region is the only part of the allocation `Drop` may touch, and `clear` is the code that already knows where it is. Freeing memory is the easy half; dropping exactly the right elements is the half that needs the invariant."
```

```quiz
id: unsafe-send
question: "Why does `Send` need an `unsafe impl` here at all, when `Box<[Option<T>]>` gave it for nothing in lesson 1?"
options:
  - text: "A raw pointer is not `Send`, so the compiler stops inferring the auto traits — it cannot know whether the pointer is owned, shared, or pointing at something thread-bound"
    correct: true
  - text: "`unsafe impl` is needed because the struct contains an `unsafe fn`"
    why: "Nothing about a function's unsafety changes which auto traits a type gets. It is the raw pointer field that stops the inference."
  - text: "Auto traits are never inferred for generic types, so every generic struct needs the impls"
    why: "They are: lesson 1's ring was `Send` and `Sync` for free, and it was just as generic."
explain: "The compiler's rule is conservative because it has to be. A pointer in a struct could be a unique owner or a shared view into something another thread owns, and only the author knows which."
```

```quiz
id: layout-must-match
question: "`Drop` rebuilds the layout with `Layout::array::<T>(self.cap)` rather than storing the one the constructor used. What has to be true for that to be sound?"
options:
  - text: "`cap` has to be exactly the capacity the allocation was made with, because freeing with a layout that differs from the one allocated is undefined behaviour even when the sizes look close"
    correct: true
  - text: "Nothing: `dealloc` only needs the pointer, and the layout is a hint"
    why: "The layout is part of the contract. The allocator is allowed to use the size and alignment to decide which pool the memory came from."
  - text: "`T` has to be `Sized` and `Copy`, or the layout cannot be rebuilt"
    why: "`Sized` yes, and every `T` here is. `Copy` has nothing to do with the layout."
explain: "This is why `cap` never changes after the constructor. It is not only the capacity — it is half of the key the allocation has to be handed back with."
```

```quiz
id: miri-vs-tests
question: "The suite passed with the `dealloc` taken out, and Miri did not. What is the general lesson?"
options:
  - text: "Tests check behaviour the program is supposed to have; Miri checks rules the program is supposed to follow — and unsafe code can break the rules while behaving perfectly on the machine in front of you"
    correct: true
  - text: "The tests were not thorough enough, and a test that counted allocations would have caught it"
    why: "You could write one, with a custom global allocator. You cannot write one for misaligned reads, stale pointers or aliasing, which are the other things Miri sees."
  - text: "Miri is a stricter compiler, so code that passes it is guaranteed sound"
    why: "Miri sees what the program does on the paths it runs. It is evidence, not a proof — which is why lesson 5 cares about which tests exist, not only that Miri is clean."
explain: "A leak, an out-of-bounds read, a double drop and a data race can all pass a test suite on a Tuesday. Running the same suite under an interpreter that knows the rules is the cheapest way to find out whether you have been lucky."
```

## Your turn

```task
id: the-allocation
title: Ask for the room, and give it back
goal: |
  `~/lab/ring` holds this lesson's crate with two holes: the body of `with_capacity` is a `todo!`, and so is the body of `Drop::drop`. Thirteen of the fourteen tests fail — every one that makes a ring. Write both bodies.

  - `with_capacity` refuses a capacity of zero and a `T` with no size, builds the layout for `capacity` elements of `T`, asks the allocator for it, calls `handle_alloc_error` when the allocator says no, and returns a ring whose `head` and `len` are zero.
  - `drop` drops every element the ring still holds and then hands the allocation back with the layout it was made with.
  - Every `unsafe` block gets a comment that starts with the word SAFETY and says which invariant makes the block sound. `cargo clippy --all-targets -- -D warnings` is checking.
  - `cargo +nightly miri test --lib` passes, which is where a layout that does not match or an element that was never dropped shows up.
hints:
  - "`Layout::array::<T>(capacity)` is the layout of `capacity` elements, and it returns a `Result` because the multiplication can overflow."
  - "`alloc::alloc` gives a `*mut u8` that is null when there is no memory left; `NonNull::new(ptr.cast::<T>())` turns that into an `Option`, and `handle_alloc_error(layout)` returns `!`, so it can be the whole `else` of a `let … else`."
  - "The two assertions are not politeness: they are what makes the layout's size non-zero, which is the one thing `alloc` must not be asked for."
  - "`drop` has `clear` to do the first half, and the layout for the second half can be rebuilt from `self.cap` — which is why that field never changes."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-unsafe.sh
  ring_alloc_todo
checks:
  - name: the fourteen tests and the doc test pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn a_ring_with_no_room_is_refused' src/ring.rs && grep -q 'fn the_elements_are_dropped_with_the_ring' src/ring.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringa.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringa.test)"
      grep -c -E '^test result: ok\. (14|1) passed' /var/tmp/ringa.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: miri sees no leak and no layout it does not recognise
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/ringa.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringa.miri)"
      grep -c -E '^test result: ok\. 14 passed' /var/tmp/ringa.miri
    expect: |
      miri clean
      1
    timeout: 300
  - name: the lint is clean, and every unsafe block says why
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringa.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringa.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  make = [
      '        assert!(capacity > 0, "a ring holds at least one element");',
      '        assert!(size_of::<T>() > 0, "a ring holds elements with a size");',
      '        let layout = Layout::array::<T>(capacity).expect("a capacity that fits in memory");',
      '        // SAFETY: the layout is for at least one element of a type with a size, so its size',
      '        // is not zero, which is the one thing `alloc` must not be asked for.',
      '        let ptr = unsafe { alloc::alloc(layout) };',
      '        let Some(ptr) = NonNull::new(ptr.cast::<T>()) else {',
      '            handle_alloc_error(layout)',
      '        };',
      '        Ring {',
      '            ptr,',
      '            cap: capacity,',
      '            head: 0,',
      '            len: 0,',
      '        }',
  ]
  free = [
      '        self.clear();',
      '        let layout = Layout::array::<T>(self.cap).expect("the layout this ring was made with");',
      '        // SAFETY: `clear` has just dropped every element, so nothing in the allocation is',
      '        // live, and the pointer came from `alloc` with this same layout and was never freed.',
      '        unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };',
  ]
  t = t.replace('        todo!("ask for the room")', "\n".join(make))
  t = t.replace('        todo!("give the room back")', "\n".join(free))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-moves
title: In with write, out with read
goal: |
  The crate is whole again except for the two lines that touch the memory: `push` has its refusal and then a `todo!`, and `pop` has its `None` and then a `todo!`. Write both halves, with the `SAFETY` comment each one needs.

  - `push` works out the slot after the last element, moves the value into it without reading or dropping what was there, and then makes the length agree with what it just did.
  - `pop` moves the oldest element out of the head slot, then moves the head on and takes one off the length — in that order, and with nothing between them that could panic.
  - `check` is still called by both before they return.
  - `cargo +nightly miri test --lib` passes, and `cargo clippy --all-targets -- -D warnings` is clean, which includes a `SAFETY` comment above each `unsafe` block.
hints:
  - "`self.ptr.add(back)` is the slot's address, and `write(value)` moves the value in without touching what was there — which is right only because invariant 4 says that slot is not live."
  - "`read` is the other half: it copies the element out and leaves the bytes alone, so nothing marks the slot as empty except the two numbers you update next."
  - "Ask what would happen if the ring were dropped between the `read` and the update to `len`. That is the reason the order is what it is."
  - "The `SAFETY` comment is not decoration: with `-D warnings` and `clippy::undocumented_unsafe_blocks`, a block without one does not build."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-unsafe.sh
  ring_moves_todo
checks:
  - name: the fourteen tests and the doc test pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn the_elements_go_round_the_slots' src/ring.rs && grep -q 'fn a_ring_that_went_round_many_times_keeps_its_order' src/ring.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringv.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringv.test)"
      grep -c -E '^test result: ok\. (14|1) passed' /var/tmp/ringv.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: a window of four over ten elements
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo run -q --offline --example window > /var/tmp/ringv.win 2>&1 || echo "the example fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringv.win)"
      grep -c -E '^ [5-9] in: 4 of 4' /var/tmp/ringv.win
      sed -n '10p;11p' /var/tmp/ringv.win
    expect: |
      5
      10 in: 4 of 4, oldest Some(7)
      the last four: 7 8 9 10
    timeout: 300
  - name: miri and clippy both pass
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/ringv.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringv.miri)"
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringv.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringv.clippy)"
    expect: |
      miri clean
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  push = [
      '        let back = self.slot(self.len);',
      '        // SAFETY: `back` is below `cap`, so it is inside the allocation, and the ring is not',
      '        // full, so by invariant 4 that slot is not live: nothing is read and nothing dropped.',
      '        unsafe { self.ptr.add(back).write(value) };',
      '        self.len += 1;',
      '        self.check();',
      '        Ok(())',
  ]
  pop = [
      '        // SAFETY: `head` is below `cap`, and the ring is not empty, so by invariant 4 the head',
      '        // slot holds an initialised element. The two lines below take it out of the live region,',
      '        // and neither of them can panic in between.',
      '        let value = unsafe { self.ptr.add(self.head).read() };',
      '        self.head = self.slot(1);',
      '        self.len -= 1;',
      '        self.check();',
      '        Some(value)',
  ]
  t = t.replace('        todo!("write the element into the slot after the last one")', "\n".join(push))
  t = t.replace('        todo!("move the oldest element out of its slot")', "\n".join(pop))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```
