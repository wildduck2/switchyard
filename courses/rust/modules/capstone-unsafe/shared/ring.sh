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

# ring_iter: lesson 3's crate, the safe API and the three iterators over the same core
ring_iter() {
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
RS
  cat > $L/src/ring.rs <<'RS'
//! The queue itself: one allocation, one pointer, and four invariants kept by hand.

use std::alloc::{self, Layout, handle_alloc_error};
use std::fmt;
use std::ptr::NonNull;

use crate::into_iter::IntoIter;
use crate::iter::{Cursor, Iter, IterMut};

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
        self.get(0)
    }

    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        self.get_mut(0)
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

impl<T: fmt::Debug> fmt::Debug for Ring<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_list().entries(self).finish()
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
    fn the_debug_line_is_the_elements_in_order() {
        let mut ring = Ring::with_capacity(4);
        ring.push(1).unwrap();
        ring.push(2).unwrap();
        assert_eq!(format!("{ring:?}"), "[1, 2]");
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

    #[test]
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
RS
  cat > $L/src/iter.rs <<'RS'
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
RS
  cat > $L/src/into_iter.rs <<'RS'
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
  cat > $L/examples/mean.rs <<'RS'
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
RS
}

# ring_index_todo: lesson 3 with get, get_mut and pop_back left to write
ring_index_todo() {
  ring_iter
  python3 - $L/src/ring.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
def cut(t, head, tail, body):
    a = t.index(head) + len(head)
    b = t.index(tail, a)
    return t[:a] + body + t[b:]
t = cut(t, "    pub fn get(&self, index: usize) -> Option<&T> {\n",
        "\n    }\n\n    /// The element ", '        todo!("the element at an index")')
t = cut(t, "    pub fn get_mut(&mut self, index: usize) -> Option<&mut T> {\n",
        "\n    }\n\n    /// A look at the newest element", '        todo!("the element at an index, to change")')
t = cut(t, "    pub fn pop_back(&mut self) -> Option<T> {\n",
        "\n    }\n\n    /// The elements, oldest first", '        todo!("take the newest element")')
open(p, "w").write(t)
PY
}

# ring_cursor_todo: lesson 3 with the cursor's two takers and the four iterator bodies left to write
ring_cursor_todo() {
  ring_iter
  python3 - $L/src/iter.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
def cut(t, head, tail, body):
    a = t.index(head) + len(head)
    b = t.index(tail, a)
    return t[:a] + body + t[b:]
t = cut(t, "    pub(crate) fn take_front(&mut self) -> Option<usize> {\n",
        "\n    }\n\n    /// The slot of the next element from the back",
        '        todo!("the slot of the next element from the front")')
t = cut(t, "    pub(crate) fn take_back(&mut self) -> Option<usize> {\n",
        "\n    }\n}", '        todo!("the slot of the next element from the back")')
t = cut(t, "    fn next(&mut self) -> Option<&'a T> {\n",
        "\n    }\n\n    fn size_hint", '        todo!("a shared reference to the next element")')
t = cut(t, "    fn next_back(&mut self) -> Option<&'a T> {\n",
        "\n    }\n}", '        todo!("a shared reference to the last element")')
t = cut(t, "    fn next(&mut self) -> Option<&'a mut T> {\n",
        "\n    }\n\n    fn size_hint", '        todo!("an exclusive reference to the next element")')
t = cut(t, "    fn next_back(&mut self) -> Option<&'a mut T> {\n",
        "\n    }\n}", '        todo!("an exclusive reference to the last element")')
open(p, "w").write(t)
PY
}

# ring_unwind: lesson 5's crate, with the unwind tests and a drop that gives the room back whatever
# the elements do
ring_unwind() {
  mkdir -p $L/src $L/examples $L/tests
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
RS
  cat > $L/src/ring.rs <<'RS'
//! The queue itself: one allocation, one pointer, and four invariants kept by hand.

use std::alloc::{self, Layout, handle_alloc_error};
use std::fmt;
use std::ptr::NonNull;

use crate::into_iter::IntoIter;
use crate::iter::{Cursor, Iter, IterMut};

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
        self.get(0)
    }

    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        self.get_mut(0)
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

impl<T: fmt::Debug> fmt::Debug for Ring<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_list().entries(self).finish()
    }
}

impl<T> Drop for Ring<T> {
    fn drop(&mut self) {
        /// The allocation, handed back when this goes — whether `clear` returned or panicked
        struct Room<T> {
            ptr: NonNull<T>,
            cap: usize,
        }

        impl<T> Drop for Room<T> {
            fn drop(&mut self) {
                let layout =
                    Layout::array::<T>(self.cap).expect("the layout this ring was made with");
                // SAFETY: by invariant 1 the pointer came from `alloc` with this same layout and has
                // not been freed. This guard is made once, inside the ring's own `drop`, and the ring
                // is on its way out, so nothing can reach the allocation again.
                unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };
            }
        }

        // The guard first, then the elements: an element whose own `drop` panics takes the unwind
        // out through this binding, and the room goes back on the way.
        let _room = Room {
            ptr: self.ptr,
            cap: self.cap,
        };
        self.clear();
    }
}

// SAFETY: a `Ring<T>` owns its elements and hands out references to them only through `&self` and
// `&mut self`, so sending the ring to another thread sends the elements and nothing else. A raw
// pointer is not `Send` on its own, which is the only reason this line has to be written.
unsafe impl<T: Send> Send for Ring<T> {}

// SAFETY: `&Ring<T>` can only read elements — `front_mut` and `pop` both need `&mut self` — so
// sharing a ring between threads shares `&T`, which is what `T: Sync` allows.
unsafe impl<T: Sync> Sync for Ring<T> {}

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
    fn the_debug_line_is_the_elements_in_order() {
        let mut ring = Ring::with_capacity(4);
        ring.push(1).unwrap();
        ring.push(2).unwrap();
        assert_eq!(format!("{ring:?}"), "[1, 2]");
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

    #[test]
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
RS
  cat > $L/src/iter.rs <<'RS'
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
RS
  cat > $L/src/into_iter.rs <<'RS'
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
  cat > $L/examples/mean.rs <<'RS'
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
RS
  cat > $L/tests/unwind.rs <<'RS'
//! What a panicking destructor does to a ring, and what the ring has to do anyway.
//!
//! A `Drop` that panics is allowed to lose the elements that had not been dropped yet — the
//! standard library says the same about its own collections — but it may not drop one twice, leave
//! the ring saying it holds elements it does not, or lose the allocation.

use ring::Ring;
use std::cell::Cell;
use std::panic::{self, AssertUnwindSafe};

/// An element that counts its own drop, and panics on the way out if it was told to
#[derive(Debug)]
struct Noisy<'a> {
    dropped: &'a Cell<usize>,
    bomb: bool,
}

impl Drop for Noisy<'_> {
    fn drop(&mut self) {
        self.dropped.set(self.dropped.get() + 1);
        assert!(!self.bomb, "an element's drop went wrong");
    }
}

/// Runs `body`, giving back whether it panicked, with the panic message kept out of the test output
fn quietly(body: impl FnOnce()) -> bool {
    let hook = panic::take_hook();
    panic::set_hook(Box::new(|_| {}));
    let caught = panic::catch_unwind(AssertUnwindSafe(body));
    panic::set_hook(hook);
    caught.is_err()
}

#[test]
fn clear_leaves_a_ring_that_still_knows_what_it_holds() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(4);
    for bomb in [false, true, false, false] {
        ring.push(Noisy {
            dropped: &dropped,
            bomb,
        })
        .expect("room for four");
    }
    assert!(quietly(|| ring.clear()), "the second element went off");
    assert_eq!(
        dropped.get(),
        2,
        "the first element and the one that panicked"
    );
    assert_eq!(
        ring.len(),
        2,
        "the two that clear never reached are still live"
    );
    drop(ring);
    assert_eq!(
        dropped.get(),
        4,
        "and they are dropped with the ring, once each"
    );
}

#[test]
fn the_room_goes_back_when_an_element_panics_on_the_way_out() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(4);
    for bomb in [false, false, true] {
        ring.push(Noisy {
            dropped: &dropped,
            bomb,
        })
        .expect("room for four");
    }
    assert!(quietly(move || drop(ring)), "the third element went off");
    assert_eq!(
        dropped.get(),
        3,
        "every element up to the one that panicked"
    );
}

/// Many turns round the slots, which is worth running natively and not under an interpreter
#[test]
#[cfg_attr(
    miri,
    ignore = "a million turns under Miri proves nothing the small tests do not"
)]
fn a_million_turns_leave_nothing_behind() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(8);
    for _ in 0..1_000_000 {
        if ring.is_full() {
            ring.pop();
        }
        ring.push(Noisy {
            dropped: &dropped,
            bomb: false,
        })
        .expect("room after the pop");
    }
    drop(ring);
    assert_eq!(dropped.get(), 1_000_000);
}
RS
}

# ring_unwind_todo: lesson 5 with the drop as the third lesson left it, which loses the allocation
# when an element's own drop panics
ring_unwind_todo() {
  ring_unwind
  python3 - $L/src/ring.rs <<'PATCH'
import sys
p = sys.argv[1]
t = open(p).read()
head = "impl<T> Drop for Ring<T> {\n    fn drop(&mut self) {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n}", a)
old = (
    "        self.clear();\n"
    '        let layout = Layout::array::<T>(self.cap).expect("the layout this ring was made with");\n'
    "        // SAFETY: `clear` has just dropped every element, so nothing in the allocation is live. By\n"
    "        // invariant 1 the pointer came from `alloc` with this same layout and has not been freed,\n"
    "        // and `self` is being dropped, so nothing can reach it again.\n"
    "        unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };"
)
open(p, "w").write(t[:a] + old + t[b:])
PATCH
}

# ring_capi_files: lesson 6's crate, the C boundary complete, the header not written yet
ring_capi_files() {
  mkdir -p $L/src $L/examples $L/tests $L/c $L/include
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[lib]
crate-type = ["lib", "staticlib", "cdylib"]

[dependencies]
TOML
  cat > $L/cbindgen.toml <<'TOML'
language = "C"
include_guard = "RING_H"
autogen_warning = "/* Generated by cbindgen from src/capi.rs: don't edit it by hand. */"
usize_is_size_t = true
TOML
  cat > $L/src/lib.rs <<'RS'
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
RS
  cat > $L/src/capi.rs <<'RS'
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
RS
  cat > $L/src/ring.rs <<'RS'
//! The queue itself: one allocation, one pointer, and four invariants kept by hand.

use std::alloc::{self, Layout, handle_alloc_error};
use std::fmt;
use std::ptr::NonNull;

use crate::into_iter::IntoIter;
use crate::iter::{Cursor, Iter, IterMut};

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
        self.get(0)
    }

    /// The oldest element, to change
    pub fn front_mut(&mut self) -> Option<&mut T> {
        self.get_mut(0)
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

impl<T: fmt::Debug> fmt::Debug for Ring<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_list().entries(self).finish()
    }
}

impl<T> Drop for Ring<T> {
    fn drop(&mut self) {
        /// The allocation, handed back when this goes — whether `clear` returned or panicked
        struct Room<T> {
            ptr: NonNull<T>,
            cap: usize,
        }

        impl<T> Drop for Room<T> {
            fn drop(&mut self) {
                let layout =
                    Layout::array::<T>(self.cap).expect("the layout this ring was made with");
                // SAFETY: by invariant 1 the pointer came from `alloc` with this same layout and has
                // not been freed. This guard is made once, inside the ring's own `drop`, and the ring
                // is on its way out, so nothing can reach the allocation again.
                unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };
            }
        }

        // The guard first, then the elements: an element whose own `drop` panics takes the unwind
        // out through this binding, and the room goes back on the way.
        let _room = Room {
            ptr: self.ptr,
            cap: self.cap,
        };
        self.clear();
    }
}

// SAFETY: a `Ring<T>` owns its elements and hands out references to them only through `&self` and
// `&mut self`, so sending the ring to another thread sends the elements and nothing else. A raw
// pointer is not `Send` on its own, which is the only reason this line has to be written.
unsafe impl<T: Send> Send for Ring<T> {}

// SAFETY: `&Ring<T>` can only read elements — `front_mut` and `pop` both need `&mut self` — so
// sharing a ring between threads shares `&T`, which is what `T: Sync` allows.
unsafe impl<T: Sync> Sync for Ring<T> {}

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
    fn the_debug_line_is_the_elements_in_order() {
        let mut ring = Ring::with_capacity(4);
        ring.push(1).unwrap();
        ring.push(2).unwrap();
        assert_eq!(format!("{ring:?}"), "[1, 2]");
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

    #[test]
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
RS
  cat > $L/src/iter.rs <<'RS'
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
RS
  cat > $L/src/into_iter.rs <<'RS'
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
  cat > $L/examples/mean.rs <<'RS'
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
RS
  cat > $L/tests/unwind.rs <<'RS'
//! What a panicking destructor does to a ring, and what the ring has to do anyway.
//!
//! A `Drop` that panics is allowed to lose the elements that had not been dropped yet — the
//! standard library says the same about its own collections — but it may not drop one twice, leave
//! the ring saying it holds elements it does not, or lose the allocation.

use ring::Ring;
use std::cell::Cell;
use std::panic::{self, AssertUnwindSafe};

/// An element that counts its own drop, and panics on the way out if it was told to
#[derive(Debug)]
struct Noisy<'a> {
    dropped: &'a Cell<usize>,
    bomb: bool,
}

impl Drop for Noisy<'_> {
    fn drop(&mut self) {
        self.dropped.set(self.dropped.get() + 1);
        assert!(!self.bomb, "an element's drop went wrong");
    }
}

/// Runs `body`, giving back whether it panicked, with the panic message kept out of the test output
fn quietly(body: impl FnOnce()) -> bool {
    let hook = panic::take_hook();
    panic::set_hook(Box::new(|_| {}));
    let caught = panic::catch_unwind(AssertUnwindSafe(body));
    panic::set_hook(hook);
    caught.is_err()
}

#[test]
fn clear_leaves_a_ring_that_still_knows_what_it_holds() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(4);
    for bomb in [false, true, false, false] {
        ring.push(Noisy {
            dropped: &dropped,
            bomb,
        })
        .expect("room for four");
    }
    assert!(quietly(|| ring.clear()), "the second element went off");
    assert_eq!(
        dropped.get(),
        2,
        "the first element and the one that panicked"
    );
    assert_eq!(
        ring.len(),
        2,
        "the two that clear never reached are still live"
    );
    drop(ring);
    assert_eq!(
        dropped.get(),
        4,
        "and they are dropped with the ring, once each"
    );
}

#[test]
fn the_room_goes_back_when_an_element_panics_on_the_way_out() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(4);
    for bomb in [false, false, true] {
        ring.push(Noisy {
            dropped: &dropped,
            bomb,
        })
        .expect("room for four");
    }
    assert!(quietly(move || drop(ring)), "the third element went off");
    assert_eq!(
        dropped.get(),
        3,
        "every element up to the one that panicked"
    );
}

/// Many turns round the slots, which is worth running natively and not under an interpreter
#[test]
#[cfg_attr(
    miri,
    ignore = "a million turns under Miri proves nothing the small tests do not"
)]
fn a_million_turns_leave_nothing_behind() {
    let dropped = Cell::new(0);
    let mut ring = Ring::with_capacity(8);
    for _ in 0..1_000_000 {
        if ring.is_full() {
            ring.pop();
        }
        ring.push(Noisy {
            dropped: &dropped,
            bomb: false,
        })
        .expect("room after the pop");
    }
    drop(ring);
    assert_eq!(dropped.get(), 1_000_000);
}
RS
  cat > $L/tests/capi.rs <<'RS'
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
RS
  cat > $L/c/drive.c <<'C'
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
C
  cat > $L/c/zero.c <<'C'
/* A capacity of zero: the one call the ring refuses. */
#include <stdio.h>

#include "ring.h"

int main(void) {
    RingI64 *ring = ring_i64_new(0);
    printf("ring: %s\n", ring == NULL ? "null" : "made");
    ring_i64_free(ring);
    return 0;
}
C
  cat > $L/c/twice.c <<'C'
/* The header, twice in one file: what the include guard is for. */
#include "ring.h"
#include "ring.h"

size_t (*how_many)(const RingI64 *) = ring_i64_len;
C
}

# ring_capi: lesson 6's crate, with the header cbindgen writes from it
ring_capi() {
  ring_capi_files
  (cd $L && cbindgen -q --config cbindgen.toml --crate ring --output include/ring.h)
}

# ring_capi_todo: lesson 6 with the two out-parameter functions left to write
ring_capi_todo() {
  ring_capi
  python3 - $L/src/capi.rs <<'PATCH'
import sys
p = sys.argv[1]
t = open(p).read()
nl = chr(10)
for head, hole in (
    ('pub unsafe extern "C" fn ring_i64_pop(ring: *mut RingI64, out: *mut i64) -> bool {',
     '    todo!("the oldest element, written to out")'),
    ('pub unsafe extern "C" fn ring_i64_get(ring: *const RingI64, index: usize, out: *mut i64) -> bool {',
     '    todo!("the element index places after the oldest, written to out")'),
):
    a = t.index(head) + len(head)
    b = t.index(nl + "}" + nl, a)
    t = t[:a] + nl + hole + t[b:]
open(p, "w").write(t)
PATCH
}

# ring_capi_bare: lesson 6's boundary, before the manifest, the config and the header are there
ring_capi_bare() {
  ring_capi_files
  rm -f $L/cbindgen.toml $L/include/ring.h $L/target/debug/libring.a $L/target/debug/libring.so
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "ring"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
}
