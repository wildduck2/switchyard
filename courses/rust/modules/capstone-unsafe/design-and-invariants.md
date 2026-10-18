---
id: design-and-invariants
title: "Design and invariants"
summary: "The last capstone builds one data structure twice. This lesson chooses it — a queue with a fixed capacity, holding its elements in a ring of slots — and writes it in safe Rust, with the four invariants spelled out in the type's own documentation and asserted by a private `check` that every method calls. Eleven tests, a doc test and an example come with it, and they are the tests the unsafe rewrite in the next lesson has to keep passing."
minutes: 55
objectives:
  - "Turn a spec into an API: what the structure holds, what it refuses, and what it leaves to the caller"
  - "Write the invariants of a data structure down where the next reader will find them"
  - "Hold the elements in a boxed slice of `Option<T>`, with a head and a length"
  - "Assert the invariants with `debug_assert` in a private `check`, and know which one dies next lesson"
  - "Build the test suite that the unsafe implementation will have to pass unchanged"
sources:
  - title: "The Rustonomicon: Working with Unsafe"
    url: https://doc.rust-lang.org/nomicon/working-with-unsafe.html
  - title: "The Rustonomicon: Implementing Vec"
    url: https://doc.rust-lang.org/nomicon/vec/vec.html
  - title: "std::collections::VecDeque"
    url: https://doc.rust-lang.org/std/collections/struct.VecDeque.html
  - title: "Vec::into_boxed_slice"
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.into_boxed_slice
  - title: "std::debug_assert"
    url: https://doc.rust-lang.org/std/macro.debug_assert.html
  - title: "clippy: undocumented_unsafe_blocks"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#undocumented_unsafe_blocks
  - title: "Rust API Guidelines: naming"
    url: https://rust-lang.github.io/api-guidelines/naming.html
---

## One structure, written twice

The capstone in [[capstone-async-service]] grew outwards: a protocol, then a server, then a log, then limits, then a shutdown, then a client. This one goes the other way. It builds one small thing, and then rebuilds its insides with raw pointers while the outside — the API, the tests, the example — stays exactly where it is.

The structure is a queue with a fixed capacity. You say how many elements it may hold when you make it, it never allocates again, and elements leave in the order they arrived. Inside, the elements live in a row of slots that the queue walks round and round, which is why it is called a ring.

Six lessons, in this order:

1. This one: the spec, the API, the invariants, and a safe implementation that satisfies them.
2. The same API over one allocation and one raw pointer, with the `Option` wrapper gone, `Drop` written by hand, and `Send` and `Sync` reasoned about rather than inherited.
3. A safe surface on top: iterators, `Extend`, `FromIterator`, `Index` — the parts of a collection that people expect and that the unsafe core makes possible.
4. An `Arc` of our own, built from atomics, so the ring can be shared between threads with a counter we wrote.
5. Miri over all of it, plus the tests that only exist for unsafe code: a panic in the middle of a push, a leak check, a stacked-borrows run.
6. A C header from `cbindgen` and a C program that drives the ring, which is where the shape of the API meets the shape of another language.

The reason the first lesson is safe code is not gentleness. It is that an unsafe rewrite needs something to be rewritten *from*: a set of tests that already pass, an API that is already pleasant, and a written-down list of what must stay true. Write the unsafe version first and you have no way to tell a bug in your pointer arithmetic from a bug in your design.

- The structure is deliberately small. Everything interesting in this capstone is in how the insides are built and proved, not in how clever the data structure is, and a ring buffer is the smallest structure that needs real pointer work: an allocation, an index that wraps, elements that are live in some slots and absent in others.
- It is also a structure the standard library has, in [`VecDeque`](https://doc.rust-lang.org/std/collections/struct.VecDeque.html) — a growable ring. Ours does not grow, which is the point: a fixed capacity is what makes the allocation a single `alloc` call in lesson 2 and what makes a ring useful in the places rings are used, like the last N log lines or a bounded channel.
- The module [[unsafe-rust]] already wrote a small `Vec` to learn `alloc`, `ptr::read` and `ptr::write`. That was an exercise with a known answer. This is the same machinery aimed at a structure nobody handed you the code for.

## The spec, in words

Before any code, the contract. A `Ring<T>` is:

- **Fixed in capacity.** `Ring::with_capacity(n)` makes room for `n` elements, and the capacity never changes afterwards. There is no `push` that grows it and no `reserve`.
- **First in, first out.** `push` adds at the back, `pop` takes from the front, and an element's place in the queue never changes while it waits.
- **Silent about memory after it is built.** One allocation in the constructor, none in `push`, none in `pop`, none in `clear`. This is the property that makes a ring the right structure for an audio callback or an interrupt handler, and it is a promise the implementation has to keep.
- **Honest when it is full.** `push` on a full ring does not overwrite the oldest element and does not panic. It gives the element back to the caller, as `Err(value)`, and leaves the ring alone.

That last one is the only interesting design decision in the list, so it is worth being explicit about why.

A ring buffer is used in two different ways. Some callers want a bounded queue: when it is full, the producer has to wait or give up, and losing an element would be a bug. Others want a window on a stream: the last four log lines, the last second of samples, and dropping the oldest is exactly what they asked for. A structure that picks one of those two behaviours is wrong for the other half of its users.

So `Ring` picks neither. `push` returns `Result<(), T>`, and a caller who wants the window behaviour writes `pop` before `push` themselves — three lines they can read, with the policy on their side of the wall. The example at the end of this lesson is those three lines.

- `Result<(), T>` as a return type looks odd until you notice what it has to carry. The failure here is not a message, it is the element: if `push` consumed the value and then refused it, the value would be gone, and `T` need not be `Clone`. Giving it back is the only way a caller can try again later or hand it somewhere else.
- There is no `Error` impl on that `T`, and there should not be — the `Err` side of a `Result` does not have to be an error type, only a value that says what went wrong. Here the value that went wrong is the value.
- Nothing in the spec says anything about threads. The ring is a plain data structure, and sharing it is lesson 4's problem; a `Ring<T>` is as `Send` as its `T` and no more.

## A crate with no dependencies

```console runnable
$ cargo new --lib ring
    Creating library `ring` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[dependencies]
$ cargo tree
ring v0.1.0 (/home/learner/lab/ring)
```

- `cargo new --lib ring` makes a library crate, so there is no `main` and nothing to run — the tests and the examples are how the code gets exercised. The note about the manifest keys is cargo being helpful on a fresh package; nothing in this lesson needs a key that is not already there.
- The manifest is as small as a manifest gets: a name, a version, an edition, and an empty `[dependencies]` table. It stays that way until lesson 6, where `cbindgen` arrives as a tool rather than as a dependency. An unsafe data structure that pulls in a crate to do its own job would be a strange thing to study.
- `cargo tree` printing one line is the proof. Everything from here on is this crate, the standard library, and the compiler.
- The package is called `ring`. There is a well-known cryptography crate with that name on crates.io; this one never leaves the sandbox, so the collision costs nothing, but it is the kind of thing to check before publishing — `cargo search` and a look at the registry take a minute.

```console runnable
$ cat src/lib.rs
//! `ring`: a queue with a fixed capacity, built twice.
//!
//! This capstone builds one data structure, and the spec is in the first lesson: a first in, first
//! out queue that holds at most the number of elements it was made with and never allocates again.
//! This lesson writes it in safe Rust, with the slots as `Option<T>`, and the lessons after it take
//! the `Option` away — one allocation, one pointer, and the invariants to keep by hand — while the
//! tests written here stay as they are.
#![warn(missing_docs)]
#![deny(unsafe_op_in_unsafe_fn)]
#![warn(clippy::undocumented_unsafe_blocks)]

pub mod ring;

pub use crate::ring::Ring;
```

Four lines of code and three lints. The code first:

- `pub mod ring;` puts the type in its own file, `src/ring.rs`, and `pub use crate::ring::Ring;` re-exports it at the crate root, so users write `ring::Ring` and not `ring::ring::Ring`. The standard library does exactly this: `Vec` lives in `std::vec::Vec` and is also in the prelude, and `VecDeque` lives in `std::collections::vec_deque::VecDeque` while everyone spells it `std::collections::VecDeque`. The module is where the code lives; the re-export is the name people use.
- Splitting a 300-line type into its own file this early is not ceremony. By lesson 4 there will be three files — the ring, the iterators, the hand-written `Arc` — and `src/lib.rs` will still be this short: the crate's documentation, its lints, and a list of what it is made of.

Now the lints, because each of the three is here for the unsafe lessons ahead:

- `#![warn(missing_docs)]` turns an undocumented public item into a warning. On a crate whose whole purpose is to present a safe face over unsafe internals, the documentation *is* the product: a caller who cannot read what `push` promises cannot use it safely. The warning is set on the crate, so it covers everything public, including the ones added in later lessons.
- `#![deny(unsafe_op_in_unsafe_fn)]` is the one that matters most. Before it existed, the body of an `unsafe fn` was itself an unsafe block, so a function that was unsafe to call could dereference a raw pointer anywhere inside without marking the spot. With this lint on, every unsafe operation needs its own `unsafe { … }` block even inside an `unsafe fn`, which turns the question from whether this function is unsafe into which four lines of it are. In edition 2024 the lint warns by default; `deny` makes it an error, which is where a rule you intend to follow belongs.
- `#![warn(clippy::undocumented_unsafe_blocks)]` asks for a comment above every `unsafe` block saying why it is sound. That comment is the whole argument of the next lesson — the invariants in this lesson's documentation are what those comments will point at. The lint is a clippy lint, so it only fires under `cargo clippy`, and it fires for nothing at all in this lesson, which has no unsafe blocks. It is on now so that the first unsafe block written in lesson 2 arrives with its reason attached rather than getting one later.

## The slots, the head and the length

```console runnable
$ cat src/ring.rs
//! The queue itself: what it holds, what must be true of it, and what it can do.

/// A queue with a fixed capacity, first in, first out
///
/// A ring holds at most `capacity` elements. [`push`](Ring::push) adds one at the back and gives it
/// back when there is no room; [`pop`](Ring::pop) takes the oldest. Neither allocates: the slots
/// are made once, by [`with_capacity`](Ring::with_capacity), and the elements go round them.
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
/// 1. `slots` has at least one slot, and how many it has never changes. That number is the
///    capacity.
/// 2. `len` is at most the capacity.
/// 3. `head` is a slot index, so it is less than the capacity.
/// 4. The elements are the `len` slots from `head` onwards, counting round: each of those holds
///    `Some`, and every other slot holds `None`.
///
/// `check` asserts all four in a debug build. The next lesson keeps the same four and can assert
/// only the first three, which is the whole difference between safe code and unsafe code.
#[derive(Debug)]
pub struct Ring<T> {
    /// The slots: exactly as many as the capacity, made once and never resized
    slots: Box<[Option<T>]>,
    /// Which slot the oldest element is in
    head: usize,
    /// How many slots from `head` onwards hold an element
    len: usize,
}
```

Three fields, and a doc comment longer than the struct. Both halves are worth going through.

- `slots: Box<[Option<T>]>` is a boxed slice: a pointer to exactly as many `Option<T>` as the capacity, with no spare room and no capacity field of its own. `Vec<Option<T>>` would work and would be one word bigger, and the extra word would be a lie — it is capacity, and this structure's capacity never changes. A boxed slice is also the closest safe thing to what lesson 2 does by hand: one allocation, a known length, freed once.
- `head: usize` is the slot the oldest element is in. Not a pointer, not an offset in bytes: an index into `slots`, which is the only thing that can be checked by `check` and the only thing that will still make sense when `slots` becomes a raw pointer.
- `len: usize` is how many elements are in the queue. The alternative design keeps a `tail` index instead, and then a ring with `head == tail` is either empty or completely full and there is no way to tell which — the classic fix is to waste one slot so that full means one short of the head. Keeping a length instead costs the same word of memory, uses every slot, and makes `is_empty` and `is_full` one comparison each. The cost is that `push` and `pop` both have to maintain two fields, which is what `check` is for.
- `#[derive(Debug)]` is there because a structure you cannot print is a structure you cannot debug, and because `assert_eq!` on a `Ring` in a test needs it. It requires `T: Debug` to print, which the derive handles by putting that bound on the generated impl only.
- The field comments are doc comments on private fields. They do not show up in the public documentation at all, which is exactly where they belong: they are for the next person inside this file, and that person is the one who will break an invariant.

The doc comment on the type does three things, in the order a reader needs them.

- It says what the thing is in one line, then what the two main methods do, then the one performance promise — no allocation after the constructor. A reader who stops after the first paragraph has the right model.
- The doc test is a session: fill a ring of two, watch the third push come back as `Err`, pop one, push the one that was refused, and drain it. It is the smallest complete story the type has, and `cargo test` runs it, so the example in the documentation cannot go stale. The equality on `Err("third")` is the element coming back unharmed, the property the spec section argued for.
- Then the invariants, numbered, in a section of their own.

## The four invariants

The numbered list is the heart of this lesson, so read it again on its own:

1. `slots` has at least one slot, and how many it has never changes. That number is the capacity.
2. `len` is at most the capacity.
3. `head` is a slot index, so it is less than the capacity.
4. The elements are the `len` slots from `head` onwards, counting round: each of those holds `Some`, and every other slot holds `None`.

An invariant is a sentence that is true of every `Ring` a caller can ever observe. Methods are allowed to break them in the middle — `push` has a moment where the slot is filled and `len` has not caught up yet — and are not allowed to return with one broken.

- Invariant 1 is about the allocation: it never moves, never grows, never shrinks. In this lesson `Box<[Option<T>]>` enforces it for free; in the next one it is a `NonNull<T>` and a `cap` field, and the invariant is the reason nothing but the constructor and `Drop` may touch them.
- Invariant 2 is what makes `is_full` meaningful and `len` trustworthy. Break it and `check`'s own loop walks off the end.
- Invariant 3 is what makes `self.slots[self.head]` a valid index. In lesson 2 that same expression becomes a pointer offset, and this invariant is the difference between reading your own allocation and reading whatever is next to it.
- Invariant 4 is the one that ties the three fields to the elements, and the only one that talks about the contents of the slots. It says the live region is a contiguous run — wrapping once at most — and that the rest of the ring is empty. Every method's correctness is some restatement of it: `pop` can `unwrap` the head slot because invariant 4 promises something is there.

Invariant 4 is also the one the next lesson cannot check. With `Box<[Option<T>]>`, asking whether a slot holds an element is reading a discriminant — safe, cheap, and allowed on every slot. With a raw allocation there is no discriminant: a slot outside the live region holds uninitialised memory, and reading it to find out whether it is initialised is exactly the thing that is undefined behaviour. The invariant stays; the assertion goes. That is what people mean when they say unsafe code has to *maintain* invariants the compiler can no longer *verify*.

- This is the most useful thing to take from the lesson, so it is worth saying plainly: safe code is code where the compiler and the runtime can still check your bookkeeping. Unsafe code is code where the bookkeeping is the same and the checks are gone. The work of writing sound unsafe code is almost entirely the work of writing the invariants down first.
- The documentation says all four live in the public docs, even though two of the three fields they mention are private. That is a deliberate choice for a teaching crate and a defensible one for any crate: the invariants are the contract a contributor needs, and `cargo doc` is where they will look.

Three fields against six slots, with the four invariants under them and the one the next lesson will no longer be able to assert:

```diagram ring-slots
A ring of six slots holding three elements from head onwards, and the invariant that stops being checkable once the Option goes.
```

## Making one, and asking about it

```console runnable
$ sed -n '/^impl<T> Ring<T>/,$p' src/ring.rs
impl<T> Ring<T> {
    /// A queue with room for `capacity` elements
    ///
    /// # Panics
    ///
    /// If `capacity` is zero, or if `T` has a size of zero. A queue that can hold nothing has no
    /// use, and the allocation the next lesson makes cannot be asked for either of them.
    pub fn with_capacity(capacity: usize) -> Ring<T> {
        assert!(capacity > 0, "a ring holds at least one element");
        assert!(size_of::<T>() > 0, "a ring holds elements with a size");
        let mut slots = Vec::with_capacity(capacity);
        slots.resize_with(capacity, || None);
        Ring {
            slots: slots.into_boxed_slice(),
            head: 0,
            len: 0,
        }
    }

    /// How many elements it can hold
    pub fn capacity(&self) -> usize {
        self.slots.len()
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
        self.len == self.capacity()
    }

    /// The slot `steps` places after the head, counting round
    fn slot(&self, steps: usize) -> usize {
        (self.head + steps) % self.capacity()
    }

    /// Add an element at the back, or give it back when there is no room
    pub fn push(&mut self, value: T) -> Result<(), T> {
        if self.is_full() {
            return Err(value);
        }
        let back = self.slot(self.len);
        self.slots[back] = Some(value);
        self.len += 1;
        self.check();
        Ok(())
    }

    /// Take the oldest element, if there is one
    pub fn pop(&mut self) -> Option<T> {
        if self.is_empty() {
            return None;
        }
        let value = self.slots[self.head]
            .take()
            .expect("a slot inside the queue holds an element");
        self.head = self.slot(1);
        self.len -= 1;
        self.check();
        Some(value)
    }

    /// A look at the oldest element
    pub fn front(&self) -> Option<&T> {
        self.slots[self.head].as_ref()
    }

    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        self.slots[self.head].as_mut()
    }

    /// Drop every element, and keep the room
    pub fn clear(&mut self) {
        while self.pop().is_some() {}
    }

    /// The invariants, asserted in a debug build
    ///
    /// `debug_assert` compiles to nothing with assertions off, which is where a check per `push`
    /// belongs: the tests, the examples and `cargo run` are debug builds, and that is where a
    /// broken invariant is worth the time it costs to find.
    fn check(&self) {
        debug_assert!(self.capacity() > 0, "a ring with no slots");
        debug_assert!(
            self.len <= self.capacity(),
            "len {} over the capacity {}",
            self.len,
            self.capacity()
        );
        debug_assert!(
            self.head < self.capacity(),
            "head {} is not a slot",
            self.head
        );
        for (i, slot) in self.slots.iter().enumerate() {
            let inside = (0..self.len).any(|steps| self.slot(steps) == i);
            debug_assert_eq!(slot.is_some(), inside, "slot {i} is on the wrong side");
        }
    }
}
```

The constructor, four questions, one helper, the two methods that do the work, two ways to look at the front, a `clear`, and `check`. Taken in order:

- `with_capacity` is the name the API guidelines ask for — `Vec`, `String` and `HashMap` all have one, and a reader who sees it knows the number is a capacity and not a length. There is no `new`, because a `Ring::new()` would have to invent a capacity, and a ring's capacity is the one thing the caller must decide.
- The two assertions are the only panics in the type. A capacity of zero is refused because every method below would need a sentence about it — `is_full` on a ring of zero is `true` and `is_empty` is also `true` — and because a queue that can hold nothing is a programming mistake rather than a runtime condition. The panic documents itself in a `# Panics` section, which is the convention every function that can panic should follow.
- A `T` with a size of zero is refused for a reason that belongs to the next lesson: `std::alloc::alloc` must not be called with a layout of size zero, and a `Ring<()>` would ask for exactly that. `Vec` handles zero-sized types by never allocating and keeping a dangling pointer, which is clever and costs a branch in every method. This ring refuses them in the constructor instead, in one line, and says so in its documentation. Choosing the smaller promise is a real design option, and the time to take it is before the code exists.
- `Vec::with_capacity` followed by `resize_with(capacity, || None)` fills the slots with `None`, and `into_boxed_slice` hands over the allocation without copying it — the `Vec` has exactly `capacity` elements, so there is no spare room to trim. `resize_with` takes a closure rather than a value because `Option<T>` is only `Clone` when `T` is, and a closure that returns `None` needs nothing from `T` at all. That is the detail that keeps `Ring<T>` working for a `T` that cannot be cloned.
- `capacity` reads `self.slots.len()` rather than keeping a field, because the boxed slice already knows. In lesson 2 it becomes a field, and this method is where that change hides.
- `len`, `is_empty` and `is_full` are one line each. `is_empty` exists because clippy asks for it next to `len`, and because `!ring.is_empty()` reads worse than every alternative. `is_full` is the question a caller asks before a push they do not want refused.
- `slot(&self, steps)` is the only arithmetic in the type: the head plus a number of steps, modulo the capacity. Every wrap in the structure goes through this one private method, so there is exactly one line to get right and exactly one line to change when the modulo becomes a branch for speed. `push` uses `self.slot(self.len)` for the back of the queue and `pop` uses `self.slot(1)` for the next head.

`push` and `pop` are where the invariants are earned:

- `push` refuses first: if the ring is full the element goes straight back to the caller, before a slot is touched, so a refused push leaves the ring byte for byte as it was. Then the back slot is computed, filled, and `len` grows by one. The order matters only to the reader — nothing between those two lines can fail — but writing the field update after the slot write is the habit that keeps unsafe code sound later, where an early return in the middle would leave a slot initialised that `len` says is empty.
- `pop` answers `None` on an empty ring, then takes the element out of the head slot with `Option::take`, which replaces it with `None` and hands back what was there. That `take` is what keeps invariant 4 true: a slot that has been popped is empty, not stale. Then the head moves on one place and the length shrinks.
- The `expect` in `pop` is a sentence about an invariant, not an error message. By invariant 4, the head slot of a non-empty ring holds `Some`, so this is unreachable — and the message says which rule makes it unreachable, which is what the reader needs when it fires anyway. In lesson 2 this `expect` becomes an `unsafe` block with a comment that says the same thing in the same words.
- `front` and `front_mut` are `as_ref` and `as_mut` on the head slot, and they lean on invariant 4 twice: on a non-empty ring the head slot holds the oldest element, and on an empty ring it holds `None`, so the same line gives the right answer either way without asking `is_empty`. That is pleasant, and it is also a trap worth naming: it only works because the fourth invariant is airtight. A ring that left a stale `Some` behind after a pop would have `front` lying about an element that is no longer in the queue.
- `clear` pops until there is nothing left, which drops each element and leaves `len` at zero with the slots empty. Written that way it costs one `check` per element, which is nothing in a debug build and nothing at all in a release build; written as a loop over the slots it would be faster and would have to re-establish the invariants itself. The slow, obvious version is the right first version.

## check, and the assertions that cost nothing in release

The last method is the one that makes the invariants more than a comment:

- `debug_assert` is `assert` in a debug build and nothing at all in a release build, because it compiles under `cfg(debug_assertions)`. That is what makes a check per `push` affordable: the tests, the examples, `cargo run` and a development build all check every call, and the shipped library does not pay for any of it. The standard library is full of these — `Vec`'s own indexing checks are a different mechanism, but the slice internals use `debug_assert` the same way.
- The first three assertions are the three scalar invariants, each with a message that prints the numbers involved. A failed assertion that says only that an assertion failed sends you to the debugger; one that says the length and the capacity usually tells you the bug on the spot.
- The fourth is the loop, and it is the expensive one: for every slot, work out whether that slot is inside the live region, and insist that the slot holds an element exactly when it does. `(0..self.len).any(|steps| self.slot(steps) == i)` is a linear scan inside a loop over the slots, so `check` is quadratic in the capacity — which would be absurd in a release build and is fine in a debug build where rings are small and bugs are expensive. When it is not fine, the same test can be written with two comparisons and a wrap; the clear version comes first.
- `debug_assert_eq!` rather than `debug_assert!` so that a failure prints both sides. Comparing `slot.is_some()` with a boolean gives a message that names the slot and shows which way round it went wrong.
- Every method that changes a field calls `check` before it returns, and no method that only reads does. `with_capacity` does not call it either, which is a small hole: the constructor's own two assertions already cover invariant 1, and `head` and `len` are literals there.

## The tests the next lesson inherits

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/ring.rs
#[cfg(test)]
mod tests {
    use super::Ring;
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };

    /// A value that counts its own drop, for the tests that are about dropping
    #[derive(Debug)]
    struct Noisy(Arc<AtomicUsize>);

    impl Drop for Noisy {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::Relaxed);
        }
    }

    #[test]
    fn a_new_ring_is_empty_and_knows_its_room() {
        let ring: Ring<i32> = Ring::with_capacity(4);
        assert_eq!(ring.capacity(), 4);
        assert_eq!(ring.len(), 0);
        assert!(ring.is_empty());
        assert!(!ring.is_full());
    }

    #[test]
    fn what_goes_in_comes_out_in_the_order_it_went() {
        let mut ring = Ring::with_capacity(3);
        for n in 1..=3 {
            assert_eq!(ring.push(n), Ok(()));
        }
        assert!(ring.is_full());
        assert_eq!(ring.len(), 3);
        assert_eq!(ring.pop(), Some(1));
        assert_eq!(ring.pop(), Some(2));
        assert_eq!(ring.pop(), Some(3));
        assert_eq!(ring.pop(), None);
    }

    #[test]
    fn a_full_ring_gives_the_element_back() {
        let mut ring = Ring::with_capacity(1);
        ring.push("first").unwrap();
        assert_eq!(ring.push("second"), Err("second"));
        assert_eq!(ring.len(), 1);
        assert_eq!(ring.pop(), Some("first"));
        ring.push("second").unwrap();
        assert_eq!(ring.pop(), Some("second"));
    }

    #[test]
    fn the_elements_go_round_the_slots() {
        let mut ring = Ring::with_capacity(3);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        assert_eq!(ring.pop(), Some(1));
        ring.push(4).unwrap();
        assert_eq!(ring.pop(), Some(2));
        assert_eq!(ring.pop(), Some(3));
        assert_eq!(ring.pop(), Some(4));
    }

    #[test]
    fn a_ring_that_went_round_many_times_keeps_its_order() {
        let mut ring = Ring::with_capacity(4);
        for n in 0..1000 {
            ring.push(n).unwrap();
            if ring.is_full() {
                assert_eq!(ring.pop(), Some(n - 3));
            }
        }
    }

    #[test]
    fn the_front_is_the_oldest_element() {
        let mut ring = Ring::with_capacity(2);
        assert_eq!(ring.front(), None);
        ring.push(String::from("first")).unwrap();
        ring.push(String::from("second")).unwrap();
        assert_eq!(ring.front().map(String::as_str), Some("first"));
        ring.front_mut().unwrap().push_str(" again");
        assert_eq!(ring.pop(), Some(String::from("first again")));
        assert_eq!(ring.front().map(String::as_str), Some("second"));
    }

    #[test]
    fn an_empty_ring_pops_nothing_however_often_it_is_asked() {
        let mut ring: Ring<i32> = Ring::with_capacity(2);
        assert_eq!(ring.pop(), None);
        assert_eq!(ring.pop(), None);
        ring.push(1).unwrap();
        assert_eq!(ring.pop(), Some(1));
        assert_eq!(ring.pop(), None);
    }

    #[test]
    fn clear_takes_the_elements_and_keeps_the_room() {
        let drops = Arc::new(AtomicUsize::new(0));
        let mut ring = Ring::with_capacity(3);
        for _ in 0..3 {
            ring.push(Noisy(Arc::clone(&drops))).unwrap();
        }
        ring.clear();
        assert_eq!(drops.load(Ordering::Relaxed), 3);
        assert!(ring.is_empty());
        assert_eq!(ring.capacity(), 3);
    }

    #[test]
    fn the_elements_are_dropped_with_the_ring() {
        let drops = Arc::new(AtomicUsize::new(0));
        let mut ring = Ring::with_capacity(4);
        for _ in 0..4 {
            ring.push(Noisy(Arc::clone(&drops))).unwrap();
        }
        drop(ring.pop());
        assert_eq!(drops.load(Ordering::Relaxed), 1);
        drop(ring);
        assert_eq!(drops.load(Ordering::Relaxed), 4);
    }

    #[test]
    #[should_panic(expected = "a ring holds at least one element")]
    fn a_ring_with_no_room_is_refused() {
        let _: Ring<i32> = Ring::with_capacity(0);
    }

    #[test]
    #[should_panic(expected = "a ring holds elements with a size")]
    fn a_ring_of_nothing_is_refused() {
        let _: Ring<()> = Ring::with_capacity(4);
    }
}
```

Eleven tests, and the point of every one of them is that lesson 2 will not be allowed to change them.

- `Noisy` is a value that counts its own drop, through a shared `Arc<AtomicUsize>`. There is no other way to test that a structure drops what it holds: dropping is something that happens *to* a value, so the value has to be the witness. `Ordering::Relaxed` is enough because the test reads the counter after the drops have happened, on the same thread, with no other synchronisation in question — the module [[concurrency]] is where the stronger orderings earn their keep.
- `a_new_ring_is_empty_and_knows_its_room` pins the constructor's four answers. It also fixes the type with a turbofish-free annotation, `let ring: Ring<i32>`, because nothing in the test gives the compiler a `T` to infer.
- `what_goes_in_comes_out_in_the_order_it_went` is the FIFO promise, and `the_elements_go_round_the_slots` is the wrap: fill a ring of three, pop one, push a fourth into the slot that just emptied, and insist the order is still 2, 3, 4. That one test is the reason `slot` exists.
- `a_full_ring_gives_the_element_back` checks the refusal, and that the ring is unchanged after it, and that the refused element can be pushed once there is room.
- `a_ring_that_went_round_many_times_keeps_its_order` pushes a thousand elements through a ring of four, popping whenever it fills, and asserts each popped value is the one from four pushes ago. It is the test that catches an off-by-one in the wrap that the small tests miss, and it runs in microseconds.
- `the_front_is_the_oldest_element` uses `String` on purpose: it checks `front` on an empty ring, then `front_mut` by appending to the element in place, then pops it and sees the change. A ring of `i32` could not tell you whether `front_mut` handed back a reference into the slot or a copy.
- `an_empty_ring_pops_nothing_however_often_it_is_asked` is the boring one that matters: popping an empty ring twice is not a crash, and the ring still works afterwards.
- `clear_takes_the_elements_and_keeps_the_room` and `the_elements_are_dropped_with_the_ring` are the two drop tests. The first says `clear` drops all three and keeps the capacity; the second drops one element through `pop`, checks the count is one, then drops the whole ring and checks the count is four. In this lesson both pass for free, because `Box<[Option<T>]>` drops its elements for us. In the next one they are the tests that fail until `Drop` is written by hand, and they are the reason a leak or a double free shows up as a failing test rather than as a strange number in Valgrind.
- The two `#[should_panic]` tests pin the constructor's refusals: a capacity of zero and a `T` with no size. `expected` is given for both, so a panic for some other reason does not count as a pass.

```console runnable
$ cargo test
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.57s
     Running unittests src/lib.rs (target/debug/deps/ring-af15c7e36da9ff59)

running 11 tests
test ring::tests::a_full_ring_gives_the_element_back ... ok
test ring::tests::a_new_ring_is_empty_and_knows_its_room ... ok
test ring::tests::a_ring_of_nothing_is_refused - should panic ... ok
test ring::tests::a_ring_with_no_room_is_refused - should panic ... ok
test ring::tests::an_empty_ring_pops_nothing_however_often_it_is_asked ... ok
test ring::tests::clear_takes_the_elements_and_keeps_the_room ... ok
test ring::tests::the_elements_are_dropped_with_the_ring ... ok
test ring::tests::the_elements_go_round_the_slots ... ok
test ring::tests::the_front_is_the_oldest_element ... ok
test ring::tests::a_ring_that_went_round_many_times_keeps_its_order ... ok
test ring::tests::what_goes_in_comes_out_in_the_order_it_went ... ok

test result: ok. 11 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests ring

running 1 test
test src/ring.rs - ring::Ring (line 9) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.27s; merged doctests compilation took 0.27s
```

- Eleven unit tests and one doc test, in under a second. The two `- should panic` suffixes in the list are the test harness saying it ran a test that was supposed to panic and it did.
- `cargo test` on a library crate runs three things: the unit tests compiled into the library with `cfg(test)`, every integration test under `tests/` — there are none yet — and every code block in the documentation. The doc test here is the session from the type's own comment, which means the first thing a reader of the docs sees is also a thing CI runs.
- Lesson 5 runs this same suite under Miri, where it takes rather longer than a second, and the whole reason it can is that none of these tests ask about anything but behaviour. No test looks at a field, counts an allocation, or knows what shape the inside has. A test that did would be a test the unsafe rewrite has to rewrite, and a test the rewrite can edit is a test that proves nothing.

## A window, in the caller's three lines

```console runnable
$ cat examples/window.rs
//! The last few of something: a ring as a window, with the caller deciding what a full one means.

use ring::Ring;

fn main() {
    let mut window = Ring::with_capacity(4);
    for n in 1..=10 {
        if window.push(n).is_err() {
            window.pop();
            window.push(n).expect("a pop made room");
        }
        println!(
            "{n:>2} in: {} of {}, oldest {:?}",
            window.len(),
            window.capacity(),
            window.front()
        );
    }
    print!("the last four:");
    while let Some(n) = window.pop() {
        print!(" {n}");
    }
    println!();
}
$ cargo run -q --example window
 1 in: 1 of 4, oldest Some(1)
 2 in: 2 of 4, oldest Some(1)
 3 in: 3 of 4, oldest Some(1)
 4 in: 4 of 4, oldest Some(1)
 5 in: 4 of 4, oldest Some(2)
 6 in: 4 of 4, oldest Some(3)
 7 in: 4 of 4, oldest Some(4)
 8 in: 4 of 4, oldest Some(5)
 9 in: 4 of 4, oldest Some(6)
10 in: 4 of 4, oldest Some(7)
the last four: 7 8 9 10
```

- `examples/window.rs` is a file in the `examples/` directory, which cargo builds as its own binary and `cargo run --example window` runs. It gets no special treatment from the test harness, but `cargo clippy --all-targets` lints it and `cargo build --all-targets` compiles it, so an example that stops compiling is caught like anything else.
- The three lines in question are the `if`: when `push` comes back with an error, pop the oldest and push again. That is the overwrite policy — the one the spec refused to choose — written out by the caller who wants it, in the place where the decision belongs. A different caller, like a bounded work queue, writes `return Err(..)` there instead and nothing in the ring has to know.
- `window.push(n).expect("a pop made room")` is the second push, and the `expect` is a claim about the line above it: a ring that just had something popped from it has room. If that line ever panics, the bug is in the ring, not in the example.
- The output is the shape of a window. The first four lines fill it, and from the fifth on the length stays at four while the oldest element walks forward one per line — 1, then 2, 3, 4, 5, 6, 7. The drain at the end prints 7, 8, 9, 10: the last four of the ten, in the order they arrived.
- `{n:>2}` right-aligns the counter in two columns so the ten lines line up, and `{:?}` prints the `Option<&i32>` that `front` returns. Printing the whole window is not possible yet — there is no iterator until lesson 3 — so the example drains it with `pop` instead, which is also a fair test that the elements left are the ones that should be.

## Clean, by the standards the module will hold

```console runnable
$ cargo clippy -q --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs examples/*.rs Cargo.toml
   14 src/lib.rs
  291 src/ring.rs
   24 examples/window.rs
    6 Cargo.toml
  335 total
```

- `cargo clippy --all-targets -- -D warnings` covers the library, its tests and the example, and treats every warning as an error — including `missing_docs`, which is why every public item above has a doc comment, and every private field has one too. The sandbox has `sy-lint` for exactly this pair of commands; running them by hand is the same thing.
- `cargo fmt --check` passes because every line in this lesson came out of `rustfmt` in the first place. That is also why the long `debug_assert` in `check` is split over four lines and the short one is not: the formatter decides, and arguing with it is time nobody gets back.
- 335 lines all told, of which 291 are the ring and its tests. Roughly a third of `src/ring.rs` is documentation, a third is implementation and a third is tests, which is about the ratio a library crate settles at when the documentation is taken seriously.

## What lesson 2 takes away

The next lesson changes four things and nothing else:

- `slots: Box<[Option<T>]>` becomes a `NonNull<T>` and a `cap: usize`, allocated once with `std::alloc::alloc` and freed once in `Drop`. The `Option` disappears, so a slot is either initialised memory or memory nobody may read.
- `self.slots[i] = Some(value)` becomes `ptr::write`, and `self.slots[i].take()` becomes `ptr::read` — the two halves of moving a value in and out of memory the compiler is not tracking.
- `Drop` arrives, because nothing else will drop the elements or free the allocation, and it has to drop exactly the live ones: the `len` slots from `head` onwards, counting round. The two drop tests above are how we find out whether it does.
- `Send` and `Sync` stop being automatic. `Box<[Option<T>]>` is `Send` when `T` is, so this lesson's ring inherits the right answer for free; a struct holding a raw pointer is neither, and the right answer has to be written as an `unsafe impl` with an argument for why.

What does not change: the four invariants, the eleven tests, the doc test, the example, the lints, and every public signature. If lesson 2 needs to touch any of those, the design in this lesson was wrong — and finding that out from a failing test rather than from a crash is the whole reason the safe version came first.

## Check yourself

```quiz
id: push-gives-it-back
question: "`push` returns `Result<(), T>` and hands the element back when the ring is full. What would be lost by returning `bool` instead?"
options:
  - text: "The element itself — `push` has taken ownership by then, and a `T` that is not `Clone` would be dropped with no way for the caller to keep it"
    correct: true
  - text: "Nothing, as long as the caller checks the bool before pushing: `is_full` is there for that"
    why: "Between an `is_full` that says no and the push that follows, nothing has changed on one thread — but the value is already moved into `push` by the time it can refuse, and a bool cannot carry it out again."
  - text: "The ability to use `?`, which only works on `Result`"
    why: "True and minor. A full ring is usually not an error to propagate; the reason for the `Result` is what rides in its `Err`."
explain: "A refusal has to give the value back, because taking ownership and then saying no would destroy something the caller still wants. That is why the `Err` side is `T` and not a message."
```

```quiz
id: len-not-tail
question: "The ring keeps `head` and `len` rather than `head` and `tail`. What does the second pair cost?"
options:
  - text: "A ring where `head == tail` is both empty and full with no way to tell which, so one slot has to be left unused — or a flag kept — to break the tie"
    correct: true
  - text: "Two indices cannot express a wrap, so `pop` would need to compare them in both directions"
    why: "Both designs wrap the same way through one modulo. The ambiguity is in what the two indices being equal means."
  - text: "`tail` would have to be recomputed on every push, which `len` does not"
    why: "Each is one addition. Neither is recomputed from the other at a cost worth naming."
explain: "`head` plus `len` uses every slot and makes `is_empty` and `is_full` a single comparison each. The price is that two fields have to agree, which is what `check` is for."
```

```quiz
id: the-invariant-that-dies
question: "Which of the four invariants can the next lesson's unsafe implementation no longer assert, and why?"
options:
  - text: "The fourth — with a raw allocation, finding out whether a slot holds an element would mean reading memory that may be uninitialised, which is the undefined behaviour the invariant exists to prevent"
    correct: true
  - text: "The third, because `head < capacity` cannot be checked once `capacity` is a field rather than a slice length"
    why: "A field is as readable as a slice length. That assertion survives word for word."
  - text: "All four, because `debug_assert` is not allowed in an `unsafe fn`"
    why: "Assertions are ordinary code and work anywhere. Three of the four keep working unchanged."
explain: "`Option` is what makes the fourth invariant observable: the discriminant says whether a slot is live. Take it away and the rule still holds, but only because the code maintains it — nothing can check it."
```

```quiz
id: why-debug-assert
question: "`check` uses `debug_assert`, and it walks every slot. What makes that affordable?"
options:
  - text: "`debug_assert` compiles to nothing when assertions are off, so the tests, the examples and development builds check every call while the shipped library pays nothing"
    correct: true
  - text: "The loop is cheap because it visits each slot once"
    why: "It visits each slot once and, for each, scans the live region — quadratic in the capacity. Cheap is not the reason it is acceptable."
  - text: "Rust removes assertions whose condition it can prove, so this one is optimised away"
    why: "The optimiser can remove some checks it can prove, but not a scan over runtime data. What removes this one is the build profile."
explain: "Expensive checks belong where bugs are found, not where code runs for real. That split is what `debug_assert` is for, and it is why a check per `push` is a reasonable thing to write."
```

```quiz
id: tests-that-survive
question: "None of the eleven tests looks at `head`, `len` or `slots` directly. Why does that matter for a capstone whose next lesson rewrites the insides?"
options:
  - text: "A test that knows the shape of the inside has to be edited when the inside changes — and a test the rewrite is allowed to edit cannot be evidence that the rewrite preserved the behaviour"
    correct: true
  - text: "Private fields are not reachable from the test module, so such a test could not be written"
    why: "`mod tests` is a child of the module it tests, so it can read every private field. The restraint is a choice, not a rule."
  - text: "Tests that read fields are slower, because they cannot be inlined"
    why: "Speed has nothing to do with it. The question is what the test still proves after the implementation changes."
explain: "The suite written here is the contract for four more lessons. Its value comes entirely from being allowed to stay the same while everything under it changes."
```

```quiz
id: no-zero-sized
question: "`with_capacity` refuses a `T` whose size is zero, although `Box<[Option<T>]>` would handle one perfectly well. Why refuse it now?"
options:
  - text: "The allocation in the next lesson cannot ask for a layout of size zero, so either the ring refuses such a `T` or every method grows a special case — and the smaller promise is easier to keep and to document"
    correct: true
  - text: "A zero-sized type cannot be moved, so `push` could not take one"
    why: "Zero-sized values move like any other, and the move copies no bytes at all."
  - text: "`Option<T>` for a zero-sized `T` has no discriminant, so the fourth invariant could not be checked"
    why: "`Option<()>` is a byte with two values and checks fine. The problem arrives with the raw allocation, not with the `Option`."
explain: "`Vec` supports zero-sized types with a dangling pointer and a branch in every method. A library is allowed to promise less instead — as long as it says so, in the constructor and in the docs."
```

## Your turn

```task
id: the-queue
title: Add at the back, take from the front
goal: |
  `~/lab/ring` holds the crate exactly as this lesson wrote it, except that `push` and `pop` are both a `todo!`, so eight of the eleven tests panic and the example panics with them. Write the two bodies, without changing a test.

  - `push` adds the element at the back of the queue and answers `Ok(())`; on a full ring it gives the element back as `Err(value)` and leaves the ring as it was.
  - `pop` takes the oldest element, leaves its slot empty, moves the head on, and answers `None` when there is nothing to take.
  - Both leave all four invariants true, and both call `check` before they return.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which among other things means the private `slot` helper gets used rather than the same arithmetic written out twice.
hints:
  - "The back of the queue is `self.slot(self.len)`: the head plus however many elements are waiting, counting round."
  - "`Option::take` leaves `None` behind and hands you what was there, which is exactly what a slot that has just been popped should hold."
  - "`self.head = self.slot(1)` moves the head on one place, round the end when it was at the last slot."
  - "Both methods start with their refusal: a full ring gives the element back before it touches a slot, an empty one answers `None` before it reads one."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring.sh
  ring_queue_todo
checks:
  - name: the tests are as they were, and all eleven pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn the_elements_go_round_the_slots' src/ring.rs && grep -q 'fn a_ring_that_went_round_many_times_keeps_its_order' src/ring.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringq.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringq.test)"
      grep -c -E '^test result: ok\. (11|1) passed' /var/tmp/ringq.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: a window of four over ten elements
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo run -q --offline --example window > /var/tmp/ringq.win 2>&1 || echo "the example fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringq.win)"
      grep -c -E '^ [5-9] in: 4 of 4' /var/tmp/ringq.win
      sed -n '10p;11p' /var/tmp/ringq.win
    expect: |
      5
      10 in: 4 of 4, oldest Some(7)
      the last four: 7 8 9 10
    timeout: 300
  - name: the lint is clean, with warnings as errors
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringq.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringq.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  push = [
      '        if self.is_full() {',
      '            return Err(value);',
      '        }',
      '        let back = self.slot(self.len);',
      '        self.slots[back] = Some(value);',
      '        self.len += 1;',
      '        self.check();',
      '        Ok(())',
  ]
  pop = [
      '        if self.is_empty() {',
      '            return None;',
      '        }',
      '        let value = self.slots[self.head]',
      '            .take()',
      '            .expect("a slot inside the queue holds an element");',
      '        self.head = self.slot(1);',
      '        self.len -= 1;',
      '        self.check();',
      '        Some(value)',
  ]
  t = t.replace('        todo!("add an element at the back")', "\n".join(push))
  t = t.replace('        todo!("take the oldest element")', "\n".join(pop))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo run -q --example window
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-invariant
title: Say what must be true
goal: |
  The crate in `~/lab/ring` is whole again, except that `check` is a `todo!` — so every method that changes a field panics as soon as it calls it, and eight tests go with them. Write the body: one `debug_assert` per invariant, each with a message that names the numbers involved.

  - Invariant 1: there is at least one slot.
  - Invariant 2: `len` is at most the capacity.
  - Invariant 3: `head` is a slot index, so it is below the capacity — a ring of three has no slot three.
  - Invariant 4: the `len` slots from `head` onwards, counting round, hold `Some`, and every other slot holds `None`. Both halves of that sentence get checked, not only the first.
  - The eleven tests pass, `cargo clippy --all-targets -- -D warnings` is clean, and `check` keeps its name and its signature — the grader appends tests that call it.
hints:
  - "`debug_assert!(condition, \"message {}\", value)` takes format arguments like `println!`, and `debug_assert_eq!` prints both sides on failure."
  - "The capacity is `self.capacity()`, which is how many slots there are, so a slot index runs from zero to one less than that."
  - "`self.slots.iter().enumerate()` gives every slot with its index, and `slot.is_some()` says whether that one holds an element."
  - "A slot at index `i` is inside the queue when some number of steps from the head lands on it: `(0..self.len).any(|steps| self.slot(steps) == i)`."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring.sh
  ring_check_todo
checks:
  - name: the suite passes and the lint is clean
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo test --offline > /var/tmp/ringc.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringc.test)"
      grep -c -E '^test result: ok\. (11|1) passed' /var/tmp/ringc.test
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringc.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringc.clippy)"
    expect: |
      tests pass
      2
      clippy clean
    timeout: 300
  - name: a ring with a corrupted field is caught by every assertion
    run: |
      cd /home/learner/lab/ring || exit 0
      cp src/ring.rs /var/tmp/ringt.bak
      python3 - <<'PY'
      p = "src/ring.rs"
      t = open(p).read().rstrip("\n")
      assert t.endswith("}"), "the file does not end with the tests module"
      extra = '''
          #[test]
          #[should_panic]
          fn a_len_over_the_capacity_is_caught() {
              let mut ring: Ring<i32> = Ring::with_capacity(3);
              ring.len = ring.capacity() + 1;
              ring.check();
          }

          #[test]
          #[should_panic]
          fn a_head_that_is_not_a_slot_is_caught() {
              let mut ring: Ring<i32> = Ring::with_capacity(3);
              ring.head = ring.capacity();
              ring.check();
          }

          #[test]
          #[should_panic]
          fn an_element_outside_the_queue_is_caught() {
              let mut ring = Ring::with_capacity(3);
              ring.push(1).unwrap();
              ring.len = 0;
              ring.check();
          }
      '''
      open(p, "w").write(t[:-1] + extra + "}\n")
      PY
      cargo test --offline --lib is_caught > /var/tmp/ringc.caught 2>&1
      grep -c -E '^test ring::tests::(a_len_over_the_capacity|a_head_that_is_not_a_slot|an_element_outside_the_queue)_is_caught - should panic \.\.\. ok$' /var/tmp/ringc.caught
      cp /var/tmp/ringt.bak src/ring.rs
      grep -c 'todo' src/ring.rs
    expect: |
      3
      0
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  body = [
      '        debug_assert!(self.capacity() > 0, "a ring with no slots");',
      '        debug_assert!(self.len <= self.capacity(), "len {} over the capacity {}", self.len, self.capacity());',
      '        debug_assert!(self.head < self.capacity(), "head {} is not a slot", self.head);',
      '        for (i, slot) in self.slots.iter().enumerate() {',
      '            let inside = (0..self.len).any(|steps| self.slot(steps) == i);',
      '            debug_assert_eq!(slot.is_some(), inside, "slot {i} is on the wrong side");',
      '        }',
  ]
  t = t.replace('        todo!("assert the invariants")', "\n".join(body))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
