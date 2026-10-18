---
id: miri-and-tests
title: "Miri and tests"
summary: "Both crates have passed Miri at the end of every lesson. This one is about what that run is worth: what the interpreter checks, what it costs, and the two kinds of bug it finds that no test will. An aliasing violation that compiles and runs cleanly and is undefined behaviour. A destructor that panics in the middle of a drop, taking the allocation with it. A count that never reaches zero because an owner was forgotten. The fix for the second is five lines and a guard, and the only thing that can see it is Miri."
minutes: 75
objectives:
  - "Say what Miri checks, which of the invariants it cannot check, and what it costs to run"
  - "Read a Stacked Borrows report: the access, the tag, where it came from and what invalidated it"
  - "Write unwind tests with `catch_unwind`, a drop counter and a quiet panic hook"
  - "Keep a panicking destructor from losing the allocation, with a guard that frees the room on the way out"
  - "Hand the value back to the only owner with a compare-exchange, and say why `forget` is part of it"
  - "Run both crates under Tree Borrows, strict provenance, symbolic alignment and several schedules"
sources:
  - title: "Miri"
    url: https://github.com/rust-lang/miri
  - title: "Stacked Borrows"
    url: https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md
  - title: "std::panic::catch_unwind"
    url: https://doc.rust-lang.org/std/panic/fn.catch_unwind.html
  - title: "std::panic::set_hook"
    url: https://doc.rust-lang.org/std/panic/fn.set_hook.html
  - title: "The Rustonomicon: unwinding"
    url: https://doc.rust-lang.org/nomicon/unwinding.html
  - title: "AtomicUsize::compare_exchange"
    url: https://doc.rust-lang.org/std/sync/atomic/struct.AtomicUsize.html#method.compare_exchange
  - title: "std::mem::forget"
    url: https://doc.rust-lang.org/std/mem/fn.forget.html
---

Every lesson in this capstone has ended the same way: the tests pass, then `cargo +nightly miri test` passes, then clippy. The second of those three has been doing most of the work and has not been explained. This lesson explains it, and then uses it on the two things that have not been tested yet.

Miri is an interpreter. It takes the same MIR the compiler would turn into machine code and runs it itself, keeping track of things a processor does not: which allocation every pointer came from, whether that allocation is still live, which borrow a reference was derived from and whether that borrow is still the one in charge of those bytes. When a program does something the language says it may not — read a slot that holds no element, free an allocation twice, write through a reference that another reference has taken over, leave an allocation behind at the end of the run — the interpreter stops and says where. That is the whole of what it offers, and for a crate with `unsafe` in it, it is worth more than the rest of the toolchain put together.

What it is not is a prover. It checks the run it is given: the tests you wrote, with the values you chose, on one interleaving of the threads you spawned. Everything the last lesson said about the orderings still holds — a decrement that is too weak will not be caught here. And it is slow, which is the price of watching every access, so knowing which runs are worth its time is part of using it.

Then the two untested things. The first is a panic. Every unsafe block in both crates has been written as if the code around it runs to completion, and a destructor is allowed to panic: an element whose own `Drop` goes wrong unwinds out through the middle of the ring's drop, which is where a stack frame that was going to free an allocation stops existing. The second is a leak. Nothing in the test suites can tell whether the ring gave its room back or whether the pointer's count reached zero, because a leak is not a wrong answer — the program says nothing and ends. Both are Miri's to find, and this lesson goes looking.
## What the interpreter costs

The ring is where it was at the end of the third lesson, and the pointer where the fourth left it. Start with the two runs side by side:

```console runnable
$ time cargo test -q 2>&1 | grep -E '^test result'
test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

real	0m1.411s
user	0m1.557s
sys	0m0.672s
$ time cargo +nightly miri test 2>&1 | grep -E '^test result|^real|^user|Preparing|doctest'
test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.18s
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.16s
all doctests ran in 0.19s; merged doctests compilation took 0.02s

real	0m5.921s
user	0m5.678s
sys	0m0.401s
```

Twenty-three unit tests and two doc tests, half a second natively and about two and a half under the interpreter. Four or five times, on a crate this small — and that factor is the thing to keep in mind rather than the seconds, because it is paid per instruction. A test that fills and drains a ring a million times takes a tenth of a second natively and minutes under Miri, which is why one of the tests written later in this lesson is marked to be skipped there.

Two details in that output are worth not misreading.

The first is `+nightly`. Miri is a rustup component for the nightly toolchain, because it is built on the compiler's own internals rather than on a stable interface. `cargo +nightly miri test` builds the crate again with that toolchain into a separate directory, so the first run after a change pays for a build the ordinary `cargo test` has already done.

The second is the duration the harness prints. Under Miri the lib tests say they finished in 3.18 seconds while the whole command took 2.4 seconds of real time — because a program running under the interpreter gets the interpreter's clock, not the machine's, and a duration measured inside the program is measured in Miri's own time. The `real` line from the shell is the one to believe.

What those two commands check is also different, and that is the whole point. `cargo test` runs the assertions. Miri runs them too, and while it does, it tracks every allocation and every pointer: which allocation each pointer came from, whether that allocation is still live, which borrow the pointer was derived from, whether anything has taken those bytes over since, and — when the program ends — whether anything that was allocated was never given back. Three of the ring's four invariants are inside its reach. The fourth, the one that says which slots hold elements, is not: Miri does not know what the ring means by a live region. It only knows that reading uninitialised memory is not allowed, which is the part of invariant 4 that has teeth.

## Two references, one element

Here is the kind of bug all of that machinery is for. It compiles without a warning, it runs, and it prints a sensible answer:

```console runnable
$ cat examples/alias.rs
//! Two exclusive references to one element, one of them laundered through a raw pointer. It
//! builds, it runs, and it is undefined behaviour.

use ring::Ring;

fn main() {
    let mut ring = Ring::with_capacity(4);
    ring.push(10).unwrap();
    ring.push(20).unwrap();
    let first: *mut i32 = ring.get_mut(0).expect("the oldest element");
    let again = ring.get_mut(0).expect("the oldest element");
    *again += 1;
    // SAFETY: there is none. The second borrow above is the only live reference to this element,
    // and writing through the first one is exactly what no two `&mut` may do.
    unsafe { *first += 1 };
    println!("{ring:?}");
}
$ cargo run -q --example alias
[12, 20]
$ cargo +nightly miri run -q --example alias 2>&1 | head -24
error: Undefined Behavior: attempting a read access using <588> at alloc300[0x0], but that tag does not exist in the borrow stack for this location
   --> examples/alias.rs:15:14
    |
 15 |     unsafe { *first += 1 };
    |              ^^^^^^^^^^^ this error occurs as part of an access at alloc300[0x0..0x4]
    |
    = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
    = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <588> was created by a SharedReadWrite retag at offsets [0x0..0x4]
   --> examples/alias.rs:10:27
    |
 10 |     let first: *mut i32 = ring.get_mut(0).expect("the oldest element");
    |                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: <588> was later invalidated at offsets [0x0..0x4] by a Unique retag
   --> src/ring.rs:194:23
    |
194 |         Some(unsafe { self.ptr.add(slot).as_mut() })
    |                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

Read the example first, because the interesting thing is why the compiler lets it through. `ring.get_mut(0)` borrows the ring exclusively and gives back a `&mut i32` that borrows it for as long as the reference lives. Coercing that reference into a `*mut i32` throws the lifetime away: a raw pointer borrows nothing, so the borrow of the ring ends at the end of that statement. The second `get_mut` is then perfectly legal — there is no live reference for it to conflict with, as far as the borrow checker can see — and the write through `first` on the line after is a write through a raw pointer, which the compiler has agreed not to ask questions about.

So `cargo run` prints the ring with both increments in it and nothing complains. The element went from ten to eleven to twelve, and if this were a real crate it would ship.

Then the interpreter. The report has four parts, and each one is a question answered:

- **What happened.** A read access at offset zero of an allocation, using the tag numbered 588, and that tag is not in the borrow stack for those bytes any more. The line is the write through `first` — `+= 1` reads before it writes, which is why a read is what it caught.
- **Where the tag came from.** The `let first` line, where a `SharedReadWrite` retag happened: that is what making a raw pointer out of a reference does.
- **What invalidated it.** A `Unique` retag at `src/ring.rs:194`, which is the line in `get_mut` that turns a slot into a `&mut T`. The second call to `get_mut` took those bytes over, which pushes the old tag off the stack.
- **What the rules are.** Two help lines saying this is a potential bug and that the Stacked Borrows rules it violated are still experimental, with a link to the model.

The shape of that report is worth learning, because every aliasing bug in a crate like this one produces it: a pointer made in one place, taken over in a second, used again in a third. Note where the blame lands. Miri names a line in `src/ring.rs` as the invalidator, and that line is not wrong — the mistake is in the example. The library line is only what did the taking over, and in a report about your own crate it is usually the safe method doing exactly what it is supposed to do.

The example is a demonstration and not part of the crate: it is deleted as soon as it has made its point.

## A destructor that panics

Everything in both crates so far has been written as if the code around each `unsafe` block runs to the end. A destructor is allowed to panic, and that assumption is where it breaks. The ring's `Drop` drops the elements and then frees the allocation; if an element's own `Drop` panics, the unwinding takes the whole frame with it, and the line that frees the allocation never runs.

So the crate gains a test file about panics:

```console runnable
$ cat tests/unwind.rs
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
$ cargo test -q --test unwind 2>&1 | tail -4
running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.07s
```

The pieces, in order:

`Noisy` is an element that counts its own drop and panics on the way out if it was told to. The counter is a `Cell<usize>` rather than an atomic because an integration test is one thread and a `Cell` is the cheapest interior mutability there is. It derives `Debug` because `push` gives the element back inside an `Err` when the ring is full, and `expect` has to be able to print that. The panic itself is an `assert!` on the flag, which keeps the message in one place.

`quietly` is three lines of plumbing worth having in any crate that tests panics. `panic::catch_unwind` runs a closure and turns a panic into an `Err` instead of letting it leave the test. `AssertUnwindSafe` around the closure is needed because `&mut Ring<T>` and `&Cell<usize>` are not `UnwindSafe`: that bound is a lint about state that might be left half-finished, not a safety property, and asserting it is the right answer when the test's whole job is to check what the state looks like afterwards. The hook is swapped for one that prints nothing while the closure runs, because the default hook writes the panic message and a note about backtraces to the terminal, and a test that expects a panic should not leave that in the output. Putting the old hook back matters just as much: a test that fails for a real reason has to be able to say so.

The first test is about `clear`. Four elements, the second of them a bomb, and `clear` walks them from the oldest. The panic comes out, and then three assertions say what the ring has to look like: two elements dropped — the first one and the bomb — and `len` saying two, because the two that `clear` never reached are still there and still owned. That is not an accident of the implementation, it is what makes the ring usable after the panic: `clear` is a loop of `pop`, and `pop` takes the element out of the live region before the element is dropped, so the one that panicked had already been accounted for. Dropping the ring then drops the remaining two, once each, which is what the last assertion checks.

The second test is about the drop itself. Three elements with the bomb last, and the ring dropped inside the closure, so the panic comes out of `Drop::drop`. Every element up to and including the bomb was dropped, which is all a test can see from outside.

The third test is the one that is worth running natively and not under an interpreter: a million turns round an eight-slot ring. `#[cfg_attr(miri, ignore = "…")]` adds the `ignore` attribute only when the `miri` cfg is set, which Miri sets while it compiles the crate. Natively the test runs; under Miri it is reported as ignored with that reason printed next to it.

All three pass. They pass with the drop the ring already has, and they pass with the one the next section writes, which is exactly the problem.

## What the old drop loses

Here is the drop as the third lesson left it, and the same test file under Miri:

```console runnable
$ sed -n '/^impl<T> Drop for Ring<T>/,/^}$/p' src/ring.rs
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
$ cargo +nightly miri test --test unwind 2>&1 | sed -n '/^test result/,/^error: aborting/p'
test result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.39s

error: memory leaked: alloc49286 (Rust heap, size: 64, align: 8), allocated here:
  --> src/ring.rs:70:28
   |
70 |         let ptr = unsafe { alloc::alloc(layout) };
   |                            ^^^^^^^^^^^^^^^^^^^^
   |
   = note: stack backtrace:
           0: ring::Ring::<Noisy<'_>>::with_capacity
               at src/ring.rs:70:28: 70:48
           1: the_room_goes_back_when_an_element_panics_on_the_way_out
               at tests/unwind.rs:67:20: 67:42
           2: the_room_goes_back_when_an_element_panics_on_the_way_out::{closure#0}
               at tests/unwind.rs:65:62: 65:62

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

note: set `MIRIFLAGS=-Zmiri-ignore-leaks` to disable this check

error: aborting due to 1 previous error
```

The harness says two passed and one ignored, and then the interpreter speaks after the program has ended: sixty-four bytes, allocated at the `alloc::alloc` call in `with_capacity`, never given back. The backtrace says which test asked for them — the one that drops a ring with a bomb in it — and the size says which ring: four `Noisy` elements, sixteen bytes each.

What happened is in the drop above. `self.clear()` panicked in the middle, the unwinding went straight out through `Drop::drop`, and the two lines that work out the layout and hand the allocation back never ran. A destructor gets no second chance — there is no `finally` — so the room is gone for the rest of the process.

Nothing about that is visible to the test suite. No assertion failed; the tests still pass. The only thing that noticed is a check Miri does when the program ends, and the only thing that fails is the exit code of the run.

## The room goes back

The fix is a guard: a value whose only job is to free the room when it goes out of scope, however it goes out of scope.

```console runnable
$ sed -n '/^impl<T> Drop for Ring<T>/,/^}$/p' src/ring.rs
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
$ cargo +nightly miri test --test unwind 2>&1 | tail -8

running 3 tests
test a_million_turns_leave_nothing_behind ... ignored, a million turns under Miri proves nothing the small tests do not
test clear_leaves_a_ring_that_still_knows_what_it_holds ... ok
test the_room_goes_back_when_an_element_panics_on_the_way_out ... ok

test result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.39s

$ cargo test -q --test unwind 2>&1 | tail -4
running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.06s
```

`Room<T>` is declared inside `fn drop` because it is nobody else's business — not the module's, not the crate's. It holds a copy of the pointer and a copy of the capacity rather than a borrow of the ring, which matters: the line below needs `&mut self` to call `clear`, and a guard holding `&mut Ring<T>` would have taken that away. The `SAFETY` comment moves into the guard with the `dealloc` it belongs to, and says the same thing it said before — invariant 1 for the pointer and the layout, and the fact that the ring is on its way out for the rest.

Two things about the three lines at the bottom.

The binding has a name. `let _room = Room { … };` keeps the guard alive to the end of the body, where it is dropped after `clear` has returned, or while a panic from `clear` passes through. Written as `let _ = Room { … };` instead, the value would be dropped immediately — `_` is not a binding, it is a discard — and the allocation would be freed before the elements in it had been dropped. That is a use-after-free rather than a leak, and it is a worse bug than the one being fixed.

And the guard comes first. Build it after `clear`, and a panic in `clear` means the guard is never built at all, which is the leak again with more code. An unwind runs the destructors of every local that is live at that point, in reverse order of declaration, and that is the whole mechanism this depends on.

With the guard in place the same Miri run is clean: two tests, one ignored, nothing leaked. `cargo test` still reports three passed, exactly as it did before — because, to say it once more, the test suite could not see this either way.

What is still lost when an element panics is the elements `clear` had not reached yet. Their destructors never run. Miri says nothing about them here because a `Noisy` owns no allocation; had the elements been `String`s, every one of their buffers would have been another leak in that report. The standard library makes the same compromise for the same reason, and its documentation says so: a panicking destructor may cause the remaining values to leak. The allocation is a different matter, and that is what the guard is for.

## The flags worth knowing

Miri's behaviour is set by `MIRIFLAGS`, an environment variable `cargo miri` passes on. Three of them earn a run of their own:

```console runnable
$ MIRIFLAGS=-Zmiri-tree-borrows cargo +nightly miri test --lib 2>&1 | tail -3

test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.38s

$ MIRIFLAGS=-Zmiri-symbolic-alignment-check cargo +nightly miri test --lib 2>&1 | tail -3

test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.30s

$ MIRIFLAGS=-Zmiri-strict-provenance cargo +nightly miri test --lib 2>&1 | tail -3

test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.30s
```

`-Zmiri-tree-borrows` swaps the aliasing model. Stacked Borrows, which is the default and the one that produced the report earlier, keeps a stack of tags per location; Tree Borrows keeps a tree, and accepts some programs the stack rejects while catching some the stack misses. Neither is the official rule yet — that is what the experimental note in the error meant — so a crate that hands out references from raw pointers is worth running under both.

`-Zmiri-symbolic-alignment-check` stops a misaligned access passing because the address it happened to get was aligned anyway. Miri's allocations are its own, so without this flag an alignment bug can hide behind a lucky address.

`-Zmiri-strict-provenance` makes a pointer built out of an integer an error rather than a guess. Neither crate does that, and a run that proves it is worth having: provenance is the part of the model that says a pointer is not just a number, and casting an address back into a pointer is where crates lose it.

Twenty-three tests under each. Changing `MIRIFLAGS` changes the build fingerprint, so each of those three lines rebuilt the crate before running it.

## More than one schedule

The threaded tests in the pointer's suite raise a question the flags above do not answer: Miri ran those threads in one order. Here is the shape of that test as a program, so the schedule can be changed from outside:

```console runnable
$ cat examples/counts.rs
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
$ cargo run -q --example counts
owners at the end 1
$ cargo +nightly miri run -q --example counts
owners at the end 1
$ MIRIFLAGS='-Zmiri-many-seeds=0..8' cargo +nightly miri run -q --example counts 2>&1 | sort | uniq -c
      1 Trying seed: 0
      1 Trying seed: 1
      1 Trying seed: 2
      1 Trying seed: 3
      1 Trying seed: 4
      1 Trying seed: 5
      1 Trying seed: 6
      1 Trying seed: 7
      8 owners at the end 1
```

Natively, one owner at the end. Under Miri, one owner at the end — on the one interleaving its scheduler happened to pick. `-Zmiri-many-seeds=0..8` runs the whole program eight times with eight different scheduling decisions, which is why the output, sorted and counted, is eight identical answers and the eight seeds it tried.

Be precise about what that buys. It explores orders in which the threads could run, so a count that is only right when the threads take turns politely is caught. It does not simulate a processor with a weaker memory model, so the mistake the last lesson planted on purpose — a decrement with no release, and no fence before the free — still goes unnoticed by every one of those eight runs. Orderings are still argued for by hand.

## The value back, for the only owner

The pointer gains one method in this lesson, and it is the one place a counted pointer can leak or double-drop in the same five lines:

```console runnable
$ sed -n '/The value itself, if this is the only owner/,/^    }$/p' src/arc.rs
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
$ sed -n '/fn try_unwrap_gives_the_owner_back_when_the_value_is_shared/,/^    }$/p' src/arc.rs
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
$ sed -n '/fn the_value_is_not_dropped_when_it_is_unwrapped/,/^    }$/p' src/arc.rs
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
$ cargo test 2>&1 | grep -E '^test result|^test src|running'
running 15 tests
test result: ok. 15 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 2 tests
test src/arc.rs - arc::Arc<T>::try_unwrap (line 101) ... ok
test src/arc.rs - arc::Arc (line 26) ... ok
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`try_unwrap` takes an owner by value and gives back either the value — moved out of the allocation, not cloned — or the owner it was given, untouched, when somebody else still holds one. The signature says both halves: `Result<T, Arc<T>>` means a caller that loses the race gets its owner back and can carry on.

The count is claimed with a `compare_exchange` rather than a read and a write. The two arguments at the front are the value it must see and the value to put there — one and zero — and the two orderings are for the success case and the failure case. It gives back `Ok` with the old value when the swap happened, and `Err` with what the count actually was when it did not. Doing this as a load, a comparison and a store would be three steps with two gaps in them, and another thread holding an owner can clone in either gap: the count would go to zero while a second owner exists, and the value would be moved out from under it.

Then the same fence as in `Drop`, for the same reason. This thread is about to read the value, and everything the other owners did to it has to have happened first. The exchange is the point where it learns it is the last one, so the fence goes straight after.

The last four lines are about not doing anything twice. `this.ptr` is copied into a local while `this` still exists. `mem::forget(this)` then gives up the owner without running its destructor, because that destructor would take the count down a second time, on an allocation that is about to be freed. `Box::from_raw` takes the allocation back into a box, and destructuring `*inner` moves the value out and leaves the rest to the box: the count is dropped, the memory is freed, once, and the value goes to the caller undropped.

The doc comment carries both cases, which is where a caller looks first, and it runs as a doc test. Three unit tests say the rest: the value comes out of the only owner, a shared value comes back as `Err` with the count where it was and the owner still pointing at the same allocation, and — the one that matters most — unwrapping does not drop the value. Fifteen unit tests and two doc tests now, and the second doc test line names the method it came from.

## A leak on purpose

A leak is not undefined behaviour in Rust. `mem::forget` is a safe function, and forgetting a value is a thing a program may do on purpose. For a reference-counted pointer it is still a bug, and it is the one bug a suite of passing tests will never show you:

```console runnable
$ cat examples/leak.rs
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
$ cargo run -q --example leak
owners 2
owners after one of them is forgotten 2
the last owner went, and the count stopped at one
$ cargo +nightly miri run -q --example leak 2>&1 | head -18
owners 2
owners after one of them is forgotten 2
the last owner went, and the count stopped at one
error: memory leaked: alloc295 (Rust heap, size: 12, align: 4), allocated here:
 --> examples/leak.rs:7:27
  |
7 |     let shared = Arc::new(vec![1, 2, 3]);
  |                           ^^^^^^^^^^^^^

error: memory leaked: alloc393 (Rust heap, size: 32, align: 8), allocated here:
  --> src/arc.rs:63:21
   |
63 |           let inner = Box::new(Inner {
   |  _____________________^
64 | |             count: AtomicUsize::new(1),
65 | |             value,
66 | |         });
   | |__________^
$ cargo +nightly miri run -q --example leak 2>&1 | tail -4
note: set `MIRIFLAGS=-Zmiri-ignore-leaks` to disable this check

error: aborting due to 2 previous errors

$ MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri run -q --example leak 2>&1 | tail -5
owners 2
owners after one of them is forgotten 2
the last owner went, and the count stopped at one
```

Natively there is nothing to see. Two owners, one of them forgotten, and the count stops at one for the rest of the program: the `drop(shared)` at the end takes it from two to one, sees that it was not the last owner, and leaves. Three lines of output and an exit code of zero.

Under Miri the same run ends with two leaks, not one. The twelve bytes are the `Vec`'s buffer — three `i32`s, never freed because the `Vec` was never dropped — and the thirty-two are the `Inner`, which is the count and the `Vec`'s own three fields. Both are reported with the line that allocated them, which is how a leak report is read: not where the bug is, but what was lost and where it came from.

Then the flag the note at the end of that report names. `-Zmiri-ignore-leaks` turns the check off, and the run becomes the three printed lines and nothing else. It is the right flag for a program that leaks deliberately — a cache that lives for the whole process, a thread that outlives `main` — and the wrong one for making a test pass. The check it switches off is the only thing in the toolchain that watches the count reach zero.

## Both crates, proved

```console runnable
$ cargo fmt --check && cargo clippy -q --all-targets -- -D warnings && echo 'arc: fmt and clippy clean'
arc: fmt and clippy clean
$ cargo +nightly miri test 2>&1 | grep -E '^test result|^error'
test result: ok. 15 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.27s
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.06s
$ cargo fmt --check && cargo clippy -q --all-targets -- -D warnings && echo 'ring: fmt and clippy clean'
ring: fmt and clippy clean
$ cargo +nightly miri test 2>&1 | grep -E '^test result|^error'
test result: ok. 23 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.30s
test result: ok. 2 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.39s
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.06s
$ wc -l src/*.rs tests/*.rs examples/*.rs
   46 src/into_iter.rs
  167 src/iter.rs
   22 src/lib.rs
  631 src/ring.rs
  104 tests/unwind.rs
   26 examples/mean.rs
   24 examples/window.rs
 1020 total
$ cd /home/learner/lab/arc && wc -l src/*.rs examples/*.rs
  376 src/arc.rs
   14 src/lib.rs
   21 examples/counts.rs
   17 examples/leak.rs
   42 examples/limits.rs
  470 total
```

That is the state both crates are in at the end of this lesson. The pointer: fifteen unit tests and two doc tests, clean under Miri, clean under clippy with warnings denied, formatted. The ring: twenty-three unit tests, two unwind tests with one ignored under Miri, two doc tests, the same two clean tools. A thousand lines in the ring across seven files and four hundred and seventy in the pointer across five, and in all of that seventeen unsafe blocks, two unsafe constructors and four unsafe impls — each one with a comment naming what it rests on.

The next lesson takes the ring somewhere none of this reaches: across the boundary into C, where there is no borrow checker, no `Drop`, and nothing to stop a caller holding a pointer after the structure it points into has been freed.
## Check yourself

```quiz
id: what-miri-checks
question: "A crate's suite passes under `cargo +nightly miri test`. What has been established?"
options:
  - text: "That on the runs the tests performed — those values, that one interleaving of the threads — nothing read a dead or uninitialised allocation, no reference outlived the borrow it came from, nothing was freed twice and nothing was left unfreed at the end"
    correct: true
  - text: "That the crate has no undefined behaviour in it"
    why: "Only the code the tests reached was run, with the values they chose. An unsafe block no test exercises is not checked by anything."
  - text: "That the crate is correct, since Miri is stricter than the compiler"
    why: "It says nothing about whether the answers are right — that is what the assertions are for — and nothing about whether the memory orderings are strong enough."
explain: "Miri is a very good witness to the runs it is given. Coverage is still your problem, and so are the orderings."
```

```quiz
id: where-the-aliasing-blame-lands
question: "Miri's aliasing report names the line that created the tag, in the example, and the line that invalidated it, in `src/ring.rs` inside `get_mut`. Which line is wrong?"
options:
  - text: "The example's: it kept a raw pointer derived from one `&mut` and wrote through it after a second `&mut` to the same element had taken those bytes over"
    correct: true
  - text: "The one in `get_mut`, since handing out a `&mut T` from a raw pointer is what invalidated a live pointer"
    why: "`get_mut` did exactly what it is supposed to do, and its `SAFETY` comment holds: the reference it made was the only live one. It is named because it is where the takeover happened, not because it is the mistake."
  - text: "Neither — the Stacked Borrows rules are experimental, so the report is only advice"
    why: "The rules are not final in their details, but two `&mut` to one element is undefined behaviour under every model on the table, and under the one in the reference."
explain: "A report about your own crate usually names a safe method of yours as the invalidator. Read it as where, not as who."
```

```quiz
id: why-the-guard-is-bound-to-a-name
question: "The ring's `Drop` ends with `let _room = Room { … };` and then `self.clear();`. What would `let _ = Room { … };` do instead?"
options:
  - text: "Drop the guard immediately, freeing the allocation before `clear` drops the elements inside it — a use-after-free rather than a leak"
    correct: true
  - text: "The same thing: both are discards, and the value lives to the end of the body either way"
    why: "`_` is not a binding. A value assigned to it has nowhere to live, so it is dropped at the end of that statement."
  - text: "Fail to compile, because a guard with a `Drop` impl cannot be discarded"
    why: "It compiles. That is what makes it worth knowing."
explain: "The whole mechanism is that an unwind drops every live local on the way out. A guard that is not alive is not a guard."
```

```quiz
id: what-a-panicking-destructor-may-lose
question: "An element's `Drop` panics while the ring is being dropped. What is the ring allowed to lose, and what is it not?"
options:
  - text: "It may lose the elements `clear` had not reached — their destructors never run — but not the allocation, and no element may be dropped twice"
    correct: true
  - text: "Nothing: a destructor that panics has to leave the structure exactly as a clean drop would"
    why: "That would mean catching the panic and carrying on dropping, which risks a second panic inside the first. The standard library documents the same compromise for its own collections."
  - text: "Everything: once a destructor panics the program is in an undefined state anyway"
    why: "Unwinding is defined behaviour and the process carries on. Leaking an allocation on the way out is a bug you can see under Miri, which is the point of the lesson."
explain: "A leaked value is a bug. A leaked allocation on every panicking drop is a bug that grows, and it costs five lines and a guard to not have."
```

```quiz
id: the-ignored-test
question: "The test that takes a million turns round the ring carries `#[cfg_attr(miri, ignore)]` with a reason. What does that attribute do, and what does it cost?"
options:
  - text: "It adds `#[ignore]` only when the crate is compiled by Miri, so the test runs natively and is skipped under the interpreter — at the cost of that path never being watched by Miri"
    correct: true
  - text: "It makes Miri run the test with fewer iterations"
    why: "Nothing changes the loop count. A `#[cfg(miri)]` constant would be the way to do that, and it is worth considering when the path really needs watching."
  - text: "It stops the test from being compiled at all under Miri"
    why: "It is still compiled; the attribute only tells the harness not to run it. That is why the Miri run reports it as ignored, with the reason printed."
explain: "The small unwind tests cover the same code in a handful of turns. The million-turn test is there to catch arithmetic that only goes wrong after a lot of wrapping, which is a native concern."
```

```quiz
id: why-forget-is-in-try-unwrap
question: "`try_unwrap` claims the count with a compare-exchange, fences, copies `this.ptr`, and then calls `mem::forget(this)`. What breaks without that call?"
options:
  - text: "The owner's `Drop` runs at the end of the method and takes the count down again — on an allocation the method has just freed"
    correct: true
  - text: "The value would be dropped as well as returned, so the caller gets a dropped value"
    why: "The value is moved out of the box, so the box has nothing left to drop. The problem is the owner that was passed in, not the value."
  - text: "Nothing, since the count is already zero and a decrement from zero is harmless"
    why: "A decrement is a write, and the allocation holding the count has been freed by then. Miri reports it immediately as a write to a dead allocation."
explain: "Every path that takes an allocation out of the counting scheme has to stop the owner's destructor running as well. `forget` is how, and the `SAFETY` comment is where you say so."
```
## Tasks

```task
id: the-room-goes-back
title: The room goes back, whatever the elements do
goal: |
  `~/lab/ring` holds the crate with this lesson's `tests/unwind.rs` in it and the old `Drop` still in `src/ring.rs`: `clear`, then work out the layout, then hand the allocation back. Every test passes. Under Miri the unwind tests do not, because an element whose own `drop` panics never lets that last line run.

  - Make the ring hand its allocation back whether `clear` returns or panics. A guard — a small struct, declared inside `drop`, that frees the room in its own `Drop` — is the way to do it, and it has to be bound to a name and made before the elements are touched.
  - Keep the `SAFETY` comment honest: say which invariant makes the `dealloc` sound from inside the guard, and why nothing can reach the allocation afterwards.
  - The elements `clear` never reached may be lost, and that is allowed: a panicking destructor is one of the few places the standard library lets a value leak. What is not allowed is losing the allocation, dropping an element twice, or leaving the ring saying it holds elements it does not.
  - `cargo test` still passes and `cargo +nightly miri test --test unwind` is clean. Nothing else in the crate needs to change.
hints:
  - "A guard is a value whose only job is its `Drop`. Declare `struct Room<T>` inside `fn drop`, give it the pointer and the capacity, and move the `dealloc` into its `Drop` impl."
  - "`let _room = Room { .. };` keeps the guard until the end of the body. `let _ = Room { .. };` drops it on the spot, which frees the allocation before the elements in it are dropped — a worse bug than the one being fixed."
  - "The guard needs copies of `self.ptr` and `self.cap`, not a borrow of `self`: `clear` needs `&mut self` on the line below."
  - "An unwind runs the destructors of every live local on the way out, which is what makes this work. The binding is live when `clear` panics, so the room goes back as the panic passes through."
  - "`cargo +nightly miri test --test unwind` is the only command that can tell the two versions apart. Run it before and after."
folder: /home/learner/lab/ring
setup: |
  @include shared/ring-unwind.sh
  ring_unwind_todo
checks:
  - name: the suite still passes, unwind tests and all
    run: |
      cd /home/learner/lab/ring || exit 0
      grep -q 'fn the_room_goes_back_when_an_element_panics_on_the_way_out' tests/unwind.rs && grep -q 'fn clear_leaves_a_ring_that_still_knows_what_it_holds' tests/unwind.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/ringu.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/ringu.test)"
      grep -c -E '^test result: ok\. (23|3|2) passed' /var/tmp/ringu.test
    expect: |
      the tests are there
      tests pass
      3
    timeout: 300
  - name: miri sees the allocation go back when an element panics
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --test unwind > /var/tmp/ringu.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringu.miri)"
      grep -c -E '^test result: ok\. 2 passed' /var/tmp/ringu.miri
    expect: |
      miri clean
      1
    timeout: 300
  - name: the core is still sound, and the lint is still clean
    run: |
      cd /home/learner/lab/ring || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/ringu.lib 2>&1 && echo "the core is clean under miri" || echo "miri: $(grep -m 1 -E '^error' /var/tmp/ringu.lib)"
      grep -c -E '^test result: ok\. 23 passed' /var/tmp/ringu.lib
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/ringu.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/ringu.clippy)"
    expect: |
      the core is clean under miri
      1
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/ring
  python3 - <<'PY'
  p = "src/ring.rs"
  t = open(p).read()
  head = "impl<T> Drop for Ring<T> {\n    fn drop(&mut self) {\n"
  a = t.index(head) + len(head)
  b = t.index("\n    }\n}", a)
  body = [
      '        /// The allocation, handed back when this goes — whether `clear` returned or panicked',
      '        struct Room<T> {',
      '            ptr: NonNull<T>,',
      '            cap: usize,',
      '        }',
      '',
      '        impl<T> Drop for Room<T> {',
      '            fn drop(&mut self) {',
      '                let layout = Layout::array::<T>(self.cap).expect("the layout this ring was made with");',
      '                // SAFETY: by invariant 1 the pointer came from `alloc` with this same layout and has',
      '                // not been freed. This guard is made once, inside the ring\'s own `drop`, and the ring',
      '                // is on its way out, so nothing can reach the allocation again.',
      '                unsafe { alloc::dealloc(self.ptr.as_ptr().cast::<u8>(), layout) };',
      '            }',
      '        }',
      '',
      '        // The guard first, then the elements: an element whose own `drop` panics takes the unwind',
      '        // out through this binding, and the room goes back on the way.',
      '        let _room = Room {',
      '            ptr: self.ptr,',
      '            cap: self.cap,',
      '        };',
      '        self.clear();',
  ]
  open(p, "w").write(t[:a] + "\n".join(body) + t[b:])
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --test unwind
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-value-back
title: The value back, for the only owner
goal: |
  `~/lab/arc` holds the pointer with one hole: the body of `Arc::try_unwrap` is a `todo!`. It takes an owner by value and gives back either the value itself — moved out of the allocation, not cloned — or the owner, untouched, when somebody else still holds one. Write it.

  - Claim the allocation with one indivisible step: a `compare_exchange` that takes the count from one to zero, and `Err(this)` when the count was anything else. Reading the count and then storing zero is two steps, and another owner can clone between them.
  - The fence belongs here for the same reason it belongs in `Drop`: the owner that takes the count to zero is about to read the value, and everything the other owners did to it has to have happened first.
  - Take the allocation back with `Box::from_raw`, move the value out of the box, and make sure the owner you were given does not also run its `Drop`.
  - The three tests say what right looks like: the value comes out exactly once, undropped; a shared value comes back as `Err` with the count where it was; and the same owner can be unwrapped once the others have gone.
  - `cargo +nightly miri test --lib` passes, which is where a second decrement on a freed allocation, or a value dropped twice, shows up.
hints:
  - "`compare_exchange(1, 0, Ordering::Relaxed, Ordering::Relaxed)` gives back `Result<usize, usize>`: `Ok` when the count was one and is now zero, `Err(what_it_was)` otherwise. `is_err()` is the whole test."
  - "`atomic::fence(Ordering::Acquire)` after a successful exchange, exactly as in `Drop`, and the `SAFETY` comment can say so."
  - "Copy `this.ptr` into a local before you do anything else with `this`: once `mem::forget(this)` has run, the owner is gone."
  - "`mem::forget` is what stops `Drop` taking the count down a second time on an allocation that is about to be freed. Without it the method compiles and Miri catches it at once."
  - "`let Inner { count: _, value } = *inner;` moves the value out of the box and leaves the rest to the box: the count is dropped and the memory freed, once, when that binding goes out of scope."
folder: /home/learner/lab/arc
setup: |
  @include shared/arc.sh
  arc_unwrap_todo
checks:
  - name: the fifteen tests and both doc tests pass
    run: |
      cd /home/learner/lab/arc || exit 0
      grep -q 'fn the_value_is_not_dropped_when_it_is_unwrapped' src/arc.rs && grep -q 'fn try_unwrap_gives_the_owner_back_when_the_value_is_shared' src/arc.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/arcu.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/arcu.test)"
      grep -c -E '^test result: ok\. (15|2) passed' /var/tmp/arcu.test
    expect: |
      the tests are there
      tests pass
      2
    timeout: 300
  - name: miri frees the allocation once, and the value is dropped once
    run: |
      cd /home/learner/lab/arc || exit 0
      cargo +nightly miri test --offline --lib > /var/tmp/arcu.miri 2>&1 && echo "miri clean" || echo "miri: $(grep -m 1 -E '^error|leaked' /var/tmp/arcu.miri)"
      grep -c -E '^test result: ok\. 15 passed' /var/tmp/arcu.miri
    expect: |
      miri clean
      1
    timeout: 300
  - name: the count is claimed in one step, and the lint is clean
    run: |
      cd /home/learner/lab/arc || exit 0
      grep -q -E 'compare_exchange\(1, 0,' src/arc.rs && echo "one indivisible step" || echo "the count is not claimed with a compare-exchange"
      grep -q -E 'mem::forget\(this\)|forget\(this\)' src/arc.rs && echo "the owner does not drop again" || echo "nothing stops the owner running its drop"
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/arcu.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/arcu.clippy)"
    expect: |
      one indivisible step
      the owner does not drop again
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/arc
  python3 - <<'PY'
  p = "src/arc.rs"
  t = open(p).read()
  body = [
      '        if this',
      '            .inner()',
      '            .count',
      '            .compare_exchange(1, 0, Ordering::Relaxed, Ordering::Relaxed)',
      '            .is_err()',
      '        {',
      '            return Err(this);',
      '        }',
      '        atomic::fence(Ordering::Acquire);',
      '        let ptr = this.ptr;',
      '        mem::forget(this);',
      '        // SAFETY: the count went from one to zero, so this was the only owner: by invariant 2 no',
      '        // other `Arc` exists, and by invariant 3 nobody else will free the allocation. The fence',
      '        // above pairs with every Release decrement, as it does in `Drop`. `forget` keeps that drop',
      '        // from taking the count down a second time, and `Box::from_raw` takes back the allocation',
      '        // `Box::leak` gave out: moving the `Inner` out of that box hands over the value, drops the',
      '        // count and frees the memory, once.',
      '        let inner = unsafe { Box::from_raw(ptr.as_ptr()) };',
      '        let Inner { count: _, value } = *inner;',
      '        Ok(value)',
  ]
  t = t.replace('        todo!("the value itself, if this is the only owner")', "\n".join(body))
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo +nightly miri test --lib
  cargo clippy --all-targets -- -D warnings
```
