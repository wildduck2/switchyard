# shared/ring.sh: the `ring` crate as each lesson of this module leaves it. Every function writes
# its files from scratch, so a setup that calls it is also a reset, and a task that broke the crate
# starts the next one whole.
L=/home/learner/lab/ring

# ring_safe: lesson 1's crate, the ring written safely, with the invariants asserted in `check`
ring_safe() {
  mkdir -p $L/src $L/examples
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  cat > $L/src/lib.rs <<'RS'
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
RS
  cat > $L/src/ring.rs <<'RS'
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
RS
  cat > $L/examples/window.rs <<'RS'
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
RS
}

# ring_queue_todo: lesson 1 with `push` and `pop` left to write
ring_queue_todo() {
  ring_safe
  python3 - $L/src/ring.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    pub fn push(&mut self, value: T) -> Result<(), T> {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n\n    /// Take the oldest element")
t = t[:a] + '        todo!("add an element at the back")' + t[b:]
head = "    pub fn pop(&mut self) -> Option<T> {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n\n    /// A look at the oldest element")
t = t[:a] + '        todo!("take the oldest element")' + t[b:]
open(p, "w").write(t)
PY
}

# ring_check_todo: lesson 1 with `check` left to write
ring_check_todo() {
  ring_safe
  python3 - $L/src/ring.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    fn check(&self) {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n}\n\n#[cfg(test)]")
t = t[:a] + '        todo!("assert the invariants")' + t[b:]
open(p, "w").write(t)
PY
}

# ring_unsafe: lesson 2's crate, the same API over one allocation and one raw pointer
ring_unsafe() {
  mkdir -p $L/src $L/examples
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  cat > $L/src/lib.rs <<'RS'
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
RS
  cat > $L/src/ring.rs <<'RS'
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

    #[test]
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
RS
  cat > $L/examples/window.rs <<'RS'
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
RS
}

# ring_alloc_todo: lesson 2 with `with_capacity` and `Drop::drop` left to write
ring_alloc_todo() {
  ring_unsafe
  python3 - $L/src/ring.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    pub fn with_capacity(capacity: usize) -> Ring<T> {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n\n    /// How many elements it can hold")
t = t[:a] + '        todo!("ask for the room")' + t[b:]
head = "    fn drop(&mut self) {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n}\n\n// SAFETY: a `Ring<T>` owns its elements")
t = t[:a] + '        todo!("give the room back")' + t[b:]
open(p, "w").write(t)
PY
}

# ring_moves_todo: lesson 2 with the two unsafe halves of `push` and `pop` left to write
ring_moves_todo() {
  ring_unsafe
  python3 - $L/src/ring.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
a = t.index("        let back = self.slot(self.len);")
b = t.index("\n    }\n\n    /// Take the oldest element")
t = t[:a] + '        todo!("write the element into the slot after the last one")' + t[b:]
a = t.index("        // SAFETY: `head` is below `cap`")
b = t.index("\n    }\n\n    /// A look at the oldest element")
t = t[:a] + '        todo!("move the oldest element out of its slot")' + t[b:]
open(p, "w").write(t)
PY
}
