---
id: safe-api-and-iterators
title: "A safe API and iterators"
summary: "The core from the last lesson gets an API: an index that counts from the oldest element, both ends to look at and take from, and three iterators. Two of them borrow — a pointer, a shared cursor and a `PhantomData` each — and one owns the ring and needs no `unsafe` at all. `front` and `front_mut` lose their unsafe blocks on the way, `Debug` can finally show the elements, and the aliasing rule the core could only promise becomes something the borrow checker refuses to let you break."
minutes: 70
objectives:
  - "Put a safe index and both ends over a raw-pointer core, and shrink the unsafe surface while doing it"
  - "Write a borrowing iterator from a pointer, a cursor and a `PhantomData`, and say what each of the three is for"
  - "Hand out `&mut T` from an iterator without ever aliasing, and name what makes that sound"
  - "Write the owning iterator with no `unsafe` in it, by owning the thing that already frees itself"
  - "Implement `DoubleEndedIterator`, `ExactSizeIterator` and `FusedIterator`, and keep `size_hint` honest"
  - "Let the borrow checker enforce the rule the core can only promise, and watch it refuse"
sources:
  - title: "std::marker::PhantomData"
    url: https://doc.rust-lang.org/std/marker/struct.PhantomData.html
  - title: "The Rustonomicon: PhantomData"
    url: https://doc.rust-lang.org/nomicon/phantom-data.html
  - title: "The Rustonomicon: subtyping and variance"
    url: https://doc.rust-lang.org/nomicon/subtyping.html
  - title: "The Rustonomicon: iterators for Vec"
    url: https://doc.rust-lang.org/nomicon/vec/vec-into-iter.html
  - title: "std::iter::DoubleEndedIterator"
    url: https://doc.rust-lang.org/std/iter/trait.DoubleEndedIterator.html
  - title: "std::iter::FusedIterator"
    url: https://doc.rust-lang.org/std/iter/trait.FusedIterator.html
  - title: "NonNull::as_mut"
    url: https://doc.rust-lang.org/std/ptr/struct.NonNull.html#method.as_mut
---

The core is written and it holds. Four invariants, three `debug_assert`s for the three of them that can be checked, a `SAFETY` comment for the one that cannot, and fourteen tests that pass under Miri. What the core does not have is an API worth using: a queue you can push to, pop from and look at the front of, and that is all. There is no way to read the third element, no way to look at the newest one, no way to walk the elements without taking them out, and `Debug` prints the size because it has no way to reach what is inside.

That is the lesson. Everything added here is safe to call — no caller of this crate will ever write the word `unsafe` — and every piece of it rests on the same four invariants the last lesson wrote down. Two things are worth watching as it goes in. The first is that the unsafe surface does not grow in proportion to the API: `front` and `front_mut` lose their blocks on the way, because the index they are special cases of does the reading for them. The second is that the rule the core could only promise — never two references to the same element at once — stops being a promise. By the end of the lesson it is a compile error, and the code that refuses it is not ours.

The crate gains two modules: one for the iterators that borrow, one for the iterator that owns. The second has no `unsafe` in it anywhere, and that is not an accident.

## The crate root

```console runnable
$ cat src/lib.rs
//! `ring`: a queue with a fixed capacity, built twice.
//!
//! This capstone builds one data structure, and the spec is in the first lesson: a first in, first
//! out queue that holds at most the number of elements it was made with and never allocates again.
//! The first lesson wrote it in safe Rust; the second replaced the inside with one allocation and
//! one raw pointer.
//!
//! This lesson puts an API over that core: an index, both ends, and three iterators — two that
//! borrow the ring and one that owns it. Every one of them is safe to call, and none of them can be
//! made to read a slot that holds no element. The `unsafe` stays in this crate, where the
//! invariants are written down.
#![warn(missing_docs)]
#![deny(unsafe_op_in_unsafe_fn)]
#![warn(clippy::undocumented_unsafe_blocks)]

pub mod into_iter;
pub mod iter;
pub mod ring;

pub use crate::into_iter::IntoIter;
pub use crate::iter::{Iter, IterMut};
pub use crate::ring::Ring;
```

Three modules and three re-exports now. `iter` holds `Iter` and `IterMut`, the two that borrow the ring and hand out references into it; `into_iter` holds `IntoIter`, the one that takes the ring and hands out the elements themselves. They are in separate files because they are separate kinds of thing: one file needs `unsafe` on every page and the other needs none at all, and splitting them means the file that needs checking is small.

The `pub use` lines matter more than they look. `Iter` and `IterMut` appear in the signatures of `Ring::iter` and `Ring::iter_mut`, and a type in a public signature that cannot be named by the caller is a type they cannot write down — not in a `let`, not in a struct field, not in a function they want to pass one to. Re-exporting them at the root means a caller writes `ring::Iter`, the way they write `ring::Ring`, and never has to know which file it came from.

The three lints are unchanged from the last lesson, and they are the reason this lesson is a readable amount of work. `missing_docs` is why every item added below arrives with a doc comment. `unsafe_op_in_unsafe_fn` is why the two `unsafe fn` constructors in `iter.rs` still have to open a block for anything unsafe they do — they do not do anything unsafe, as it turns out, which is itself a thing to notice. And `clippy::undocumented_unsafe_blocks` is why every one of the thirteen unsafe blocks this crate ends up with carries a `SAFETY` comment, and the two `unsafe impl`s as well.

## An index that counts from the oldest element

```console runnable
$ sed -n '/A look at the element .index. places/,/^}$/p' src/ring.rs
    /// A look at the element `index` places after the oldest
    ///
    /// Index zero is the oldest element and [`len`](Ring::len) minus one the newest. There is
    /// no `Index` impl to go with it: `ring[0]` would read as a slot number, and which slot an
    /// element is in is nobody's business outside this module.
    pub fn get(&self, index: usize) -> Option<&T> {
        if index >= self.len {
            return None;
        }
        let slot = self.slot(index);
        // SAFETY: `index` is below `len`, so `slot` is inside the live region of invariant 4
        // and holds an initialised element. The reference borrows `self`, so the allocation
        // and the element both outlive it.
        Some(unsafe { self.ptr.add(slot).as_ref() })
    }

    /// The element `index` places after the oldest, to change
    pub fn get_mut(&mut self, index: usize) -> Option<&mut T> {
        if index >= self.len {
            return None;
        }
        let slot = self.slot(index);
        // SAFETY: as in `get`, and the borrow is exclusive, so the reference handed out is the
        // only one that can reach that element while it lives.
        Some(unsafe { self.ptr.add(slot).as_mut() })
    }

    /// A look at the newest element
    pub fn back(&self) -> Option<&T> {
        self.get(self.len.checked_sub(1)?)
    }

    /// The newest element, to change
    pub fn back_mut(&mut self) -> Option<&mut T> {
        self.get_mut(self.len.checked_sub(1)?)
    }

    /// Take the newest element, if there is one
    ///
    /// A ring is first in, first out, and this is the way back out of the end it went in at:
    /// what [`push`](Ring::push) just put in, `pop_back` takes out again.
    pub fn pop_back(&mut self) -> Option<T> {
        let back = self.slot(self.len.checked_sub(1)?);
        // SAFETY: `len` was not zero, so `back` is the slot of the newest element, inside the
        // live region by invariant 4. `read` moves it out, and the line below takes that slot
        // out of the live region, so nothing reads or drops it again.
        let value = unsafe { self.ptr.add(back).read() };
        self.len -= 1;
        self.check();
        Some(value)
    }

    /// The elements, oldest first
    ///
    /// ```
    /// use ring::Ring;
    ///
    /// let mut ring = Ring::with_capacity(3);
    /// ring.push(10).unwrap();
    /// ring.push(20).unwrap();
    /// let doubled: Vec<i32> = ring.iter().map(|n| n * 2).collect();
    /// assert_eq!(doubled, [20, 40]);
    /// assert_eq!(ring.len(), 2, "iterating takes nothing");
    /// ```
    pub fn iter(&self) -> Iter<'_, T> {
        // SAFETY: the pointer and the three numbers are this ring's own, so the cursor names
        // only slots inside the live region, and `&self` borrows the ring for as long as the
        // iterator lives: the elements cannot move or be dropped while it walks them.
        unsafe { Iter::new(self.ptr, Cursor::new(self.cap, self.head, self.len)) }
    }

    /// The elements, oldest first, to change
    pub fn iter_mut(&mut self) -> IterMut<'_, T> {
        // SAFETY: as in `iter`, and the borrow is exclusive, so the iterator is the only way
        // to reach the elements while it lives — which is what lets it hand out `&mut T`.
        unsafe { IterMut::new(self.ptr, Cursor::new(self.cap, self.head, self.len)) }
    }
}
```

Eight methods. Take them in order.

`get` takes an index and gives back a reference, or nothing. The index counts from the oldest element: index zero is what `pop` would take next, and `len` minus one is what was pushed last. It does not count slots. Those two numbers are the same only until the ring wraps, and after that they are different in a way no caller can predict — which is exactly why the slot number is private and the index is public.

The body is four lines. The first is the only check there is: an index at or past `len` has no element, and the method says so by returning `None`. Then `slot(index)` turns the index into a slot number, counting round, with the same arithmetic `push` uses. Then one unsafe block, and the `SAFETY` comment on it says two separate things, because two separate things have to be true:

- `index` is below `len`, so by invariant 4 the slot `slot(index)` names holds an initialised element. Without the check on the line above, this sentence is false, and `as_ref` would be building a reference to whatever bytes the allocator happened to hand over.
- the reference borrows `self`, so the ring — and therefore the allocation, and therefore the element — outlives it. `NonNull::as_ref` is happy to give a reference with any lifetime at all, including one much longer than the allocation; the lifetime in the signature of `get` is what pins it to something true.

`get_mut` is the same four lines with `as_mut` in place of `as_ref` and one extra clause in the comment: the borrow is exclusive. That clause is doing real work. `as_mut` hands out a `&mut T`, and a `&mut T` is a promise that nothing else can reach that element while it lives. Nothing in the pointer arithmetic can make that promise; `&mut self` in the signature can, because the compiler enforces it at every call site.

There is no `Index` impl, and the doc comment says why. `ring[0]` reads as a slot number to anyone who has seen an array, and the slot a given element is in is this module's business. The other reason is that `Index` panics when it is out of range, and a ring that is asked for an element it does not have is not a bug worth killing a program over — `None` is the better answer, and `get` is the method that can give it.

`back` and `back_mut` are one line each, and the line is the only interesting part: `self.len.checked_sub(1)?`. The `?` is doing the empty check. On a ring with no elements, `len` is zero, `checked_sub(1)` is `None`, and the `?` returns `None` from `back` before `get` is ever called. On a ring with three, it is `Some(2)`, the `?` unwraps it, and `get(2)` gives back the newest element. One line, no branch written by hand, and no chance of an underflow on a `usize` — which would have been a panic in a debug build and a very large index in a release one.

`pop_back` is the way out of the end the elements came in at. It is `pop`, with the other end, and the three lines are in the same careful order. `slot(self.len.checked_sub(1)?)` is the newest element's slot, with the same `?` doing the empty check. `read` moves the element out, leaving the bytes where they are. Then `len` comes down by one, and the moment it does, that slot is outside the live region and nothing will read or drop it again. Nothing between the `read` and the `len` can panic — there is nothing between them at all — and that is what keeps the element from being dropped twice if a caller's code unwinds past here.

The last two methods are the ones this lesson is really about, and they are the ones whose `unsafe` block does not read anything. `iter` hands the ring's pointer and three numbers to `Iter::new` and gives the result back. `Iter::new` is an `unsafe fn`, so calling it needs a block, and the `SAFETY` comment on that block is not about memory at all: it says that the numbers are this ring's own, so the cursor can only name slots inside the live region, and that `&self` keeps the ring borrowed for as long as the iterator lives. Those are the two things `Iter::new` asks for in its own `# Safety` section. The unsafety has moved to a boundary, and the boundary is a pair of sentences that can be checked by reading two functions.

`iter_mut` is the same, with `&mut self`, and the extra clause is the same clause as in `get_mut`: the borrow is exclusive, so the iterator is the only way to reach the elements while it lives. That is what makes it sound for the iterator to hand out `&mut T`.

The doc comment on `iter` carries an example, which is the second doc test in this crate. It pushes two numbers, doubles them through the iterator into a `Vec`, and then checks that the ring still has both elements — because that is the thing a reader wants to know about a method called `iter` on a queue, and an assertion is a better way to say it than a sentence.

## Two blocks go away

```console runnable
$ sed -n '/A look at the oldest element/,/^    }$/p' src/ring.rs
    /// A look at the oldest element
    pub fn front(&self) -> Option<&T> {
        self.get(0)
    }
$ sed -n '/The oldest element, to change/,/^    }$/p' src/ring.rs
    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        self.get_mut(0)
    }
```

`front` and `front_mut` were five lines each and had an `unsafe` block each. They are now one line each and have none. The behaviour is identical: `get(0)` checks `0 >= len`, which is true exactly when the ring is empty, and reads the slot `slot(0)` names, which is the head.

This is worth more than two lines of code. The old `front` made its own argument about why reading the head slot was sound, and that argument was a near-copy of the one in `pop`, and a near-copy is the kind of thing that stays behind when the original changes. There is now one function in this crate that turns an index into a reference, and one `SAFETY` comment that says why it may. Every other read of an element goes through it.

The count, for the record: `ring.rs` has nine `unsafe` blocks and two `unsafe impl`s, `iter.rs` has four blocks and two `unsafe fn` of its own, and `into_iter.rs` has nothing. Thirteen blocks for a public API of seventeen methods and three iterators, and every one of them names the invariant it leans on.

## The cursor, and the two iterators that borrow

```console runnable
$ cat src/iter.rs
//! The two borrowing iterators, and the cursor they share.
//!
//! Neither of these owns anything. Each holds the ring's pointer, a [`Cursor`] over the slots it
//! has not handed out yet, and a `PhantomData` that says what that pointer stands for — which is
//! what ties the references they give out to the borrow of the ring they were made from.

use std::iter::FusedIterator;
use std::marker::PhantomData;
use std::ptr::NonNull;

/// Which slots an iterator has left to visit, and in what order
///
/// A cursor is three numbers and no pointer: the capacity it counts round, the slot the next
/// element from the front is in, and how many are left. Taking from the front moves `head` on;
/// taking from the back only takes one off `left`, because the back is always `head + left - 1`
/// counting round. The two ends meet when `left` reaches zero, and neither can walk past the
/// other, which is what makes each slot come out exactly once.
pub(crate) struct Cursor {
    cap: usize,
    head: usize,
    left: usize,
}

impl Cursor {
    /// A cursor over `left` elements from `head`, counting round `cap`
    pub(crate) fn new(cap: usize, head: usize, left: usize) -> Cursor {
        Cursor { cap, head, left }
    }

    /// How many elements have not been handed out
    pub(crate) fn left(&self) -> usize {
        self.left
    }

    /// The slot of the next element from the front, taken out of the cursor
    pub(crate) fn take_front(&mut self) -> Option<usize> {
        if self.left == 0 {
            return None;
        }
        let slot = self.head;
        self.head = (self.head + 1) % self.cap;
        self.left -= 1;
        Some(slot)
    }

    /// The slot of the next element from the back, taken out of the cursor
    pub(crate) fn take_back(&mut self) -> Option<usize> {
        if self.left == 0 {
            return None;
        }
        self.left -= 1;
        Some((self.head + self.left) % self.cap)
    }
}

/// A borrowing iterator over a ring, oldest first
///
/// Made by [`Ring::iter`](crate::Ring::iter), or by `for element in &ring`. It hands out `&T`, and
/// the ring stays borrowed for as long as the iterator and for as long as any reference it gave.
pub struct Iter<'a, T> {
    ptr: NonNull<T>,
    cursor: Cursor,
    /// What the pointer stands for: a shared borrow of the ring's elements, lasting `'a`
    marker: PhantomData<&'a T>,
}

impl<'a, T> Iter<'a, T> {
    /// An iterator over the slots the cursor names
    ///
    /// # Safety
    ///
    /// `ptr` has to be the ring's pointer and `cursor` its live region, and the ring has to stay
    /// borrowed and unchanged for `'a` — which is what taking `&'a self` in
    /// [`Ring::iter`](crate::Ring::iter) arranges.
    pub(crate) unsafe fn new(ptr: NonNull<T>, cursor: Cursor) -> Iter<'a, T> {
        Iter {
            ptr,
            cursor,
            marker: PhantomData,
        }
    }
}

impl<'a, T> Iterator for Iter<'a, T> {
    type Item = &'a T;

    fn next(&mut self) -> Option<&'a T> {
        let slot = self.cursor.take_front()?;
        // SAFETY: the slot came from the cursor, so it is inside the allocation and holds a live
        // element by invariant 4, and the cursor will not name it again. The ring is borrowed for
        // `'a`, so nothing can move, drop or change that element while the reference lives.
        Some(unsafe { self.ptr.add(slot).as_ref() })
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        (self.cursor.left(), Some(self.cursor.left()))
    }
}

impl<'a, T> DoubleEndedIterator for Iter<'a, T> {
    fn next_back(&mut self) -> Option<&'a T> {
        let slot = self.cursor.take_back()?;
        // SAFETY: as in `next`, with the slot taken off the other end of the same cursor.
        Some(unsafe { self.ptr.add(slot).as_ref() })
    }
}

impl<T> ExactSizeIterator for Iter<'_, T> {}

impl<T> FusedIterator for Iter<'_, T> {}

/// A borrowing iterator that hands out each element to change, oldest first
///
/// Made by [`Ring::iter_mut`](crate::Ring::iter_mut), or by `for element in &mut ring`. The ring is
/// borrowed exclusively for as long as the iterator, so the `&mut T` it gives out are the only way
/// to reach the elements while it lives.
pub struct IterMut<'a, T> {
    ptr: NonNull<T>,
    cursor: Cursor,
    /// What the pointer stands for: an exclusive borrow of the ring's elements, lasting `'a`
    marker: PhantomData<&'a mut T>,
}

impl<'a, T> IterMut<'a, T> {
    /// An iterator over the slots the cursor names
    ///
    /// # Safety
    ///
    /// As [`Iter::new`], and the borrow has to be exclusive: nothing else may reach the elements
    /// for `'a`, which is what taking `&'a mut self` in
    /// [`Ring::iter_mut`](crate::Ring::iter_mut) arranges.
    pub(crate) unsafe fn new(ptr: NonNull<T>, cursor: Cursor) -> IterMut<'a, T> {
        IterMut {
            ptr,
            cursor,
            marker: PhantomData,
        }
    }
}

impl<'a, T> Iterator for IterMut<'a, T> {
    type Item = &'a mut T;

    fn next(&mut self) -> Option<&'a mut T> {
        let slot = self.cursor.take_front()?;
        // SAFETY: the slot came from the cursor, so it holds a live element by invariant 4, and the
        // cursor hands each slot out once: no two of these references can be alive for the same
        // element. The ring is borrowed exclusively for `'a`, so nothing else can reach it at all.
        Some(unsafe { self.ptr.add(slot).as_mut() })
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        (self.cursor.left(), Some(self.cursor.left()))
    }
}

impl<'a, T> DoubleEndedIterator for IterMut<'a, T> {
    fn next_back(&mut self) -> Option<&'a mut T> {
        let slot = self.cursor.take_back()?;
        // SAFETY: as in `next`, with the slot taken off the other end of the same cursor.
        Some(unsafe { self.ptr.add(slot).as_mut() })
    }
}

impl<T> ExactSizeIterator for IterMut<'_, T> {}

impl<T> FusedIterator for IterMut<'_, T> {}
```

Read `Cursor` first. It is three numbers and no pointer: the capacity to count round, the slot the next element from the front is in, and how many elements have not been handed out. It cannot read memory, it cannot dereference anything, and the worst a bug in it can do on its own is return the wrong `usize`. That is the point of separating it: the arithmetic that decides which slots an iterator touches is forty lines of safe code that can be read in one sitting, and every `&T` and `&mut T` this crate hands out of an iterator rests on it.

`take_front` is the front half. An empty cursor gives `None`. Otherwise the slot is the current head, the head moves on one — counting round `cap`, the same `%` as `slot` — and `left` comes down by one. Note what it does not do: it does not touch the ring, it does not check the ring's `len`, and it does not know the ring exists. It hands out a number and forgets it.

`take_back` is the back half, and the order of its two lines is the whole trick. It takes one off `left` first, and then the slot it returns is `head + left`, counting round. On a cursor of three elements starting at head 2 of a capacity-4 ring, the first `take_back` makes `left` 2 and returns slot 0 — which is `2 + 2` counting round 4, the third element. Had it returned `head + left` before the subtraction it would have named the slot one past the end of the live region, which is uninitialised memory, and the `SAFETY` comments in the iterators would all have been quietly false.

The two ends meet, and neither passes the other, because both of them give up the moment `left` is zero. That is the property that makes each slot come out exactly once, and the property every `&mut T` from `IterMut` depends on.

Then `Iter`. Three fields:

- `ptr`, the ring's pointer. Copied, not borrowed — the iterator does not keep a reference to the ring, which is what lets it hand out references that outlive it.
- `cursor`, which slots are left.
- `marker`, a `PhantomData<&'a T>`, which holds nothing.

The `PhantomData` is the field a reader stops at, so it is worth being precise about what it is for. Without it, `'a` and `T` appear nowhere in the struct's fields, and the compiler rejects the struct outright: an unused type or lifetime parameter is an error, not a warning. With it, the compiler treats an `Iter<'a, T>` as a thing that holds a `&'a T` for every purpose that matters:

- the borrow checker keeps the ring borrowed for as long as the iterator lives, so the ring cannot be pushed to, popped from, moved or dropped while it walks;
- the variance is the variance of `&'a T`, which is covariant in both — an `Iter<'long, T>` can be used where an `Iter<'short, T>` is wanted, which is what a reader expects of a shared iterator;
- the drop checker knows the iterator may read a `T`, which matters for a `T` that borrows.

It is a zero-sized field that costs nothing at run time and says all of that at compile time. The pointer alone says none of it.

`Iter::new` is `unsafe` because there is no way to check what it needs. It takes a pointer and a cursor; whether they belong to the same ring, and whether the ring stays put for `'a`, is knowledge the caller has and the function cannot get. So the requirement goes in a `# Safety` section — `ptr` has to be the ring's, `cursor` has to be its live region, and the ring has to stay borrowed and unchanged for `'a` — and one caller, `Ring::iter`, satisfies it by construction. That is the shape every well-behaved unsafe constructor has: a short list of things the caller must know, and a small number of callers who do.

`next` is four lines. `take_front` gives a slot or ends the iteration through `?`. Then the block, whose `SAFETY` comment names the three things it needs: the slot came from the cursor so it is in the allocation and live by invariant 4; the cursor will not name it again; and the ring is borrowed for `'a`, so nothing can move, drop or change the element while the reference exists. `as_ref` turns the pointer into a `&T`, and the lifetime it gets is `'a` — the one from the struct, which the `PhantomData` tied to the borrow of the ring.

`size_hint` reports the cursor's `left` as both the lower and the upper bound. It is called by `collect` to decide how much to allocate up front, and by every adaptor that wants to pass a hint along. Getting it wrong here would not be undefined behaviour — the standard library treats a hint as a hint everywhere safety is at stake — but it would make `collect` allocate the wrong amount, and it would make the next two lines lie.

`ExactSizeIterator` is the promise that the hint is exact, and its `len` is derived from `size_hint`, which is why the impl has an empty body. `FusedIterator` is the promise that an iterator which has returned `None` keeps returning `None` for ever; this one does, because an empty cursor stays empty. Neither trait is `unsafe` to implement, and neither can cause undefined behaviour when it is wrong — the trait that can is `TrustedLen`, which is `unsafe` for exactly that reason, and which this crate does not implement.

`IterMut` is `Iter` with four differences, and they are all in the same place:

- `Item` is `&'a mut T` rather than `&'a T`;
- the marker is `PhantomData<&'a mut T>`, which keeps the ring borrowed exclusively and makes the iterator invariant in `T` — a `&mut` cannot be handed out with a shorter element type, because the holder could write through it;
- `next` and `next_back` call `as_mut` rather than `as_ref`;
- the `SAFETY` comment carries the extra clause that makes a `&mut` sound: the cursor hands each slot out once, so no two of these references can be alive for the same element, and the ring is borrowed exclusively, so nothing else can reach the elements at all.

That second clause is the one to remember. It is not enforced by anything in `IterMut` — it is a property of `Cursor`, forty lines away, and the reason this lesson gave the cursor its own type instead of three fields on each iterator.

## The owning iterator

```console runnable
$ cat src/into_iter.rs
//! The owning iterator, which has no `unsafe` in it at all.
//!
//! An [`IntoIter`] holds the ring itself, and every step is a `pop` or a `pop_back`. The ring
//! already drops what it holds and frees its allocation, so there is nothing left in this file to
//! get wrong: what the iterator does not hand out is dropped when the ring inside it is.

use std::iter::FusedIterator;

use crate::ring::Ring;

/// An owning iterator over a ring, oldest first
///
/// Made by `for element in ring`, or by calling `into_iter` on a [`Ring`]. The elements it has not
/// handed out are dropped with it.
pub struct IntoIter<T> {
    ring: Ring<T>,
}

impl<T> IntoIter<T> {
    /// An iterator that owns `ring` and hands out its elements
    pub(crate) fn new(ring: Ring<T>) -> IntoIter<T> {
        IntoIter { ring }
    }
}

impl<T> Iterator for IntoIter<T> {
    type Item = T;

    fn next(&mut self) -> Option<T> {
        self.ring.pop()
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        (self.ring.len(), Some(self.ring.len()))
    }
}

impl<T> DoubleEndedIterator for IntoIter<T> {
    fn next_back(&mut self) -> Option<T> {
        self.ring.pop_back()
    }
}

impl<T> ExactSizeIterator for IntoIter<T> {}

impl<T> FusedIterator for IntoIter<T> {}
```

Forty-six lines, no `unsafe`, nothing to check. `IntoIter<T>` holds a `Ring<T>` — the whole ring, moved in — and every step is a call to a safe method. `next` is `pop`, `next_back` is `pop_back`, `size_hint` reads `len` twice.

What happens to the elements nobody asked for is the part worth sitting with. When an `IntoIter` is dropped, the `Ring` inside it is dropped, and `Ring::drop` clears what is left and frees the allocation. That code was written in the last lesson, it has a `SAFETY` comment, and Miri has run it. There is no second place where the leftovers are dropped, no `ManuallyDrop`, no `mem::forget`, and no way for this file to drop an element twice or forget one — because it never takes the elements out of the ring except through `pop`.

This is what a safe core is for. The first lesson of this module wrote the invariants down; the second made them hold; and now a whole feature arrives for free, in a file a reviewer can read in a minute and approve without thinking about allocation at all.

## Three ways to say for

```console runnable
$ sed -n '/^impl<T> IntoIterator for Ring<T>/,/^}$/p;/^impl<.a, T> IntoIterator/,/^}$/p' src/ring.rs
impl<T> IntoIterator for Ring<T> {
    type Item = T;
    type IntoIter = IntoIter<T>;

    fn into_iter(self) -> IntoIter<T> {
        IntoIter::new(self)
    }
}
impl<'a, T> IntoIterator for &'a Ring<T> {
    type Item = &'a T;
    type IntoIter = Iter<'a, T>;

    fn into_iter(self) -> Iter<'a, T> {
        self.iter()
    }
}
impl<'a, T> IntoIterator for &'a mut Ring<T> {
    type Item = &'a mut T;
    type IntoIter = IterMut<'a, T>;

    fn into_iter(self) -> IterMut<'a, T> {
        self.iter_mut()
    }
}
```

`IntoIterator` is what the `for` loop desugars to, and there are three impls because there are three things a caller might mean. `for element in ring` takes the ring and hands out `T` by value. `for element in &ring` borrows it and hands out `&T`. `for element in &mut ring` borrows it exclusively and hands out `&mut T`. Each impl is two type definitions and one line of body, and the bodies are `IntoIter::new(self)`, `self.iter()` and `self.iter_mut()`.

The borrow impls are also what clippy asks for. Having an `iter` method and no `IntoIterator for &Ring<T>` is a lint of its own, and a fair one: a type with an `iter` method that cannot be used in a `for` loop over a borrow surprises everybody. The two go together, and now they both exist.

## Debug can see the elements

```console runnable
$ sed -n '/^impl<T: fmt::Debug> fmt::Debug/,/^}$/p' src/ring.rs
impl<T: fmt::Debug> fmt::Debug for Ring<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_list().entries(self).finish()
    }
}
```

The old `Debug` printed the capacity and the length and then a pair of dots, because it had no way to reach the elements. It has one now: `f.debug_list().entries(self)` takes anything that is `IntoIterator`, and `&Ring<T>` is, so the formatter walks the elements oldest first and prints them as a list.

The bound is new. The old impl was `impl<T> fmt::Debug for Ring<T>` and worked for any `T` at all, including one that cannot be printed; the new one is `impl<T: fmt::Debug> fmt::Debug for Ring<T>`, because it prints the elements and the elements have to know how. That is a real change to the API — a `Ring<SomethingUnprintable>` can no longer be printed — and it is the kind of change worth noticing rather than discovering. The test that pinned the old line is rewritten to pin the new one: a ring holding one and two now prints as a two-element list.

## The tests

```console runnable
$ sed -n '/fn the_elements_come_out_of_the_iterator_oldest_first/,$p' src/ring.rs
    fn the_elements_come_out_of_the_iterator_oldest_first() {
        let mut ring = Ring::with_capacity(4);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        assert_eq!(ring.iter().copied().collect::<Vec<i32>>(), [1, 2, 3]);
        assert_eq!(ring.len(), 3, "iterating does not take the elements");
    }

    #[test]
    fn the_iterator_knows_how_many_are_left() {
        let mut ring = Ring::with_capacity(4);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        let mut walk = ring.iter();
        assert_eq!(walk.len(), 3);
        assert_eq!(walk.size_hint(), (3, Some(3)));
        assert_eq!(walk.next(), Some(&1));
        assert_eq!(walk.next_back(), Some(&3));
        assert_eq!(walk.len(), 1);
        assert_eq!(walk.next(), Some(&2));
        assert_eq!(walk.next(), None);
        assert_eq!(walk.next_back(), None, "the two ends met and stay met");
    }

    #[test]
    fn the_iterator_walks_round_the_wrap() {
        let mut ring = Ring::with_capacity(3);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        assert_eq!(ring.pop(), Some(1));
        assert_eq!(ring.pop(), Some(2));
        ring.push(4).unwrap();
        ring.push(5).unwrap();
        assert_eq!(ring.iter().copied().collect::<Vec<i32>>(), [3, 4, 5]);
        assert_eq!(ring.iter().rev().copied().collect::<Vec<i32>>(), [5, 4, 3]);
    }

    #[test]
    fn iter_mut_changes_the_elements_in_place() {
        let mut ring = Ring::with_capacity(4);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        for n in &mut ring {
            *n *= 10;
        }
        assert_eq!(ring.iter().copied().collect::<Vec<i32>>(), [10, 20, 30]);
        if let Some(newest) = ring.iter_mut().next_back() {
            *newest = 0;
        }
        assert_eq!(ring.back(), Some(&0));
    }

    #[test]
    fn the_index_counts_from_the_oldest_element() {
        let mut ring = Ring::with_capacity(3);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        assert_eq!(ring.pop(), Some(1));
        ring.push(4).unwrap();
        assert_eq!(
            ring.get(0),
            Some(&2),
            "index zero is the oldest, not slot zero"
        );
        assert_eq!(ring.get(2), Some(&4));
        assert_eq!(ring.get(3), None);
        *ring.get_mut(1).expect("a second element") = 7;
        assert_eq!(ring.iter().copied().collect::<Vec<i32>>(), [2, 7, 4]);
    }

    #[test]
    fn the_newest_element_can_be_looked_at_and_taken() {
        let mut ring: Ring<i32> = Ring::with_capacity(3);
        assert_eq!(ring.back(), None);
        assert_eq!(ring.pop_back(), None);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        assert_eq!(ring.back(), Some(&3));
        if let Some(newest) = ring.back_mut() {
            *newest = 30;
        }
        assert_eq!(ring.pop_back(), Some(30));
        assert_eq!(ring.pop(), Some(1));
        assert_eq!(ring.pop_back(), Some(2));
        assert!(
            ring.is_empty(),
            "taken from both ends until there was nothing left"
        );
    }

    #[test]
    fn a_borrowing_loop_leaves_the_ring_alone() {
        let mut ring = Ring::with_capacity(4);
        for n in 1..=3 {
            ring.push(n).unwrap();
        }
        let mut total = 0;
        for n in &ring {
            total += n;
        }
        assert_eq!(total, 6);
        assert_eq!(ring.len(), 3);
        assert_eq!(ring.pop(), Some(1), "the ring is still there to pop from");
    }

    #[test]
    fn the_owning_iterator_hands_the_elements_over() {
        let mut ring = Ring::with_capacity(4);
        for word in ["one", "two", "three"] {
            ring.push(word.to_string()).unwrap();
        }
        let words: Vec<String> = ring.into_iter().collect();
        assert_eq!(words, ["one", "two", "three"]);
    }

    #[test]
    fn what_the_owning_iterator_leaves_is_dropped_with_it() {
        let dropped = Arc::new(AtomicUsize::new(0));
        let mut ring = Ring::with_capacity(4);
        for _ in 0..4 {
            ring.push(Noisy(Arc::clone(&dropped))).unwrap();
        }
        let mut walk = ring.into_iter();
        drop(walk.next());
        drop(walk.next_back());
        assert_eq!(dropped.load(Ordering::SeqCst), 2);
        assert_eq!(walk.len(), 2);
        drop(walk);
        assert_eq!(
            dropped.load(Ordering::SeqCst),
            4,
            "the two that were left went with the iterator"
        );
    }
}
```

Nine new tests, and the thirteen from the last lesson are untouched.

- **the_elements_come_out_of_the_iterator_oldest_first** is the simple case, and its second assertion is the one that earns its keep: after iterating, the ring still has three elements. An iterator that quietly drained the ring would pass the first line.
- **the_iterator_knows_how_many_are_left** walks both ends of one iterator. `len` is three, then one after a `next` and a `next_back`, and the last element comes out of the front. Then two calls to `next` and one to `next_back` at the end, all `None` — which is the `FusedIterator` promise, written as a test rather than trusted.
- **the_iterator_walks_round_the_wrap** builds a ring whose head is not at slot zero, by filling it, popping twice and pushing twice. The elements come out in the order they went in, and `rev` gives them back to front. This is the test that would fail if `take_back` subtracted in the wrong order.
- **iter_mut_changes_the_elements_in_place** multiplies every element by ten through a `for` loop over `&mut ring`, then reaches the newest one with `iter_mut().next_back()` and sets it to zero. The changes are read back through `iter` and `back`, so the test proves the writes landed in the ring rather than in a copy.
- **the_index_counts_from_the_oldest_element** is the one that distinguishes an index from a slot. The ring is wrapped first, so index zero and slot zero are different, and then `get(0)`, `get(2)`, `get(3)` and `get_mut(1)` are all checked. An implementation that read slots directly would pass none of it.
- **the_newest_element_can_be_looked_at_and_taken** starts on an empty ring, where `back` and `pop_back` both give `None`, and then takes elements from both ends until there is nothing left.
- **a_borrowing_loop_leaves_the_ring_alone** sums a ring in a `for` loop over `&ring` and then pops from it, which only compiles if the borrow ended with the loop.
- **the_owning_iterator_hands_the_elements_over** collects a ring of `String` into a `Vec`, which moves each element out exactly once — a type that frees a buffer, so a double move would show up as a double free under Miri.
- **what_the_owning_iterator_leaves_is_dropped_with_it** is the one that matters most. A ring of four drop-counting values, two taken out of the iterator and dropped, then the iterator itself dropped with two still in it. The count goes two, then four. If `IntoIter` leaked what it held, the second assertion would say two.

## Running it

```console runnable
$ cargo test
   Compiling ring v0.1.0 (/home/learner/lab/ring)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.71s
     Running unittests src/lib.rs (target/debug/deps/ring-af15c7e36da9ff59)

running 23 tests
test ring::tests::a_borrowing_loop_leaves_the_ring_alone ... ok
test ring::tests::a_full_ring_gives_the_element_back ... ok
test ring::tests::a_new_ring_is_empty_and_knows_its_room ... ok
test ring::tests::a_ring_is_sendable_and_shareable_when_its_elements_are ... ok
test ring::tests::a_ring_can_be_drained_on_another_thread ... ok
test ring::tests::a_ring_of_nothing_is_refused - should panic ... ok
test ring::tests::a_ring_that_went_round_many_times_keeps_its_order ... ok
test ring::tests::an_empty_ring_pops_nothing_however_often_it_is_asked ... ok
test ring::tests::clear_takes_the_elements_and_keeps_the_room ... ok
test ring::tests::iter_mut_changes_the_elements_in_place ... ok
test ring::tests::the_debug_line_is_the_elements_in_order ... ok
test ring::tests::the_elements_are_dropped_with_the_ring ... ok
test ring::tests::the_elements_come_out_of_the_iterator_oldest_first ... ok
test ring::tests::the_elements_go_round_the_slots ... ok
test ring::tests::the_front_is_the_oldest_element ... ok
test ring::tests::the_index_counts_from_the_oldest_element ... ok
test ring::tests::a_ring_with_no_room_is_refused - should panic ... ok
test ring::tests::the_iterator_knows_how_many_are_left ... ok
test ring::tests::the_iterator_walks_round_the_wrap ... ok
test ring::tests::the_newest_element_can_be_looked_at_and_taken ... ok
test ring::tests::the_owning_iterator_hands_the_elements_over ... ok
test ring::tests::what_goes_in_comes_out_in_the_order_it_went ... ok
test ring::tests::what_the_owning_iterator_leaves_is_dropped_with_it ... ok

test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests ring

running 2 tests
test src/ring.rs - ring::Ring (line 16) ... ok
test src/ring.rs - ring::Ring<T>::iter (line 224) ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.67s; merged doctests compilation took 0.66s
```

Twenty-three tests and two doc tests. The two `should panic` tests are still there, the thread test is still there, and the three-second Miri run below covers every one of them.

## A window with a mean

```console runnable
$ cat examples/mean.rs
//! The mean of the last few readings, with the window kept in a ring.

use ring::Ring;

fn main() {
    let mut window = Ring::with_capacity(5);
    for reading in [12.0, 15.5, 11.0, 18.0, 14.5, 13.0, 16.0_f64] {
        if window.is_full() {
            window.pop();
        }
        window.push(reading).unwrap();
        let mean = window.iter().sum::<f64>() / window.len() as f64;
        let oldest = window.front().copied().unwrap_or_default();
        println!(
            "{reading:5.1} -> {} in the window, mean {mean:5.2}, oldest {oldest:5.1}",
            window.len()
        );
    }
    for reading in &mut window {
        *reading = reading.round();
    }
    let rounded: Vec<String> = window.iter().map(|r| format!("{r:.0}")).collect();
    println!("rounded: {}", rounded.join(" "));
    let biggest = window.into_iter().reduce(f64::max).unwrap_or_default();
    println!("biggest: {biggest:.1}");
}
$ cargo run -q --example mean
 12.0 -> 1 in the window, mean 12.00, oldest  12.0
 15.5 -> 2 in the window, mean 13.75, oldest  12.0
 11.0 -> 3 in the window, mean 12.83, oldest  12.0
 18.0 -> 4 in the window, mean 14.12, oldest  12.0
 14.5 -> 5 in the window, mean 14.20, oldest  12.0
 13.0 -> 5 in the window, mean 14.40, oldest  15.5
 16.0 -> 5 in the window, mean 14.50, oldest  11.0
rounded: 11 18 15 13 16
biggest: 18.0
```

The example is the API in use, and it uses all three iterators.

The loop keeps a window of the last five readings: when the window is full the oldest is popped, then the new reading goes in, and the mean comes from `window.iter().sum::<f64>()` divided by the length. For the first five readings the window grows and the oldest stays at twelve; from the sixth on, the window is full, each new reading pushes one out, and the oldest walks forward — fifteen and a half, then eleven.

Then `for reading in &mut window` rounds every element in place, through `IterMut`, and the rounded values are read back through `iter` and joined — eleven, eighteen, fifteen, thirteen, sixteen, which is what fourteen and a half rounds to in the middle of the list. The last line moves the ring into `into_iter` and reduces it with `f64::max`, which hands each element over by value and drops nothing, because there is nothing left to drop.

Nine lines of iterator work, none of it aware that the elements live in a hand-rolled allocation.

## What the API will not let you write

```console runnable
$ cat examples/aliasing.rs
//! Two elements to change at once, which the borrow checker does not allow.

use ring::Ring;

fn main() {
    let mut ring = Ring::with_capacity(2);
    ring.push(1).unwrap();
    ring.push(2).unwrap();
    let oldest = ring.get_mut(0).expect("an oldest element");
    let newest = ring.get_mut(1).expect("a newest element");
    *oldest += *newest;
}
$ cargo build --example aliasing 2>&1 | head -20
   Compiling ring v0.1.0 (/home/learner/lab/ring)
error[E0499]: cannot borrow `ring` as mutable more than once at a time
  --> examples/aliasing.rs:10:18
   |
 9 |     let oldest = ring.get_mut(0).expect("an oldest element");
   |                  ---- first mutable borrow occurs here
10 |     let newest = ring.get_mut(1).expect("a newest element");
   |                  ^^^^ second mutable borrow occurs here
11 |     *oldest += *newest;
   |     ------------------ first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `ring` (example "aliasing") due to 1 previous error
```

This is the lesson's last point, and it is the reason the previous sections were worth the trouble. The example asks for two elements to change at once, which is the one thing the core cannot survive: two `&mut` to the same allocation, with the compiler's aliasing rules broken and Miri's report waiting at the end of it.

It does not get that far. The error is E0499, the borrow checker's, raised from the signature of `get_mut` alone: the first borrow of the ring is still in use on the third line, so the second cannot be taken. No unsafe code ran. No unsafe code was even compiled. The thing that refused the program is the same thing that refuses it for `Vec` and `HashMap`, and it refuses it because `get_mut` takes `&mut self` and gives back a reference whose lifetime is tied to that borrow.

That is the whole trade this capstone is about. The core promises four invariants about memory it owns, and keeps those promises in thirteen small blocks with thirteen comments. The API's job is to make the promises impossible to break from outside — and the way it does that is not with checks at run time, but by choosing signatures the borrow checker can reason about.

## Under Miri, again

```console runnable
$ cargo +nightly miri test --lib 2>&1 | tail -6
test ring::tests::the_owning_iterator_hands_the_elements_over ... ok
test ring::tests::what_goes_in_comes_out_in_the_order_it_went ... ok
test ring::tests::what_the_owning_iterator_leaves_is_dropped_with_it ... ok

test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.18s
```

All twenty-three tests, three and a bit seconds. Miri is reading every pointer the iterators build, every reference they hand out, and every drop at the end of a test, and it has nothing to say.

What would it have said? If `take_back` had named a slot one past the live region, an out-of-bounds read of uninitialised memory. If the cursor had handed the same slot to `IterMut` twice, two `&mut` to one place, which its aliasing model rejects on the second one. If `IntoIter` had dropped the ring and then popped from it, a use after free. None of those can happen now, but none of them are impossible by inspection either — which is why the suite runs under Miri rather than only under `cargo test`.

## Clean

```console runnable
$ cargo clippy -q --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs examples/*.rs
   46 src/into_iter.rs
  167 src/iter.rs
   22 src/lib.rs
  613 src/ring.rs
   26 examples/mean.rs
   24 examples/window.rs
  898 total
```

Clippy with warnings as errors, including the lint that insists on a `SAFETY` comment over every one of the thirteen blocks, and `cargo fmt --check` with nothing to change.

Six hundred and thirteen lines in `ring.rs`, of which about two hundred and forty are tests; a hundred and sixty-seven in `iter.rs`; forty-six in `into_iter.rs`, with no `unsafe` in any of them. The next lesson does the whole exercise again from the other end: a reference-counted pointer, where the thing being shared is a count rather than a queue, and where the rules are about atomics rather than about slots.

## Check yourself

```quiz
id: what-the-phantomdata-does
question: "`Iter<'a, T>` holds a `NonNull<T>`, a `Cursor` and a `PhantomData<&'a T>`. What is the third field for?"
options:
  - text: "It is what makes `'a` and `T` used: the struct is a shared borrow of `T` lasting `'a` as far as the compiler is concerned, so the borrow checker ties the iterator to the ring, and `Iter` is covariant in `T` rather than invariant"
    correct: true
  - text: "It makes the struct zero-sized, so an iterator costs nothing to pass around"
    why: "`PhantomData` is zero-sized, but the struct also holds a pointer and three numbers. The field is there for the type system, not for the size."
  - text: "It stops the pointer being used after the ring is dropped, by holding a copy of it"
    why: "It holds nothing at all. What stops the use after the drop is the borrow the lifetime stands for — and the lifetime is only in the signature because this field puts it in the type."
explain: "Without it, `'a` and `T` are unused parameters and the struct does not compile. With it, the compiler treats an `Iter<'a, T>` as something that borrows `T` for `'a`: the ring stays borrowed, and the variance is the variance of `&'a T`."
```

```quiz
id: each-slot-once
question: "`IterMut::next` hands out a `&'a mut T` taken from a raw pointer. What makes that sound, rather than two mutable references to the same element?"
options:
  - text: "The cursor takes each slot out of itself as it names it, so no slot is named twice, and the ring is borrowed exclusively for `'a`, so nothing else can reach the elements while the iterator lives"
    correct: true
  - text: "`as_mut` takes `&mut self`, so the compiler has already checked it"
    why: "That borrow is of the iterator, not of the element. It stops two `next` calls overlapping; it says nothing about whether two different slots are really different."
  - text: "Each reference is dropped before the next call to `next`, so only one is alive at a time"
    why: "Nothing drops them: the whole point of `&'a mut T` rather than `&mut T` is that the caller can keep every reference the iterator hands out — `collect::<Vec<&mut T>>()` is allowed."
explain: "The cursor is the proof. It is a tiny piece of arithmetic that can be read in one sitting, and every `&mut` the iterator gives out rests on it — which is why it is worth keeping it that small."
```

```quiz
id: the-owning-one-has-no-unsafe
question: "`IntoIter<T>` holds a `Ring<T>` and nothing else. Why does its file need no `unsafe`?"
options:
  - text: "Every step is `pop` or `pop_back`, which are safe to call, and the ring it owns already drops what it still holds and frees its allocation — so the elements left over need no special handling"
    correct: true
  - text: "Because an owning iterator never reads memory it does not own, and that is the only thing `unsafe` is for"
    why: "It reads memory it owns through `pop`, which is full of `unsafe` — in `ring.rs`. The point is not that there is no unsafe code, it is that this file does not have to write any."
  - text: "Because `T` has to be `Copy` for the elements to be handed out by value"
    why: "No bound: `pop` moves the element out, which works for any `T`. The test that counts drops uses a type that is not `Copy`."
explain: "This is what the two files are for. `ring.rs` keeps the invariants, and once it keeps them, code that only calls its safe methods — including the iterator that owns it — gets them for free."
```

```quiz
id: size-hint-is-a-promise
question: "What would go wrong if `size_hint` returned `(0, None)` for these iterators, or a number that was simply too big?"
options:
  - text: "Nothing unsound: `size_hint` is a hint, and the standard library only trusts it for things like allocation sizes. But `ExactSizeIterator::len` is derived from it, so `len` would lie, and `collect` would allocate the wrong amount"
    correct: true
  - text: "`collect` would write past the end of the `Vec` it allocated, which is undefined behaviour"
    why: "It would not: `collect` uses the hint to reserve and then pushes, which grows if the hint was low. The trait that is allowed to be trusted for memory safety is `TrustedLen`, and it is unsafe to implement for exactly this reason."
  - text: "Nothing at all: `len` counts the elements itself, so only the allocation would suffer"
    why: "`ExactSizeIterator::len` has a default body, and that body is `size_hint`. Implementing the trait is the promise that the hint is exact."
explain: "Two different kinds of promise. A wrong `size_hint` on a safe iterator is a bug; the same wrongness under `TrustedLen` is undefined behaviour. Knowing which traits carry which kind is most of what `unsafe impl` is about."
```

```quiz
id: front-lost-its-unsafe
question: "`front` and `front_mut` are now `self.get(0)` and `self.get_mut(0)`, and two `unsafe` blocks went with them. What did that buy?"
options:
  - text: "The same argument now lives in one place instead of three: there are fewer blocks to get wrong, and the next person checking the soundness of the index has one function to read"
    correct: true
  - text: "They became safe to call, where before they were unsafe"
    why: "They were always safe to call — `pub fn front(&self)` has no `unsafe` in its signature. What changed is how much unsafe code is inside."
  - text: "They got faster, because `get` checks the index once instead of twice"
    why: "The old version checked `is_empty`, the new one checks `index >= len`. Both are one comparison, and both inline. The win is not in the generated code."
explain: "Counting unsafe blocks is a crude measure, but it is the right direction: every block is a promise somebody has to check, and a promise made once and called twice is cheaper to keep than the same promise written out twice."
```

```quiz
id: the-borrow-checker-does-the-rest
question: "The example that asked for two elements to change at once never built. What refused it?"
options:
  - text: "The borrow checker, from the signature of `get_mut` alone — the unsafe code inside it never ran, and never had to"
    correct: true
  - text: "Miri, when the example was run under it"
    why: "Miri runs programs. This one was never built, so there was nothing to run."
  - text: "`get_mut`, which returned `None` the second time because the first reference was still alive"
    why: "`get_mut` has no idea what else is alive. It could not tell you even if it wanted to — that knowledge is in the compiler, not at run time."
explain: "This is the whole point of the chapter. The core cannot stop anyone aliasing its elements; the API can, by taking `&mut self` and handing back a reference with a lifetime. The unsafe code only has to be right about what it is given."
```

## Your turn

```task
id: the-index
title: An index, and the other end
goal: |
  `~/lab/ring` holds this lesson's crate with three holes in `src/ring.rs`: the bodies of `get`, `get_mut` and `pop_back` are each a `todo!`. Everything that reads an element goes through the first two — `front`, `front_mut`, `back`, `back_mut` — so most of the suite fails. Write all three.

  - `get` gives back a reference to the element `index` places after the oldest, or `None` when there is no such element. Index zero is the oldest; the slot it is in is `slot(index)`.
  - `get_mut` is the same with an exclusive borrow.
  - `pop_back` takes the newest element out, or gives `None` on an empty ring, and leaves `len` saying what is live. Nothing may panic between the move and the bookkeeping.
  - Every `unsafe` block needs a `SAFETY` comment naming the invariant it leans on: `cargo clippy --all-targets -- -D warnings` is checking.
  - `cargo +nightly miri test --lib` passes, which is where an index that names the wrong slot, or a `len` left too high, shows up.
hints:
  - "`self.slot(steps)` is the slot `steps` places after the head, counting round. It is private, and it is the only arithmetic any of these three needs."
  - "`self.ptr.add(slot).as_ref()` and `.as_mut()` turn a slot into a reference; both are unsafe, and both hand out a lifetime of their own choosing, which the signature of the method pins to the borrow of `self`."
  - "`self.len.checked_sub(1)?` is the empty check for an end that counts from the back: `None` on an empty ring, and the newest element's index otherwise."
  - "`pop_back` is `pop` with the other end. Read the element out, then take one off `len` — the slot is live until that line runs, and a panic in between would let it be dropped twice."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-iter.sh
  ring_index_todo
checks:
  - name: the twenty-three tests and both doc tests pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn the_index_counts_from_the_oldest_element' src/ring.rs && grep -q 'fn the_newest_element_can_be_looked_at_and_taken' src/ring.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringi.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringi.test)"
      grep -c -E '^test result: ok\. (23|2) passed' /var/tmp/ringi.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: miri reads every reference the index hands out
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/ringi.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringi.miri)"
      grep -c -E '^test result: ok\. 23 passed' /var/tmp/ringi.miri
    expect: |
      miri clean
      1
    timeout: 300
  - name: the lint is clean, and every unsafe block says why
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringi.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringi.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  get = [
      '        if index >= self.len {',
      '            return None;',
      '        }',
      '        let slot = self.slot(index);',
      '        // SAFETY: `index` is below `len`, so `slot` is inside the live region of invariant 4',
      '        // and holds an initialised element. The reference borrows `self`, so the allocation',
      '        // and the element both outlive it.',
      '        Some(unsafe { self.ptr.add(slot).as_ref() })',
  ]
  get_mut = [
      '        if index >= self.len {',
      '            return None;',
      '        }',
      '        let slot = self.slot(index);',
      '        // SAFETY: as in `get`, and the borrow is exclusive, so the reference handed out is the',
      '        // only one that can reach that element while it lives.',
      '        Some(unsafe { self.ptr.add(slot).as_mut() })',
  ]
  pop_back = [
      '        let back = self.slot(self.len.checked_sub(1)?);',
      '        // SAFETY: `len` was not zero, so `back` is the slot of the newest element, inside the',
      '        // live region by invariant 4. `read` moves it out, and the line below takes that slot',
      '        // out of the live region, so nothing reads or drops it again.',
      '        let value = unsafe { self.ptr.add(back).read() };',
      '        self.len -= 1;',
      '        self.check();',
      '        Some(value)',
  ]
  t = t.replace('        todo!("the element at an index")', "\n".join(get))
  t = t.replace('        todo!("the element at an index, to change")', "\n".join(get_mut))
  t = t.replace('        todo!("take the newest element")', "\n".join(pop_back))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-cursor-and-the-iterators
title: The cursor, and the two iterators that borrow
goal: |
  The crate is whole again except for the six bodies the borrowing iterators are made of: `Cursor::take_front` and `Cursor::take_back` in `src/iter.rs`, and `next` and `next_back` for both `Iter` and `IterMut`. Write all six.

  - `take_front` gives the slot of the next element from the front and takes it out of the cursor; `take_back` does the same from the back. Both give `None` on a cursor with nothing left, and no slot may ever come out twice.
  - `Iter::next` and `Iter::next_back` turn a slot from the cursor into a `&'a T`; `IterMut`'s pair do the same with `&'a mut T`.
  - Each `unsafe` block gets a `SAFETY` comment, and `IterMut`'s has one clause more than `Iter`'s. Say what makes two mutable references to one element impossible.
  - `cargo run --example mean` prints the same window it did before, and `cargo +nightly miri test --lib` passes — which is where a slot handed out twice, or one past the live region, is caught.
hints:
  - "The capacity is there to count round with: the slot after `head` is `(self.head + 1) % self.cap`, which is the same arithmetic `Ring::slot` uses."
  - "`take_back` has to take one off `left` before it works out the slot. With `left` elements left, the last one is at `head + left - 1`, counting round — write it the other way and the first call names a slot outside the live region."
  - "`?` on the `Option` the cursor gives back is the whole of the end-of-iteration logic: `let slot = self.cursor.take_front()?;` and the rest of the body can assume there is an element."
  - "`self.ptr.add(slot).as_ref()` and `.as_mut()` are the two unsafe calls. `as_mut` needs `&mut self`, which `next` already has."
  - "What makes `IterMut` sound is not in `IterMut`: it is that the cursor hands each slot out at most once, and that the ring is borrowed exclusively for `'a`. Both belong in the `SAFETY` comment."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-iter.sh
  ring_cursor_todo
checks:
  - name: the twenty-three tests and both doc tests pass
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn the_iterator_walks_round_the_wrap' src/ring.rs && grep -q 'fn the_iterator_knows_how_many_are_left' src/ring.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringc.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringc.test)"
      grep -c -E '^test result: ok\. (23|2) passed' /var/tmp/ringc.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: the window of five readings, through all three iterators
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo run -q --offline --example mean > /var/tmp/ringc.mean 2>&1 || echo "the example fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringc.mean)"
      grep -c -E '^ 1[0-9]\.[0-9] -> 5 in the window' /var/tmp/ringc.mean
      grep -c -F 'mean 14.50, oldest  11.0' /var/tmp/ringc.mean
      sed -n '8p;9p' /var/tmp/ringc.mean
    expect: |
      3
      1
      rounded: 11 18 15 13 16
      biggest: 18.0
    timeout: 300
  - name: miri and clippy both pass
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/ringc.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringc.miri)"
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringc.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringc.clippy)"
    expect: |
      miri clean
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/iter.rs"
  t = open(p).read()
  take_front = [
      '        if self.left == 0 {',
      '            return None;',
      '        }',
      '        let slot = self.head;',
      '        self.head = (self.head + 1) % self.cap;',
      '        self.left -= 1;',
      '        Some(slot)',
  ]
  take_back = [
      '        if self.left == 0 {',
      '            return None;',
      '        }',
      '        self.left -= 1;',
      '        Some((self.head + self.left) % self.cap)',
  ]
  next_ref = [
      '        let slot = self.cursor.take_front()?;',
      '        // SAFETY: the slot came from the cursor, so it is inside the allocation and holds a',
      '        // live element by invariant 4, and the cursor will not name it again. The ring is',
      '        // borrowed for `\'a`, so nothing can move, drop or change it while the reference lives.',
      '        Some(unsafe { self.ptr.add(slot).as_ref() })',
  ]
  back_ref = [
      '        let slot = self.cursor.take_back()?;',
      '        // SAFETY: as in `next`, with the slot taken off the other end of the same cursor.',
      '        Some(unsafe { self.ptr.add(slot).as_ref() })',
  ]
  next_mut = [
      '        let slot = self.cursor.take_front()?;',
      '        // SAFETY: the slot came from the cursor, which hands each slot out once, so no two of',
      '        // these references can be alive for the same element. The ring is borrowed exclusively',
      '        // for `\'a`, so nothing else can reach the elements at all while this iterator lives.',
      '        Some(unsafe { self.ptr.add(slot).as_mut() })',
  ]
  back_mut = [
      '        let slot = self.cursor.take_back()?;',
      '        // SAFETY: as in `next`, with the slot taken off the other end of the same cursor.',
      '        Some(unsafe { self.ptr.add(slot).as_mut() })',
  ]
  for todo, body in (
      ('        todo!("the slot of the next element from the front")', take_front),
      ('        todo!("the slot of the next element from the back")', take_back),
      ('        todo!("a shared reference to the next element")', next_ref),
      ('        todo!("a shared reference to the last element")', back_ref),
      ('        todo!("an exclusive reference to the next element")', next_mut),
      ('        todo!("an exclusive reference to the last element")', back_mut),
  ):
      assert t.count(todo) == 1, todo
      t = t.replace(todo, "\n".join(body))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo run -q --example mean
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```
