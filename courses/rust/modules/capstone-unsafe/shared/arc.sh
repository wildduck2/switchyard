# shared/arc.sh: the `arc` crate as lesson 4 leaves it. Like ring.sh, every function writes the
# crate from scratch, so a setup is also a reset and a task that broke the pointer starts whole.
A=/home/learner/lab/arc

# arc_full: the finished crate, counts and orderings written out
arc_full() {
  mkdir -p $A/src $A/examples
  cat > $A/Cargo.toml <<'TOML'
[package]
name = "arc"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  cat > $A/src/lib.rs <<'RS'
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
RS
  cat > $A/src/arc.rs <<'RS'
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

impl<T> Arc<T> {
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

impl<T> Deref for Arc<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.inner().value
    }
}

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

impl<T: fmt::Debug> fmt::Debug for Arc<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(&**self, f)
    }
}

#[cfg(test)]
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
        let first = Arc::new(7);
        let second = Arc::clone(&first);
        let third = Arc::clone(&first);
        assert_eq!(Arc::count(&first), 3);
        drop(second);
        assert_eq!(Arc::count(&first), 2);
        drop(third);
        assert_eq!(Arc::count(&first), 1);
    }

    #[test]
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

    #[test]
    fn the_value_stays_while_any_owner_is_left() {
        let dropped = AtomicUsize::new(0);
        let kept = Arc::new(Noisy(&dropped));
        for _ in 0..10 {
            let passing = Arc::clone(&kept);
            drop(passing);
        }
        assert_eq!(dropped.load(Ordering::SeqCst), 0);
        assert_eq!(Arc::count(&kept), 1);
    }

    #[test]
    fn get_mut_is_none_while_the_value_is_shared() {
        let mut first = Arc::new(7);
        let second = Arc::clone(&first);
        assert!(Arc::get_mut(&mut first).is_none());
        drop(second);
        assert!(Arc::get_mut(&mut first).is_some(), "the only owner again");
    }

    #[test]
    fn get_mut_hands_the_value_over_when_there_is_one_owner() {
        let mut only = Arc::new(vec![1, 2, 3]);
        Arc::get_mut(&mut only).expect("the only owner").push(4);
        assert_eq!(*only, [1, 2, 3, 4]);
    }

    #[test]
    fn every_thread_can_hold_a_clone() {
        let shared = Arc::new(vec![1, 2, 3, 4]);
        let sums: Vec<i32> = thread::scope(|scope| {
            let handles: Vec<_> = (0..8)
                .map(|_| {
                    let mine = Arc::clone(&shared);
                    scope.spawn(move || mine.iter().sum::<i32>())
                })
                .collect();
            handles
                .into_iter()
                .map(|handle| handle.join().expect("a thread that read the value"))
                .collect()
        });
        assert_eq!(sums, [10; 8]);
        assert_eq!(Arc::count(&shared), 1, "every clone went with its thread");
    }

    #[test]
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

    #[test]
    fn the_debug_line_is_the_value() {
        let shared = Arc::new(vec![1, 2]);
        assert_eq!(format!("{shared:?}"), "[1, 2]");
    }

    #[test]
    fn an_arc_can_be_sent_and_shared_when_its_value_can() {
        fn needs_send<T: Send>() {}
        fn needs_sync<T: Sync>() {}
        needs_send::<Arc<Vec<i32>>>();
        needs_sync::<Arc<Vec<i32>>>();
    }
}
RS
  cat > $A/examples/limits.rs <<'RS'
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
RS
}

# arc_counts_todo: the finished crate with `Clone::clone` and `Drop::drop` left to write
arc_counts_todo() {
  arc_full
  python3 - $A/src/arc.rs <<'PATCH'
import sys
p = sys.argv[1]
t = open(p).read()
def cut(t, head, tail, body):
    a = t.index(head) + len(head)
    b = t.index(tail, a)
    return t[:a] + body + t[b:]
t = cut(t, "\n    fn clone(&self) -> Arc<T> {\n", "\n    }\n}",
        '        todo!("one more owner of the same allocation")')
t = cut(t, "\n    fn drop(&mut self) {\n", "\n    }\n}",
        '        todo!("one owner fewer, and the last one frees it")')
open(p, "w").write(t)
PATCH
}

# arc_owner_todo: the finished crate with `new` and `get_mut` left to write
arc_owner_todo() {
  arc_full
  python3 - $A/src/arc.rs <<'PATCH'
import sys
p = sys.argv[1]
t = open(p).read()
def cut(t, head, tail, body):
    a = t.index(head) + len(head)
    b = t.index(tail, a)
    return t[:a] + body + t[b:]
t = cut(t, "    pub fn new(value: T) -> Arc<T> {\n", "\n    }\n\n    /// How many owners",
        '        todo!("one allocation, with one owner")')
t = cut(t, "    pub fn get_mut(this: &mut Arc<T>) -> Option<&mut T> {\n",
        "\n    }\n\n    /// A shared look at the allocation",
        '        todo!("the value, if this is the only owner")')
open(p, "w").write(t)
PATCH
}

# arc_unwrap: lesson 5's crate, with `try_unwrap` and the two examples the lesson runs under Miri
arc_unwrap() {
  mkdir -p $A/src $A/examples
  cat > $A/Cargo.toml <<'TOML'
[package]
name = "arc"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  cat > $A/src/lib.rs <<'RS'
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
RS
  cat > $A/src/arc.rs <<'RS'
//! The pointer itself: one allocation, one count, and the orderings that hold it together.

use std::fmt;
use std::marker::PhantomData;
use std::mem;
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

impl<T> Arc<T> {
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

    /// The value itself, if this is the only owner, and the owner back if it is not
    ///
    /// ```
    /// use arc::Arc;
    ///
    /// let only = Arc::new(String::from("mine"));
    /// assert_eq!(Arc::try_unwrap(only).expect("the only owner"), "mine");
    ///
    /// let first = Arc::new(7);
    /// let second = Arc::clone(&first);
    /// let first = Arc::try_unwrap(first).expect_err("two owners");
    /// assert_eq!(Arc::count(&first), 2);
    /// assert!(Arc::ptr_eq(&first, &second));
    /// ```
    pub fn try_unwrap(this: Arc<T>) -> Result<T, Arc<T>> {
        if this
            .inner()
            .count
            .compare_exchange(1, 0, Ordering::Relaxed, Ordering::Relaxed)
            .is_err()
        {
            return Err(this);
        }
        atomic::fence(Ordering::Acquire);
        let ptr = this.ptr;
        mem::forget(this);
        // SAFETY: the count went from one to zero, so this was the only owner: by invariant 2 no
        // other `Arc` exists, and by invariant 3 nobody else will free the allocation. The fence
        // above pairs with every Release decrement, as it does in `Drop`. `forget` keeps that drop
        // from taking the count down a second time, and `Box::from_raw` takes back the allocation
        // `Box::leak` gave out: moving the `Inner` out of that box hands over the value, drops the
        // count and frees the memory, once.
        let inner = unsafe { Box::from_raw(ptr.as_ptr()) };
        let Inner { count: _, value } = *inner;
        Ok(value)
    }

    /// A shared look at the allocation
    fn inner(&self) -> &Inner<T> {
        // SAFETY: by invariant 1 the pointer is live, and by invariants 2 and 3 the allocation
        // outlives every owner that points at it — including `self`, which the reference borrows.
        unsafe { self.ptr.as_ref() }
    }
}

impl<T> Deref for Arc<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.inner().value
    }
}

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

impl<T: fmt::Debug> fmt::Debug for Arc<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(&**self, f)
    }
}

#[cfg(test)]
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
        let first = Arc::new(7);
        let second = Arc::clone(&first);
        let third = Arc::clone(&first);
        assert_eq!(Arc::count(&first), 3);
        drop(second);
        assert_eq!(Arc::count(&first), 2);
        drop(third);
        assert_eq!(Arc::count(&first), 1);
    }

    #[test]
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

    #[test]
    fn the_value_stays_while_any_owner_is_left() {
        let dropped = AtomicUsize::new(0);
        let kept = Arc::new(Noisy(&dropped));
        for _ in 0..10 {
            let passing = Arc::clone(&kept);
            drop(passing);
        }
        assert_eq!(dropped.load(Ordering::SeqCst), 0);
        assert_eq!(Arc::count(&kept), 1);
    }

    #[test]
    fn get_mut_is_none_while_the_value_is_shared() {
        let mut first = Arc::new(7);
        let second = Arc::clone(&first);
        assert!(Arc::get_mut(&mut first).is_none());
        drop(second);
        assert!(Arc::get_mut(&mut first).is_some(), "the only owner again");
    }

    #[test]
    fn get_mut_hands_the_value_over_when_there_is_one_owner() {
        let mut only = Arc::new(vec![1, 2, 3]);
        Arc::get_mut(&mut only).expect("the only owner").push(4);
        assert_eq!(*only, [1, 2, 3, 4]);
    }

    #[test]
    fn every_thread_can_hold_a_clone() {
        let shared = Arc::new(vec![1, 2, 3, 4]);
        let sums: Vec<i32> = thread::scope(|scope| {
            let handles: Vec<_> = (0..8)
                .map(|_| {
                    let mine = Arc::clone(&shared);
                    scope.spawn(move || mine.iter().sum::<i32>())
                })
                .collect();
            handles
                .into_iter()
                .map(|handle| handle.join().expect("a thread that read the value"))
                .collect()
        });
        assert_eq!(sums, [10; 8]);
        assert_eq!(Arc::count(&shared), 1, "every clone went with its thread");
    }

    #[test]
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

    #[test]
    fn the_debug_line_is_the_value() {
        let shared = Arc::new(vec![1, 2]);
        assert_eq!(format!("{shared:?}"), "[1, 2]");
    }

    #[test]
    fn an_arc_can_be_sent_and_shared_when_its_value_can() {
        fn needs_send<T: Send>() {}
        fn needs_sync<T: Sync>() {}
        needs_send::<Arc<Vec<i32>>>();
        needs_sync::<Arc<Vec<i32>>>();
    }

    #[test]
    fn try_unwrap_hands_the_value_over_to_the_only_owner() {
        let only = Arc::new(String::from("mine"));
        assert_eq!(Arc::try_unwrap(only).expect("the only owner"), "mine");
    }

    #[test]
    fn try_unwrap_gives_the_owner_back_when_the_value_is_shared() {
        let first = Arc::new(7);
        let second = Arc::clone(&first);
        let first = Arc::try_unwrap(first).expect_err("two owners");
        assert_eq!(Arc::count(&first), 2, "the owner came back whole");
        assert!(Arc::ptr_eq(&first, &second));
        drop(second);
        assert_eq!(
            Arc::try_unwrap(first).expect("the only owner again"),
            7,
            "and the value comes out once nobody else holds it"
        );
    }

    #[test]
    fn the_value_is_not_dropped_when_it_is_unwrapped() {
        let dropped = AtomicUsize::new(0);
        let only = Arc::new(Noisy(&dropped));
        let value = Arc::try_unwrap(only).expect("the only owner");
        assert_eq!(
            dropped.load(Ordering::SeqCst),
            0,
            "the value came out, it was not dropped"
        );
        drop(value);
        assert_eq!(
            dropped.load(Ordering::SeqCst),
            1,
            "once, when the caller let it go"
        );
    }
}
RS
  cat > $A/examples/limits.rs <<'RS'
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
RS
  cat > $A/examples/counts.rs <<'RS'
//! Four threads, a hundred clones each, and the count at the end: a run worth repeating under more
//! than one schedule.

use arc::Arc;
use std::thread;

fn main() {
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
    println!("owners at the end {}", Arc::count(&shared));
}
RS
  cat > $A/examples/leak.rs <<'RS'
//! An owner that is forgotten rather than dropped, so the count never reaches zero.

use arc::Arc;
use std::mem;

fn main() {
    let shared = Arc::new(vec![1, 2, 3]);
    let extra = Arc::clone(&shared);
    println!("owners {}", Arc::count(&shared));
    mem::forget(extra);
    println!(
        "owners after one of them is forgotten {}",
        Arc::count(&shared)
    );
    drop(shared);
    println!("the last owner went, and the count stopped at one");
}
RS
}

# arc_unwrap_todo: lesson 5 with the body of `try_unwrap` left to write
arc_unwrap_todo() {
  arc_unwrap
  python3 - $A/src/arc.rs <<'PATCH'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    pub fn try_unwrap(this: Arc<T>) -> Result<T, Arc<T>> {\n"
a = t.index(head) + len(head)
b = t.index("\n    }\n\n    /// A shared look at the allocation", a)
open(p, "w").write(t[:a] + '        todo!("the value itself, if this is the only owner")' + t[b:])
PATCH
}
