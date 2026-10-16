---
id: arc-by-hand
title: "An Arc, by hand"
summary: "A second crate in the same capstone: a reference-counted pointer, written out. One allocation holding a count and a value, a clone that adds one to the count, a drop that takes one off and frees the allocation when it reaches zero — and the two memory orderings that make the last of those sound on a machine with several cores. The count comes down with Release, the free waits behind an Acquire fence, and the test for both is a hundred clones on four threads."
minutes: 75
objectives:
  - "Hold a shared allocation behind a `NonNull` and a `PhantomData`, and say what each field of the pointer is for"
  - "Write `Send` and `Sync` for a type the compiler cannot work them out for, and justify the bounds"
  - "Add and take away owners with `fetch_add` and `fetch_sub`, and keep a count that is never wrong"
  - "Say why the increment can be Relaxed and the decrement cannot, and what the Acquire fence is for"
  - "Hand out `&mut T` from a shared pointer safely, by checking that there is only one owner"
  - "Test a counted pointer: drop counters, a scope of threads, and Miri on all of it"
sources:
  - title: "std::sync::Arc"
    url: https://doc.rust-lang.org/std/sync/struct.Arc.html
  - title: "std::sync::atomic"
    url: https://doc.rust-lang.org/std/sync/atomic/index.html
  - title: "std::sync::atomic::Ordering"
    url: https://doc.rust-lang.org/std/sync/atomic/enum.Ordering.html
  - title: "std::sync::atomic::fence"
    url: https://doc.rust-lang.org/std/sync/atomic/fn.fence.html
  - title: "Box::leak"
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html#method.leak
  - title: "Box::from_raw"
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html#method.from_raw
  - title: "The Rustonomicon: Send and Sync"
    url: https://doc.rust-lang.org/nomicon/send-and-sync.html
---

The ring is finished. It owns its elements, it lends them out three ways, and every unsafe block in it points at an invariant written down in the same file. What it cannot do is be shared. A `Ring<T>` has one owner, like every other value in Rust: pass it to a thread and the thread has it, clone it and there are two rings, borrow it and the borrow ends before the ring does.

A library usually needs the other thing as well. One table of limits, read by every worker. One parsed configuration, four threads deciding what to do with it. One buffer of readings, two tasks taking the mean of it. The value is not changing, nobody wants a copy of it, and no single one of the readers can be the owner because none of them knows which one will finish last.

That is what a reference-counted pointer is for, and this lesson writes one. It is the second crate of the capstone, built beside the ring in the same style: `Arc<T>`, with one allocation holding a count and a value, a `clone` that makes a second owner without touching the value, and a `Drop` that frees the allocation when the last owner goes away. The standard library's `Arc` has more in it — weak pointers that do not keep the value alive, support for unsized values like `Arc<str>`, and a `make_mut` that clones on demand — and none of those three are here. What is here is the part that has to be right: the count, and the orderings.

The orderings are the reason this lesson exists. A count that several threads add to and take away from cannot be a `usize`, and once it is an `AtomicUsize` every read and write of it carries an `Ordering` that says what else the processor and the compiler may move across it. Two of those orderings matter: the clone's increment, which can be the cheapest one there is, and the drop's decrement, which cannot. The argument for each is written out below, next to the code it belongs to, because that argument is the whole safety case for the type — and because it is the one part of this crate that no tool in the toolchain will check for you.
## A second crate

The ring stays where it is. This is a new crate next to it, in `~/lab/arc`:

```console runnable
$ cat Cargo.toml
[package]
name = "arc"
version = "0.1.0"
edition = "2024"

[dependencies]
```

Nothing in it: no dependencies, the same edition as the ring, the same version it was born with. Everything this lesson uses is in the standard library, including the atomics.

```console runnable
$ cat src/lib.rs
//! `arc`: a reference-counted pointer, written out.
//!
//! The ring in this capstone owns its elements and lends them out. This crate is the other half of
//! what a library needs: a pointer that lets several owners share one value and frees it when the
//! last of them goes away. It is a smaller `std::sync::Arc` — no weak pointers, no unsized values —
//! with the two memory orderings that make it safe to send between threads written out and argued
//! for.
#![warn(missing_docs)]
#![deny(unsafe_op_in_unsafe_fn)]
#![warn(clippy::undocumented_unsafe_blocks)]

pub mod arc;

pub use crate::arc::Arc;
```

The three lints are the ones the ring runs with, and they are here for the same reasons. `missing_docs` makes a public item without a doc comment a warning, which is what keeps the invariants written down rather than remembered. `unsafe_op_in_unsafe_fn` is denied, so an `unsafe fn` does not get a free pass to do unsafe things in its body — it has to open a block, and a block needs a comment. `clippy::undocumented_unsafe_blocks` is the lint that asks for that comment by name.

One module, `arc`, and one re-export so that users write `arc::Arc` rather than `arc::arc::Arc`. The whole crate is one type.

## The inside, and the invariants

```console runnable
$ cat src/arc.rs
//! The pointer itself: one allocation, one count, and the orderings that hold it together.

use std::fmt;
use std::marker::PhantomData;
use std::ops::Deref;
use std::ptr::NonNull;
use std::sync::atomic::{self, AtomicUsize, Ordering};

/// What every owner points at: the count, and the value they share
struct Inner<T> {
    /// How many owners this allocation has
    count: AtomicUsize,
    /// The value itself, dropped by the last owner to go
    value: T,
}

/// A pointer to a value with several owners, which drops the value when the last owner goes
///
/// Atomically reference counted, which is what the name is short for. [`clone`](Arc::clone) does
/// not clone the value: it adds one to a count and gives back a second pointer to the same
/// allocation, so cloning costs the same whether the value is a byte or a megabyte. The value
/// itself can only be read through the `Arc`, never changed — unless you are the only owner, which
/// [`get_mut`](Arc::get_mut) checks.
///
/// ```
/// use arc::Arc;
///
/// let first = Arc::new(vec![1, 2, 3]);
/// let second = Arc::clone(&first);
/// assert_eq!(Arc::count(&first), 2);
/// assert_eq!(second.len(), 3, "the value is read through the pointer");
/// drop(second);
/// assert_eq!(Arc::count(&first), 1);
/// ```
///
/// # Invariants
///
/// 1. `ptr` points at one `Inner<T>` that came from a `Box` and has not been freed.
/// 2. `count` is the number of live `Arc`s pointing at that `Inner<T>`. It is never zero while one
///    of them exists, and it only reaches zero once.
/// 3. The owner that takes the count to zero is the one that drops the value and frees the
///    allocation, and it is the only one that may: by then no other owner is left to read it.
pub struct Arc<T> {
    ptr: NonNull<Inner<T>>,
    /// What the pointer stands for: ownership of an `Inner<T>`, shared with every other owner
    marker: PhantomData<Inner<T>>,
}

// SAFETY: holding an `Arc<T>` lets a thread read the `T` through `Deref` and, as the last owner,
// drop it. Sending one to another thread therefore means the value may be read from two threads at
// once and dropped on a thread that did not make it, which is exactly `T: Sync` and `T: Send`. The
// count is an atomic, so the bookkeeping itself needs nothing of `T`.
unsafe impl<T: Send + Sync> Send for Arc<T> {}

// SAFETY: a shared `&Arc<T>` is enough to make a new owner with `clone`, so sharing one across
// threads allows everything sending one allows, and asks for the same two bounds.
unsafe impl<T: Send + Sync> Sync for Arc<T> {}
```

Two types, and the small one is the interesting one. `Inner<T>` is what lives in the allocation: a count, and the value. Every owner points at the same `Inner<T>`; none of them owns it alone. It is private, it has no methods, and no user of the crate can name it.

The count is an `AtomicUsize` rather than a `usize` because several threads read and change it, and that is the whole difference between a type that can be shared and one that cannot. An `AtomicUsize` is the same size as a `usize` and holds the same numbers; what it adds is that its operations are indivisible — one thread's add cannot land in the middle of another thread's add — and that each of them carries an `Ordering` saying what the compiler and the processor may move across it. Everything in this lesson that is not obvious is about that second part.

`Arc<T>` itself is two fields wide, and one of them is nothing:

- `ptr: NonNull<Inner<T>>` is the allocation. `NonNull` rather than `*mut Inner<T>` for the two reasons the ring used it: the compiler knows the value is never null, so `Option<Arc<T>>` is the size of a pointer with the null pointer standing for `None`, and `NonNull<T>` is covariant in `T`, which `*mut T` is not. It also gives `as_ref` and `as_mut`, which turn the pointer into a reference in one unsafe call.
- `marker: PhantomData<Inner<T>>` is zero bytes and exists to tell the compiler what the pointer means: this type owns an `Inner<T>`. Not a borrow of one — `PhantomData<&Inner<T>>` would say that — but ownership, which is what makes the drop checker treat a dropped `Arc<T>` as something that may drop a `T`. The ring did not need this field, because it held its elements in an allocation the compiler could see it owned. Here the ownership is shared and the pointer is raw, so the field says it out loud.

Then the invariants, in the doc comment where the next person will read them:

1. The pointer is live and came from a `Box`. That last part matters because the drop gives it back to a `Box`, and `Box::from_raw` on a pointer that did not come from `Box::leak` or `Box::into_raw` is undefined behaviour.
2. The count is the number of live owners. Never zero while an owner exists, and it reaches zero once.
3. Whoever takes the count to zero is the one who frees the allocation, and the only one allowed to.

Invariant 2 is the one every other line leans on, and it is the reason the count is never allowed to be wrong in either direction. One too high and the allocation is never freed: a leak, which Miri will catch. One too low and some owner frees the value while another is still reading it: a use-after-free, which is worse, and which the invariant is written down to prevent.

The last two items in this block are the unsafe impls. The compiler works out `Send` and `Sync` for almost every type by looking at its fields, and for this one it refuses: a `NonNull<T>` is neither `Send` nor `Sync`, whatever `T` is, because a raw pointer tells the compiler nothing about who may touch what it points at. So the answer has to be given by hand, with a bound and an argument.

The bound is `T: Send + Sync` on both, and both halves are needed. `T: Sync` because two threads holding owners can read the same `T` at the same time through `Deref`, which is exactly what `Sync` means. `T: Send` because the owner that happens to be last frees the allocation, and that drops the `T` — possibly on a thread that never made it, which is what `Send` means. Drop one bound and a type that is `Send` but not `Sync`, like `Cell<u8>`, could be read from two threads at once; drop the other and a type that is `Sync` but not `Send`, like a handle that must go back on the thread that opened it, could be dropped on the wrong one.

## Making one, and reading it

```console runnable
$ sed -n '/A new allocation holding/,/^}$/p' src/arc.rs
    /// A new allocation holding `value`, with one owner
    pub fn new(value: T) -> Arc<T> {
        let inner = Box::new(Inner {
            count: AtomicUsize::new(1),
            value,
        });
        Arc {
            ptr: NonNull::from(Box::leak(inner)),
            marker: PhantomData,
        }
    }

    /// How many owners this allocation has
    ///
    /// On one thread the number is exact. With other threads holding owners it is a reading taken
    /// at a moment that has already passed: another thread can clone or drop an owner before this
    /// one gets the answer. The one number that can be relied on is one, from a thread holding an
    /// `Arc` nobody else has a clone of — which is what [`get_mut`](Arc::get_mut) uses.
    pub fn count(this: &Arc<T>) -> usize {
        this.inner().count.load(Ordering::Acquire)
    }

    /// Whether two owners point at the same allocation
    pub fn ptr_eq(this: &Arc<T>, other: &Arc<T>) -> bool {
        this.ptr == other.ptr
    }

    /// The value, to change, if this is the only owner
    pub fn get_mut(this: &mut Arc<T>) -> Option<&mut T> {
        if Arc::count(this) != 1 {
            return None;
        }
        // SAFETY: the count is one and `this` is an owner, so `this` is the only owner, and no
        // other thread can make one without a clone of it. `&mut Arc<T>` says nothing else is
        // using this owner either, so no other reference to the value exists.
        Some(unsafe { &mut this.ptr.as_mut().value })
    }

    /// A shared look at the allocation
    fn inner(&self) -> &Inner<T> {
        // SAFETY: by invariant 1 the pointer is live, and by invariants 2 and 3 the allocation
        // outlives every owner that points at it — including `self`, which the reference borrows.
        unsafe { self.ptr.as_ref() }
    }
}
```

`new` is the only place the allocation is made, and it contains no `unsafe` at all. `Box::new` asks for the memory and puts the `Inner` in it, with the count at one, because the `Arc` about to be returned is that one owner. `Box::leak` then gives back a `&'static mut Inner<T>` and forgets the box: the memory stays, and nothing will free it until someone takes it back. `NonNull::from` turns that reference into a pointer, non-null because a reference always is. Three safe calls, and the type's first invariant is established by construction.

The count would be wrong if the number here were anything but one, and the drop is what would notice. A zero would mean the first owner to go takes the count from zero down to a number near `usize::MAX`, never reaches one, and leaks. A two would mean the last owner takes it to one and also leaks. The tests check for both.

`count` reads the number with an `Acquire` load. The doc comment is as careful as the code: on one thread the answer is exact, and with other threads holding owners it is a reading from a moment that has already passed, because another thread can clone or drop between the load and the line that uses the answer. There is exactly one number that can be trusted, and it is one — from a thread holding an owner nobody else has a clone of, because no other thread can make an owner out of nothing. Everything above zero and below that is a hint, which is why the standard library calls its version `strong_count` and says the same thing.

`ptr_eq` compares the two pointers and says nothing about the values. Two separate allocations holding equal values are not the same allocation, and the test checks that too.

`get_mut` is where the one trustworthy number earns its keep. A shared pointer cannot hand out `&mut T` in general — two owners would each get one, and that is two exclusive references to one value, which is undefined behaviour however carefully you then use them. But if the count is one, the caller's owner is the only owner; and `&mut Arc<T>` says nothing else is even borrowing that owner. So nothing else can reach the value, and the exclusive reference is sound. If the count is anything else, the answer is `None` and the caller has to decide what to do about it — which is the signature doing its job rather than a panic.

The check and the unsafe block have to stay in that order, and the `SAFETY` comment says why: the count being one is not a property of the pointer, it is a fact established one line earlier.

`inner` is the private helper the rest of the file reads through. It is three lines and one unsafe call, and every other method's safety argument gets shorter because this one exists in a single place. Note what it gives back: a `&Inner<T>` that borrows `self`, so the compiler will not let the reference outlive the owner it came from — and an owner that exists means, by invariants 2 and 3, that the allocation has not been freed.

Why are `count`, `ptr_eq` and `get_mut` associated functions, taking `this` rather than `self`? Because of the next block. An `Arc<T>` derefs to `T`, so `shared.count()` on an `Arc<Vec<u8>>` would be a method call on the `Vec`, not on the pointer — and if the value happened to have a method called `count`, writing it as a method here would quietly shadow it. The standard library made the same choice for the same reason, and that is why its code reads `Arc::clone(&x)` rather than `x.clone()`.

```console runnable
$ sed -n '/^impl<T> Deref for Arc<T>/,/^}$/p' src/arc.rs
impl<T> Deref for Arc<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.inner().value
    }
}
```

That is all of `Deref`, and it is what makes the pointer feel like the value: every method of `T`, every field, every trait implemented for `&T`, reachable through an `Arc<T>` with no ceremony. `words.len()` in the tests below is `str::len` called on a `String` the pointer owns.

There is no `DerefMut`, and there cannot be. `DerefMut` hands out `&mut T` from a `&mut Arc<T>`, with no way to check how many owners there are — which is the check `get_mut` exists to do.

## One more owner

```console runnable
$ sed -n '/^impl<T> Clone for Arc<T>/,/^}$/p' src/arc.rs
impl<T> Clone for Arc<T> {
    fn clone(&self) -> Arc<T> {
        let old = self.inner().count.fetch_add(1, Ordering::Relaxed);
        assert!(old < usize::MAX / 2, "the owner count overflowed");
        Arc {
            ptr: self.ptr,
            marker: PhantomData,
        }
    }
}
```

Four lines, and the whole of what makes this type cheap. The value is not touched: a clone of an `Arc<Vec<u8>>` holding a megabyte copies a pointer and adds one to a number, and the megabyte stays where it is. The new owner is a second `Arc` with the same pointer, which is why `Clone` can be written by hand here and `#[derive(Clone)]` would be wrong — the derive would copy the fields without touching the count, and the count would be a lie from then on.

`fetch_add` adds one and gives back the value the count had before the add, indivisibly: if two threads clone at the same time, one of them gets the old number and the other gets the old number plus one, and the count ends at the old number plus two. There is no interleaving in which an add is lost. That is the whole reason the field is an atomic.

Two things in those four lines are worth an argument.

The first is the assert, and the number in it. A count that goes round past the top of a `usize` would come back to a small number and then to zero, and an allocation would be freed with owners still holding it. So the clone checks. But checking against `usize::MAX` would not be enough: between the check and the add, other threads can add too, and all of them could pass a check that only the last add breaks. `usize::MAX / 2` leaves a margin so wide that reaching it would need about nine quintillion threads to be inside that window at once on a 64-bit machine — more threads than the machine has memory to make. The margin is the proof; the standard library uses the same one. And `assert!` rather than `debug_assert!`, because a release build is exactly where a program runs long enough for a count to climb.

The second is the ordering, and it is the first of the two the lesson is really about. `Relaxed` is the weakest one there is: indivisible, but with no promise at all about what the compiler or the processor may move across it. That is enough here, and the reason is that this increment publishes nothing and reads nothing. The thread doing it already holds an owner, so it can already see the value; the new `Arc` points at the same allocation it was cloned from. No other thread learns anything from the count going up that it needs in order to read memory safely. The synchronisation that does matter happens when the new owner is handed to another thread — through a scoped spawn, a channel, a mutex — and every one of those carries its own ordering, which is where the happens-before comes from.

## One owner fewer

```console runnable
$ sed -n '/^impl<T> Drop for Arc<T>/,/^}$/p' src/arc.rs
impl<T> Drop for Arc<T> {
    fn drop(&mut self) {
        if self.inner().count.fetch_sub(1, Ordering::Release) != 1 {
            return;
        }
        atomic::fence(Ordering::Acquire);
        // SAFETY: the count went from one to zero, so this is the last owner: by invariant 2 no
        // other `Arc` exists, and by invariant 3 nobody else will free the allocation. The fence
        // above pairs with every Release decrement, so everything the other owners did to the
        // value happened before this drop. `Box::from_raw` takes back the allocation `Box::leak`
        // gave out, and dropping that box drops the value and frees the memory, once.
        unsafe { drop(Box::from_raw(self.ptr.as_ptr())) };
    }
}
```

This is the hard one. Five lines, three of them a safety argument, and both of the orderings in the crate that are not `Relaxed`.

`fetch_sub` takes one off and gives back the old value, the same way `fetch_add` gives back the old value. So the test is against one, not zero: an old value of one means the count is now zero and this is the last owner. Any other old value means somebody else is still holding the allocation, and the only correct thing to do is leave.

That `return` is doing more than it looks. Once the decrement has happened and the answer was not one, this thread may not touch the allocation again — not the count, not the value, not for a line of logging. Another owner may have run its own drop in the meantime, seen a one, and freed the memory. There is nothing after the `return` in this body, and that is deliberate.

Now the orderings.

The decrement is `Release`. A `Release` write means everything this thread did to memory before it is visible to any thread that later sees that write with an `Acquire`. Why does that matter for a value nobody can change? Because `T` is not always a plain value: it can hold a `Mutex`, an atomic, a `Cell` behind its own synchronisation — anything with interior mutability — and it can have been changed through `get_mut` before it was ever shared. All of those writes have to be finished, and visible, before the last owner drops the value and frees the page. The decrement is the point where this thread says it is done with the value, so the decrement is what carries that promise.

The fence is `Acquire`, and it is what the last owner uses to collect every one of those promises. `atomic::fence(Ordering::Acquire)` is not attached to a particular variable: it says that this thread's accesses after the fence cannot be moved before it, and that everything which happened before any `Release` operation this thread has now observed is visible. The last owner has just observed, through its `fetch_sub`, the result of every other owner's `Release` decrement. So after the fence, everything every other owner ever did to the value has happened. Only then is it safe to drop it.

Why a fence rather than making the `fetch_sub` an `AcqRel`? Because `AcqRel` would be paid by every drop, and all but one of them are about to return without touching anything. The fence is paid once, by the owner that is actually going to free the allocation. That is the same trick the standard library's `Arc` uses, and its comment says the same thing.

Get the fence wrong and the bug is invisible on most machines, which is the point made at the end of this lesson.

The free itself is one line. `Box::from_raw` takes the allocation back into a `Box<Inner<T>>` — which is sound because invariant 1 says the pointer came out of a `Box` in the first place — and dropping that box drops the `Inner`, which drops the count and the value, and gives the memory back. Once. `drop(...)` around it rather than a binding, because a `let` would keep the box alive to the end of the block for no reason.

## The Debug line

```console runnable
$ sed -n '/^impl<T: fmt::Debug> fmt::Debug/,/^}$/p' src/arc.rs
impl<T: fmt::Debug> fmt::Debug for Arc<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(&**self, f)
    }
}
```

One line, and it prints the value rather than the pointer: `fmt::Debug::fmt(&**self, f)` takes `&T` by going through `Deref` twice — once to get from `&Arc<T>` to `Arc<T>`, once more to get to `T` — and hands the formatter straight on, which keeps the caller's width, precision and alternate flag. A `#[derive(Debug)]` here would have printed a pointer and an empty marker, which tells a reader nothing. The bound is on the impl, so an `Arc<T>` of something unprintable is still a perfectly good `Arc`.

## The tests

Twelve of them, and the first thing they need is a value that says when it is dropped:

```console runnable
$ sed -n '/^mod tests/,/fn the_count_comes_down_when_an_owner_is_dropped/p' src/arc.rs
mod tests {
    use super::*;
    use std::thread;

    /// A value that says when it is dropped, by adding to a counter it borrows
    #[derive(Debug)]
    struct Noisy<'a>(&'a AtomicUsize);

    impl Drop for Noisy<'_> {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::SeqCst);
        }
    }

    #[test]
    fn one_owner_has_a_count_of_one() {
        let only = Arc::new(7);
        assert_eq!(Arc::count(&only), 1);
        assert_eq!(*only, 7);
    }

    #[test]
    fn a_clone_points_at_the_same_allocation() {
        let first = Arc::new(7);
        let second = Arc::clone(&first);
        assert_eq!(Arc::count(&first), 2);
        assert_eq!(Arc::count(&second), 2, "both owners see the same count");
        assert!(Arc::ptr_eq(&first, &second));
        let other = Arc::new(7);
        assert!(
            !Arc::ptr_eq(&first, &other),
            "the same value, another allocation"
        );
    }

    #[test]
    fn the_value_is_read_through_deref() {
        let words = Arc::new(String::from("shared"));
        assert_eq!(words.len(), 6, "a method of the value, through the pointer");
        assert_eq!(&*words, "shared");
    }

    #[test]
    fn the_count_comes_down_when_an_owner_is_dropped() {
$ sed -n '/fn the_value_is_dropped_once_by_the_last_owner/,/^    }$/p' src/arc.rs
    fn the_value_is_dropped_once_by_the_last_owner() {
        let dropped = AtomicUsize::new(0);
        let first = Arc::new(Noisy(&dropped));
        let second = Arc::clone(&first);
        let third = Arc::clone(&first);
        drop(first);
        drop(second);
        assert_eq!(
            dropped.load(Ordering::SeqCst),
            0,
            "two owners went, the value stayed"
        );
        drop(third);
        assert_eq!(
            dropped.load(Ordering::SeqCst),
            1,
            "the last owner dropped it, once"
        );
    }
$ sed -n '/fn a_hundred_clones_on_four_threads_leave_the_count_right/,/^    }$/p' src/arc.rs
    fn a_hundred_clones_on_four_threads_leave_the_count_right() {
        let shared = Arc::new(0_u8);
        thread::scope(|scope| {
            for _ in 0..4 {
                let mine = Arc::clone(&shared);
                scope.spawn(move || {
                    for _ in 0..100 {
                        let again = Arc::clone(&mine);
                        assert!(Arc::count(&again) >= 2, "at least this thread's two");
                    }
                });
            }
        });
        assert_eq!(Arc::count(&shared), 1);
    }
```

`Noisy` borrows an `AtomicUsize` and adds one to it in its own `Drop`. The counter is a local in each test, the `Noisy` is what the `Arc` holds, and the number in the counter is then the answer to the only question that really matters about a counted pointer: how many times was the value dropped? `SeqCst` in the test, because a test wants the strongest and simplest thing available, not the cheapest.

`the_value_is_dropped_once_by_the_last_owner` is the whole type in one test. Three owners, two of them dropped, and the counter has to still be zero — the value is alive while anybody holds it. Then the third goes and the counter is one. Not zero, which would be a leak; not two, which would be a double free.

`a_hundred_clones_on_four_threads_leave_the_count_right` is the count under contention. Four threads, each with its own clone to start from, each making and dropping a hundred more; four hundred increments and four hundred decrements with no synchronisation between the threads but the atomic itself. The assertion inside the loop is deliberately loose — at least two, this thread's own pair — because any exact number would be a guess about what the other three threads are doing at that instant. The assertion that is exact comes after the scope, where the spawned threads have all been joined: back to one. A lost increment or a lost decrement shows up there.

```console runnable
$ cargo test
   Compiling arc v0.1.0 (/home/learner/lab/arc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.39s
     Running unittests src/lib.rs (target/debug/deps/arc-78fb142cd29cfe75)

running 12 tests
test arc::tests::a_clone_points_at_the_same_allocation ... ok
test arc::tests::an_arc_can_be_sent_and_shared_when_its_value_can ... ok
test arc::tests::a_hundred_clones_on_four_threads_leave_the_count_right ... ok
test arc::tests::get_mut_hands_the_value_over_when_there_is_one_owner ... ok
test arc::tests::get_mut_is_none_while_the_value_is_shared ... ok
test arc::tests::one_owner_has_a_count_of_one ... ok
test arc::tests::the_count_comes_down_when_an_owner_is_dropped ... ok
test arc::tests::the_debug_line_is_the_value ... ok
test arc::tests::the_value_is_dropped_once_by_the_last_owner ... ok
test arc::tests::the_value_is_read_through_deref ... ok
test arc::tests::the_value_stays_while_any_owner_is_left ... ok
test arc::tests::every_thread_can_hold_a_clone ... ok

test result: ok. 12 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests arc

running 1 test
test src/arc.rs - arc::Arc (line 25) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.21s; merged doctests compilation took 0.21s
```

Twelve tests and the doc comment's example, which is the thirteenth and runs as a separate binary. The order of the printed lines is not the order they appear in the file — the test harness runs them on several threads and prints each as it finishes.

## Four workers and one table

```console runnable
$ cat examples/limits.rs
//! One table of limits, shared by four workers that never copy it.

use arc::Arc;
use std::thread;

/// What every worker is allowed to do
#[derive(Debug)]
struct Limits {
    name: String,
    per_second: u32,
}

fn main() {
    let limits = Arc::new(Limits {
        name: String::from("steady"),
        per_second: 50,
    });
    println!(
        "{} allows {} a second, owners {}",
        limits.name,
        limits.per_second,
        Arc::count(&limits)
    );
    let budgets: Vec<(u32, u32)> = thread::scope(|scope| {
        let handles: Vec<_> = (1..=4u32)
            .map(|worker| {
                let mine = Arc::clone(&limits);
                scope.spawn(move || (worker, worker * mine.per_second))
            })
            .collect();
        handles
            .into_iter()
            .map(|handle| handle.join().expect("a worker"))
            .collect()
    });
    for (worker, budget) in &budgets {
        println!("worker {worker} may send {budget}");
    }
    println!("owners now {}", Arc::count(&limits));
    let biggest = budgets.iter().map(|&(_, budget)| budget).max().unwrap_or(0);
    println!("the biggest budget is {biggest}");
}
$ cargo run -q --example limits
steady allows 50 a second, owners 1
worker 1 may send 50
worker 2 may send 100
worker 3 may send 150
worker 4 may send 200
owners now 1
the biggest budget is 200
```

This is the shape the type exists for. One `Limits` made once, four workers that each need to read it, and not a single copy of the table: the `Arc::clone` inside the loop is a pointer and an increment, and `mine.per_second` inside the thread reads the original allocation through `Deref`.

The counts in the output are worth reading in order. One owner before the threads start. Four clones made, and each one moved into its closure by `move`, so when a closure ends its clone is dropped — which is why the count is back to one after the scope, with no bookkeeping anywhere in the example. `thread::scope` joins every thread it spawned before it returns, so by the time the last line runs there is nothing left to wait for.

## Why a plain number will not do

The count has to be an atomic. It is worth seeing what happens if it is not — here is the same shape with a plain `usize`, four threads, and an increment each:

```console runnable
$ cat examples/race.rs
//! The count as a plain number, added to from four threads, which does not compile.

use std::thread;

struct Inner {
    count: usize,
}

fn main() {
    let mut inner = Inner { count: 1 };
    thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                inner.count += 1;
            });
        }
    });
    println!("{}", inner.count);
}
$ cargo build --example race 2>&1 | head -14
   Compiling arc v0.1.0 (/home/learner/lab/arc)
error[E0499]: cannot borrow `inner.count` as mutable more than once at a time
   --> examples/race.rs:13:25
    |
 11 |       thread::scope(|scope| {
    |                      ----- has type `&'1 Scope<'1, '_>`
 12 |           for _ in 0..4 {
 13 |               scope.spawn(|| {
    |               -           ^^ `inner.count` was mutably borrowed here in the previous iteration of the loop
    |  _____________|
    | |
 14 | |                 inner.count += 1;
    | |                 ----------- borrows occur due to use of `inner.count` in closure
 15 | |             });
```

The borrow checker refuses before the thought gets any further: four closures each want `inner.count` mutably, and the second one is asked for while the first is still outstanding, which is E0499. The error names the previous iteration of the loop, because that is where the first exclusive borrow came from.

Two lessons sit in that refusal. The first is that the compiler has already stopped the obvious version of this mistake, with no `unsafe` written anywhere — and this is the same error a `Ring<T>` shared between two threads would give. The second is what would happen if the borrow rules were satisfied some other way, say by handing each thread a shared reference and reaching for `unsafe` to change the number through it. Then it compiles, and `count += 1` becomes a read, an add and a write that two threads can interleave: increments go missing, the count ends low, and an allocation is freed while an owner is still holding it. That is a data race, which is undefined behaviour in Rust with no qualification at all — not a wrong answer, not a race you can test for, undefined. The `AtomicUsize` is not a performance choice. It is the only way to write this.

## What Miri can and cannot see

```console runnable
$ cargo +nightly miri test --lib 2>&1 | tail -6
test arc::tests::the_value_is_dropped_once_by_the_last_owner ... ok
test arc::tests::the_value_is_read_through_deref ... ok
test arc::tests::the_value_stays_while_any_owner_is_left ... ok

test result: ok. 12 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 1.85s
```

All twelve tests under the interpreter, including the two that spawn threads. Miri tracks every allocation and every reference: a use-after-free, a double free, an allocation that was never given back, a reference made from a pointer that does not have the provenance to make it — it stops on all of them, and here it has nothing to say. That covers invariants 1 and 2, and the leak check covers the half of invariant 2 that the tests cannot see.

Now the part worth taking seriously. Take the `Release` off the decrement and delete the fence, leaving the drop with a `Relaxed` decrement and nothing else:

```console runnable
$ sed -n '/^impl<T> Drop for Arc<T>/,/^}$/p' src/arc.rs
impl<T> Drop for Arc<T> {
    fn drop(&mut self) {
        if self.inner().count.fetch_sub(1, Ordering::Relaxed) != 1 {
            return;
        }
        // SAFETY: the count went from one to zero, so this is the last owner: by invariant 2 no
        // other `Arc` exists, and by invariant 3 nobody else will free the allocation. The fence
        // above pairs with every Release decrement, so everything the other owners did to the
        // value happened before this drop. `Box::from_raw` takes back the allocation `Box::leak`
        // gave out, and dropping that box drops the value and frees the memory, once.
        unsafe { drop(Box::from_raw(self.ptr.as_ptr())) };
    }
}
$ cargo +nightly miri test --lib the_value_is_dropped 2>&1 | tail -4
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 11 filtered out; finished in 0.14s

warning: 1 warning emitted

$ cargo +nightly miri test --lib 2>&1 | grep -c -E '^test .* ok$'
12
```

Twelve tests, still passing. Nothing failed, nothing leaked, nothing was freed twice. The only complaint out of the whole run was a warning about the `atomic` import nothing uses any more.

That is not Miri being careless. Miri ran one interleaving of those threads, on a machine whose processor gives these instructions acquire and release semantics whether the program asked for them or not; the mistake only bites on hardware with a weaker memory model, in an interleaving nobody happened to run, with a `T` whose interior writes went missing rather than one whose drop counter came out right. It is the worst kind of bug: silent on the machine you wrote it on, and a corrupted value on somebody else's.

Look at the `SAFETY` comment in that output as well. It still says the fence above pairs with every Release decrement, and there is no fence above it any more, and no release anywhere. Nothing in the toolchain noticed. A safety comment is not checked by the compiler, by clippy or by Miri — it is checked by the next person to read it, which is the entire reason the lint insists one is there.

So the orderings are argued for in prose, next to the code, and the argument is part of the implementation. Tests tell you the count is right. Miri tells you the memory is handled right. Neither of them tells you the orderings are right; you do.

## The crate as it stands

```console runnable
$ cargo test -q 2>&1 | tail -4
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.22s; merged doctests compilation took 0.22s
$ cargo clippy -q --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs examples/*.rs
  299 src/arc.rs
   14 src/lib.rs
   42 examples/limits.rs
  355 total
```

Three hundred and fifty-five lines, most of them `src/arc.rs`, and of those lines three unsafe blocks and two unsafe impls. Everything else in the crate is safe code resting on the three invariants at the top of the file, and every user of it writes no `unsafe` at all: `Arc::new`, `Arc::clone`, `Deref`, `Arc::get_mut` and a `Drop` that cleans up after itself.
## Check yourself

```quiz
id: why-the-increment-can-be-relaxed
question: "`clone` adds one to the count with `Ordering::Relaxed`, the weakest ordering there is. Why is that enough?"
options:
  - text: "The increment publishes nothing and reads nothing: the cloning thread already holds an owner, so it can already see the value, and the new owner points at the same allocation. The synchronisation that matters happens where the new owner is handed to another thread, and that carries its own ordering"
    correct: true
  - text: "Because `fetch_add` is indivisible, and indivisible operations never need an ordering"
    why: "Indivisibility and ordering are two different promises. `fetch_sub` in the drop is just as indivisible and `Relaxed` is not enough for it."
  - text: "Because the count only ever goes up in `clone`, and a number going up cannot be observed wrongly"
    why: "The count goes down in `Drop`, and the two have to agree. What makes the increment cheap is not the direction, it is that no other thread needs it in order to reach memory safely."
explain: "An ordering is a promise about what else may move across the operation. The clone needs no such promise, so it asks for none; the drop needs one, and pays for it."
```

```quiz
id: what-the-acquire-fence-is-for
question: "The last owner does a `Release` decrement, then `atomic::fence(Ordering::Acquire)`, then frees the allocation. What is the fence doing?"
options:
  - text: "Collecting every other owner's `Release` decrement: after it, everything those threads did to the value has happened, so the value can be dropped and the memory given back"
    correct: true
  - text: "Stopping another thread from cloning an owner while the allocation is being freed"
    why: "Nothing can clone at that point: the count reached zero, and an owner can only be made from an existing one. The fence is about visibility of earlier writes, not about blocking anyone."
  - text: "Making the decrement itself indivisible, which `Release` on its own does not do"
    why: "`fetch_sub` is indivisible whatever ordering it carries. The fence adds no indivisibility to it."
explain: "`AcqRel` on the decrement would do the same job, and every drop would pay for it. The fence moves that cost to the one owner that is actually going to free the allocation."
```

```quiz
id: why-get-mut-checks-the-count
question: "`get_mut` takes a `&mut Arc<T>` and gives back `Option<&mut T>`. Why is the count check in front of the unsafe block, rather than the exclusive borrow being enough on its own?"
options:
  - text: "The exclusive borrow is of that owner, not of the value: other owners can exist and be read through at the same time. Only a count of one makes this owner the only route to the value"
    correct: true
  - text: "Because `NonNull::as_mut` is an unsafe function and every unsafe function needs a check in front of it"
    why: "No rule says that. What the call needs is the argument the comment makes, and here the argument rests on the count."
  - text: "Because the count could be zero, and a count of zero means the allocation has already been freed"
    why: "A count of zero cannot be seen from a thread holding an owner: by invariant 2 the count is never zero while an owner exists. The case being ruled out is a count above one."
explain: "This is the one number that can be trusted — one, read from a thread holding an owner — and the whole of `get_mut` is built on it. Anything else, and the answer is `None`."
```

```quiz
id: the-two-bounds-on-send-and-sync
question: "Both unsafe impls read `unsafe impl<T: Send + Sync> … for Arc<T> {}`. Why does `Send` for `Arc<T>` need `T: Sync` as well as `T: Send`?"
options:
  - text: "Sending an owner to another thread means two threads hold owners and can read the same `T` through `Deref` at once, which is what `Sync` means — and whichever of them is last also drops the `T`, which is what `Send` means"
    correct: true
  - text: "It does not really need `Sync`; the bound is there to keep the two impls looking the same"
    why: "Drop it and an `Arc<Cell<u8>>` could be sent to another thread, leaving two threads reading and writing one `Cell` — a data race in safe code."
  - text: "Because the count is an `AtomicUsize`, and atomics require both bounds from the type around them"
    why: "The count asks nothing of `T`: it is an atomic, which is `Sync` by itself. Both bounds are about the value, not the bookkeeping."
explain: "The compiler cannot work these out, because a raw pointer tells it nothing about who may touch what it points at. Writing them by hand means making the argument by hand."
```

```quiz
id: what-the-phantomdata-stands-for
question: "The pointer's second field is `marker: PhantomData<Inner<T>>`, not `PhantomData<&Inner<T>>`. What does the difference say?"
options:
  - text: "That an `Arc<T>` owns an `Inner<T>` rather than borrowing one, so the drop checker treats a dropped `Arc<T>` as something that may drop a `T`"
    correct: true
  - text: "That the pointer is never null, which is what lets `Option<Arc<T>>` be the size of a pointer"
    why: "That is `NonNull`'s doing, in the other field. `PhantomData` holds nothing and affects no layout."
  - text: "That the allocation outlives every owner, which is invariant 1"
    why: "No field can state an invariant: invariants are kept by the code. The marker only tells the compiler what kind of relationship the raw pointer stands for."
explain: "The ring needed no such field, because it held its elements in an allocation the compiler could see it owned. Here the ownership is shared and the pointer is raw, so the type says it out loud."
```

```quiz
id: what-miri-did-not-catch
question: "With the `Release` taken off the decrement and the fence deleted, all twelve tests still pass under Miri. What should be concluded?"
options:
  - text: "That tests and Miri check the count and the memory, and nobody checks the orderings: the argument in the comment is the only thing standing behind them"
    correct: true
  - text: "That the fence was never needed, since nothing fails without it"
    why: "Nothing failed in one interleaving, on a processor that gives these instructions acquire and release semantics whether or not the program asked. The mistake shows up on weaker hardware, with a value whose interior writes go missing."
  - text: "That Miri does not run the threads in a test, so concurrency bugs are outside what it can see"
    why: "It does run them — both threaded tests passed under it. What it ran was one of the possible interleavings, which is not the same as all of them."
explain: "Look at the `SAFETY` comment in that run as well: it still promises a fence that is no longer there, and no tool in the toolchain noticed. A safety comment is checked by the next person to read it."
```
## Tasks

```task
id: the-counts
title: One more owner, one owner fewer
goal: |
  `~/lab/arc` holds this lesson's crate with two holes in `src/arc.rs`: the bodies of `Clone::clone` and `Drop::drop` are each a `todo!`. Write both — they are the pair that keeps invariant 2, and neither of them is right without the other.

  - `clone` gives back a second `Arc` pointing at the same allocation, with the count one higher. It must not touch the value, and it must refuse to let the count go round: `assert!` on a margin, not on `usize::MAX`.
  - `drop` takes one off the count. The owner that takes it to zero drops the value and frees the allocation; every other owner returns without touching the allocation again, because by then it may already be gone.
  - The decrement cannot be `Relaxed`, and the free must wait for everything the other owners did to the value. Either a `Release` decrement with an `Acquire` fence in front of the free, or an `AcqRel` decrement, and say in the `SAFETY` comment which one you chose and why.
  - Until `drop` is written the suite does not merely fail, it aborts: a `todo!` in a destructor panics while the test is already unwinding from its own panic, and a panic during unwinding ends the process. That is worth seeing once.
  - `cargo +nightly miri test --lib` passes, which is where a count that is one too low frees the allocation early, and one too high leaks it.
hints:
  - "`fetch_add` and `fetch_sub` both give back the value the count had *before* the operation. So the last owner is the one whose `fetch_sub` gives back one, not zero."
  - "The increment can be the cheapest ordering there is. Nothing learns anything from the count going up that it needs in order to read memory safely."
  - "`atomic::fence(Ordering::Acquire)` is already imported through the `self` in the atomic `use` line. It belongs between the decrement and the free, and it is paid for by one owner in the lifetime of the allocation."
  - "`Box::from_raw(self.ptr.as_ptr())` takes the allocation back; dropping the box it gives you drops the count, drops the value and frees the memory, once. Invariant 1 is what makes that call sound."
  - "After a decrement that did not give back one, there is nothing safe to do but return — not a read of the count, not a line of logging. Another owner may have freed the allocation in the meantime."
folder: /home/learner/lab/arc
setup: |
  @include shared/arc.sh
  arc_counts_todo
checks:
  - name: the twelve tests and the doc test pass
    run: |
      cd /home/learner/lab/arc || exit 0
      grep -q 'fn the_value_is_dropped_once_by_the_last_owner' src/arc.rs && grep -q 'fn a_hundred_clones_on_four_threads_leave_the_count_right' src/arc.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/arcc.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/arcc.test)"
      grep -c -E '^test result: ok\. (12|1) passed' /var/tmp/arcc.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: miri frees the allocation once, and leaks nothing
    run: |
      cd /home/learner/lab/arc || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/arcc.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error|leaked' /var/tmp/arcc.miri)"
      grep -c -E '^test result: ok\. 12 passed' /var/tmp/arcc.miri
    expect: |
      miri clean
      1
    timeout: 300
  - name: the count is kept atomically, and the free waits for the other owners
    run: |
      cd /home/learner/lab/arc || exit 0
      grep -q -E 'count\.fetch_add\(1,' src/arc.rs && echo "the clone adds one, indivisibly" || echo "the clone does not add to the count with fetch_add"
      grep -q -E 'fetch_sub\(1, Ordering::(Release|AcqRel|SeqCst)\)' src/arc.rs && echo "the decrement is not relaxed" || echo "the decrement carries no ordering the free can rely on"
      grep -q -E 'fence\(Ordering::(Acquire|SeqCst)\)' src/arc.rs || grep -q -E 'fetch_sub\(1, Ordering::(AcqRel|SeqCst)\)' src/arc.rs && echo "the free waits" || echo "nothing makes the other owners' writes visible before the free"
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/arcc.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/arcc.clippy)"
    expect: |
      the clone adds one, indivisibly
      the decrement is not relaxed
      the free waits
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/arc
  python3 - <<'PY'
  p = "src/arc.rs"
  t = open(p).read()
  clone = [
      '        let old = self.inner().count.fetch_add(1, Ordering::Relaxed);',
      '        assert!(old < usize::MAX / 2, "the owner count overflowed");',
      '        Arc {',
      '            ptr: self.ptr,',
      '            marker: PhantomData,',
      '        }',
  ]
  drop_body = [
      '        if self.inner().count.fetch_sub(1, Ordering::Release) != 1 {',
      '            return;',
      '        }',
      '        atomic::fence(Ordering::Acquire);',
      '        // SAFETY: the count went from one to zero, so this is the last owner: by invariant 2 no',
      '        // other `Arc` exists, and by invariant 3 nobody else will free the allocation. The fence',
      '        // above pairs with every Release decrement, so everything the other owners did to the',
      '        // value happened before this drop. `Box::from_raw` takes back the allocation `Box::leak`',
      '        // gave out, and dropping that box drops the value and frees the memory, once.',
      '        unsafe { drop(Box::from_raw(self.ptr.as_ptr())) };',
  ]
  t = t.replace('        todo!("one more owner of the same allocation")', "\n".join(clone))
  t = t.replace('        todo!("one owner fewer, and the last one frees it")', "\n".join(drop_body))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-allocation-and-the-only-owner
title: The allocation, and the only owner
goal: |
  The crate is whole again except for two bodies in `src/arc.rs`: `Arc::new` and `Arc::get_mut` are each a `todo!`. Write both.

  - `new` makes one allocation holding the count and the value, and gives back the `Arc` that is its first owner. No `unsafe` is needed anywhere in it.
  - The count it starts at is not a free choice: `Drop` reads it, and every other number leaks the allocation or frees it early.
  - `get_mut` gives back an exclusive reference to the value when the caller's owner is the only owner, and `None` otherwise. The check comes first, and the `SAFETY` comment on the unsafe block has to say why an exclusive reference cannot alias — both halves of it, the count and the `&mut Arc<T>`.
  - `cargo run --example limits` prints the table, the four budgets and one owner at each end, and `cargo +nightly miri test --lib` passes.
hints:
  - "`Box::new` asks for the memory, `Box::leak` gives back a `&'static mut Inner<T>` and forgets the box, and `NonNull::from` turns that reference into the pointer. All three are safe calls."
  - "The `Arc` coming out of `new` is one owner, and nothing else points at the allocation yet."
  - "`Arc::count(this)` is the reading to compare against, and it is exact in the only case that matters: a thread holding an owner nobody else has a clone of."
  - "`this.ptr.as_mut()` gives a `&mut Inner<T>`, and the value is the field on it. `as_mut` is unsafe and needs `&mut self`, which `this` already is."
  - "Nothing stops `get_mut` being handed an owner with four others alive. That case is what the `Option` in the return type is for."
folder: /home/learner/lab/arc
setup: |
  @include shared/arc.sh
  arc_owner_todo
checks:
  - name: the twelve tests and the doc test pass
    run: |
      cd /home/learner/lab/arc || exit 0
      grep -q 'fn get_mut_is_none_while_the_value_is_shared' src/arc.rs && grep -q 'fn one_owner_has_a_count_of_one' src/arc.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/arco.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/arco.test)"
      grep -c -E '^test result: ok\. (12|1) passed' /var/tmp/arco.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: four workers and one table, with one owner at each end
    run: |
      cd /home/learner/lab/arc || exit 0
      cargo run -q --offline --example limits > /var/tmp/arco.limits 2>&1 || echo "the example fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/arco.limits)"
      grep -c -E '^worker [1-4] may send [0-9]+$' /var/tmp/arco.limits
      sed -n '1p;6p' /var/tmp/arco.limits
    expect: |
      4
      steady allows 50 a second, owners 1
      owners now 1
    timeout: 300
  - name: miri reads the value through every reference, and the lint is clean
    run: |
      cd /home/learner/lab/arc || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/arco.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error|leaked' /var/tmp/arco.miri)"
      grep -c -E '^test result: ok\. 12 passed' /var/tmp/arco.miri
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/arco.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/arco.clippy)"
    expect: |
      miri clean
      1
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/arc
  python3 - <<'PY'
  p = "src/arc.rs"
  t = open(p).read()
  make = [
      '        let inner = Box::new(Inner {',
      '            count: AtomicUsize::new(1),',
      '            value,',
      '        });',
      '        Arc {',
      '            ptr: NonNull::from(Box::leak(inner)),',
      '            marker: PhantomData,',
      '        }',
  ]
  get_mut = [
      '        if Arc::count(this) != 1 {',
      '            return None;',
      '        }',
      '        // SAFETY: the count is one and `this` is an owner, so `this` is the only owner, and no',
      '        // other thread can make one without a clone of it. `&mut Arc<T>` says nothing else is',
      '        // using this owner either, so no other reference to the value exists.',
      '        Some(unsafe { &mut this.ptr.as_mut().value })',
  ]
  t = t.replace('        todo!("one allocation, with one owner")', "\n".join(make))
  t = t.replace('        todo!("the value, if this is the only owner")', "\n".join(get_mut))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo run --example limits
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```
