---
id: a-mutex-by-hand
title: "A mutex by hand"
summary: "A mutex is three parts: an atomic flag that says whether it is held, an `UnsafeCell` that lets the value be written through a shared reference, and a guard whose `Drop` frees the flag. This lesson builds one that spins, measures what the spinning costs, replaces it with one that parks the threads that can't get in, points Miri at both, weakens one `Release` store to `Relaxed` and reads the data race that comes back, then opens `std::sync::Mutex` and compares."
minutes: 50
objectives:
  - "Name the three parts of a lock and say what each one is for"
  - "Write the `unsafe impl Sync` a lock needs, with the bound that makes it true"
  - "Replace spinning with `thread::park`, and register on the wait list in the order that cannot lose a wakeup"
  - "Run Miri over several schedules and read the data race a weakened ordering produces"
sources:
  - title: "std::cell::UnsafeCell"
    url: https://doc.rust-lang.org/std/cell/struct.UnsafeCell.html
  - title: "std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
  - title: "std::thread::park"
    url: https://doc.rust-lang.org/std/thread/fn.park.html
resources:
  - title: "The Rustonomicon, Atomics"
    url: https://doc.rust-lang.org/nomicon/atomics.html
    kind: reference
    note: "The orderings this lesson's lock depends on, written out as the memory model states them."
  - title: "Rust Atomics and Locks, chapter 4: Building Our Own Spin Lock"
    url: https://marabos.nl/atomics/building-spinlock.html
    kind: article
    note: "The same build, free to read online, continued in chapter 9 into a futex-backed mutex like the one std uses."
---

## A cell two threads can reach

A lock is three parts. An atomic flag says whether it is held. A place to keep the value lets that value be written through a shared reference, because every thread that reaches a shared lock holds one. And a guard, handed out when the flag is taken, frees the flag when it is dropped.

`~/lab/lock` is where the three go together.

```console runnable
$ cargo new lock
    Creating binary (application) `lock` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

The second part is the one the language fights. A `&T` promises the compiler that nothing writes through it, and a lock's whole job is to write through one. `UnsafeCell<T>` is the opt-out — the standard library calls it "The core primitive for interior mutability in Rust", and every other interior-mutability type is built on it. What it does not do is make the writes safe: "UnsafeCell does nothing to avoid data races; they are still undefined behavior", and for threads the rule is that "conflicting non-synchronized accesses must be done via the APIs in core::sync::atomic".

The compiler keeps its side of that bargain by refusing to share the cell at all:

```console runnable
$ cat src/main.rs
use std::cell::UnsafeCell;
use std::sync::atomic::AtomicBool;
use std::thread;

struct Lock<T> {
    locked: AtomicBool,
    value: UnsafeCell<T>,
}

fn main() {
    let lock = Lock {
        locked: AtomicBool::new(false),
        value: UnsafeCell::new(0u32),
    };
    thread::scope(|s| {
        s.spawn(|| {
            let _ = &lock;
        });
    });
}
$ cargo build -q
error[E0277]: `UnsafeCell<u32>` cannot be shared between threads safely
   --> src/main.rs:16:17
    |
 16 |           s.spawn(|| {
    |  ___________-----_^
    | |           |
    | |           required by a bound introduced by this call
 17 | |             let _ = &lock;
 18 | |         });
    | |_________^ `UnsafeCell<u32>` cannot be shared between threads safely
    |
    = help: within `Lock<u32>`, the trait `Sync` is not implemented for `UnsafeCell<u32>`
note: required because it appears within the type `Lock<u32>`
   --> src/main.rs:5:8
    |
  5 | struct Lock<T> {
    |        ^^^^
    = note: required for `&Lock<u32>` to implement `Send`
note: required because it's used within this closure
   --> src/main.rs:16:17
    |
 16 |         s.spawn(|| {
    |                 ^^
note: required by a bound in `Scope::<'scope, 'env>::spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/scoped.rs:203:28
    |
201 |     pub fn spawn<F, T>(&'scope self, f: F) -> ScopedJoinHandle<'scope, T>
    |            ----- required by a bound in this associated function
202 |     where
203 |         F: FnOnce() -> T + Send + 'scope,
    |                            ^^^^ required by this bound in `Scope::<'scope, 'env>::spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `lock` (bin "lock") due to 1 previous error
```

Read the chain from the bottom. `Scope::spawn` wants its closure to be `Send`. The closure captures `&lock`, so the closure is `Send` only if `&Lock<u32>` is, and a shared reference is `Send` only if what it points at is `Sync`. `Lock<u32>` is `Sync` only if all of its fields are, and `UnsafeCell<u32>` is not: it is the one type in the language that is deliberately not `Sync`, exactly so that this error happens.

Nothing in the struct so far justifies overruling that. The flag and the guard are what will justify it, and the overruling is written `unsafe impl<T: Send> Sync for SpinLock<T> {}` — a promise, made by hand, that the accesses through the cell are synchronized after all. The `T: Send` on it is not decoration: a `&SpinLock<T>` lets another thread take the lock and get a `&mut T`, which is enough to move the value out, so the value has to be one that may cross threads. [[unsafe-rust]] is where the shape of such a promise was introduced; here is one worth making.

## The lock that spins

The simplest flag is an `AtomicBool`, and the simplest way to wait for it is to keep asking:

```console runnable
$ cat src/main.rs
use std::cell::UnsafeCell;
use std::ops::{Deref, DerefMut};
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;

/// A lock that holds the processor until it gets in.
struct SpinLock<T> {
    locked: AtomicBool,
    value: UnsafeCell<T>,
}

// SAFETY: the lock hands out one `&mut T` at a time, through the guard, and every access to the
// cell happens between a successful compare_exchange and the store that releases it.
unsafe impl<T: Send> Sync for SpinLock<T> {}

struct Guard<'a, T> {
    lock: &'a SpinLock<T>,
}

impl<T> SpinLock<T> {
    fn new(value: T) -> SpinLock<T> {
        SpinLock {
            locked: AtomicBool::new(false),
            value: UnsafeCell::new(value),
        }
    }

    fn lock(&self) -> Guard<'_, T> {
        while self
            .locked
            .compare_exchange_weak(false, true, Ordering::Acquire, Ordering::Relaxed)
            .is_err()
        {
            std::hint::spin_loop();
        }
        Guard { lock: self }
    }
}

impl<T> Deref for Guard<'_, T> {
    type Target = T;

    fn deref(&self) -> &T {
        // SAFETY: this guard exists, so the lock is held and no other reference to the value is out
        unsafe { &*self.lock.value.get() }
    }
}

impl<T> DerefMut for Guard<'_, T> {
    fn deref_mut(&mut self) -> &mut T {
        // SAFETY: as above, and `&mut self` makes this the only reference through the guard
        unsafe { &mut *self.lock.value.get() }
    }
}

impl<T> Drop for Guard<'_, T> {
    fn drop(&mut self) {
        self.lock.locked.store(false, Ordering::Release);
    }
}

fn main() {
    let counter = SpinLock::new(0u32);
    thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                for _ in 0..25_000 {
                    *counter.lock() += 1;
                }
            });
        }
    });
    println!("{}", *counter.lock());
}
$ cargo run -q --release
100000
```

Four lines carry the lock.

`compare_exchange_weak(false, true, Ordering::Acquire, Ordering::Relaxed)` reads the flag and, if it is `false`, writes `true` — in one step that no other thread can interleave. The first argument is the value it must find, the second is what it writes, the third is the ordering if the swap happens, the fourth the ordering if it does not. The weak form is allowed to fail even when the flag was `false`, which on a machine with load-linked/store-conditional instructions, aarch64 among them, compiles to a tighter loop than the strong form; in a loop that retries anyway, a spurious failure costs one more turn. The failure ordering is `Relaxed` because a failed attempt learns nothing worth ordering.

`Ordering::Acquire` on success and `Ordering::Release` in the guard's `Drop` are the pair that makes the lock a lock. Everything the previous holder wrote before its release store is visible to the next holder after its acquiring swap. Drop one of the two and the flag still works as a flag — but the value it guards is no longer published, which is the mistake Miri catches later in this lesson.

`std::hint::spin_loop()` is the body of the wait. It emits the processor's pause-like instruction, `yield` on aarch64, which tells the core that this loop is a spin and it may lower its effort for a moment. It does not yield to the scheduler and it does not sleep.

`Guard` is what `lock` returns, and it is the only way to the value: `Deref` hands out a `&T`, `DerefMut` a `&mut T`, and both reach the cell with `self.lock.value.get()`, which gives a `*mut T`. The uniqueness rules still apply to the reference made from that pointer — the guard is what makes them true, since only one guard exists at a time and `&mut self` on `deref_mut` means only one reference comes out of this one. `Drop` stores `false` and lets the next thread in.

Four threads, 25_000 increments each, 100000 at the end: every increment landed.

## What spinning costs

Spinning is only cheap when the wait is short. Put a holder to sleep for 300 ms with the lock held, let three other threads queue behind it, and count how many times they ask:

```console runnable
$ cat src/main.rs
use std::cell::UnsafeCell;
use std::ops::{Deref, DerefMut};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread;
use std::time::{Duration, Instant};

struct SpinLock<T> {
    locked: AtomicBool,
    value: UnsafeCell<T>,
}

// SAFETY: as before: one guard at a time, and the cell is only touched while the flag is set
unsafe impl<T: Send> Sync for SpinLock<T> {}

struct Guard<'a, T> {
    lock: &'a SpinLock<T>,
}

impl<T> SpinLock<T> {
    fn new(value: T) -> SpinLock<T> {
        SpinLock {
            locked: AtomicBool::new(false),
            value: UnsafeCell::new(value),
        }
    }

    fn lock(&self) -> Guard<'_, T> {
        while self
            .locked
            .compare_exchange_weak(false, true, Ordering::Acquire, Ordering::Relaxed)
            .is_err()
        {
            TRIES.fetch_add(1, Ordering::Relaxed);
            std::hint::spin_loop();
        }
        Guard { lock: self }
    }
}

impl<T> Deref for Guard<'_, T> {
    type Target = T;

    fn deref(&self) -> &T {
        // SAFETY: the guard proves the lock is held
        unsafe { &*self.lock.value.get() }
    }
}

impl<T> DerefMut for Guard<'_, T> {
    fn deref_mut(&mut self) -> &mut T {
        // SAFETY: the guard proves the lock is held, and `&mut self` that this is the only borrow
        unsafe { &mut *self.lock.value.get() }
    }
}

impl<T> Drop for Guard<'_, T> {
    fn drop(&mut self) {
        self.lock.locked.store(false, Ordering::Release);
    }
}

static TRIES: AtomicU64 = AtomicU64::new(0);

fn main() {
    let held = SpinLock::new(0u32);
    let start = Instant::now();
    thread::scope(|s| {
        s.spawn(|| {
            let mut guard = held.lock();
            thread::sleep(Duration::from_millis(300));
            *guard += 1;
        });
        thread::sleep(Duration::from_millis(20));
        for _ in 0..3 {
            s.spawn(|| {
                *held.lock() += 1;
            });
        }
    });
    println!("{} in {:?}", *held.lock(), start.elapsed().as_millis());
    println!(
        "the waiting threads tried the flag {} times",
        TRIES.load(Ordering::Relaxed) / 1_000_000
    );
}
$ cargo run -q --release
4 in 302
the waiting threads tried the flag 4 times
```

`TRIES` is a `static AtomicU64` bumped once per failed attempt, with `Ordering::Relaxed` because nothing is ordered against it — it is a counter, not a signal. The first line is the final value and the elapsed milliseconds: four increments in a little over 300 ms, which is the sleep. The second divides the counter by 1_000_000, so the three waiting threads asked for the flag roughly four million times to wait out one sleep. Both numbers move with the machine and its load; the shape does not.

That is three cores held at full tilt doing nothing. A spin lock is the right tool when the critical section is a handful of instructions and the wait is shorter than the cost of a context switch. For anything longer, the waiter should stop running.

## The lock that parks

Every thread already has somewhere to sleep. `thread::park` "Blocks unless or until the current thread’s token is made available", and `Thread::unpark` makes that token available. The token is what keeps the pair honest: an unpark that arrives before the park is not lost, it leaves the token present and the next park returns at once.

So the lock needs a place to keep the handles of the threads that are waiting, and the unlocking thread needs to wake them. The wait list is itself shared mutable state, so it gets a lock of its own — the spin lock from above, held for a push and nothing more:

```console runnable
$ cat src/main.rs
use std::cell::UnsafeCell;
use std::ops::{Deref, DerefMut};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::thread::{self, Thread};
use std::time::{Duration, Instant};

/// The lock the wait list is kept under: it never parks, so a thread about to park may hold it.
struct SpinLock<T> {
    locked: AtomicBool,
    value: UnsafeCell<T>,
}

// SAFETY: one guard at a time, and the cell is only reached through a guard
unsafe impl<T: Send> Sync for SpinLock<T> {}

struct SpinGuard<'a, T> {
    lock: &'a SpinLock<T>,
}

impl<T> SpinLock<T> {
    const fn new(value: T) -> SpinLock<T> {
        SpinLock {
            locked: AtomicBool::new(false),
            value: UnsafeCell::new(value),
        }
    }

    fn lock(&self) -> SpinGuard<'_, T> {
        while self
            .locked
            .compare_exchange_weak(false, true, Ordering::Acquire, Ordering::Relaxed)
            .is_err()
        {
            std::hint::spin_loop();
        }
        SpinGuard { lock: self }
    }
}

impl<T> Deref for SpinGuard<'_, T> {
    type Target = T;

    fn deref(&self) -> &T {
        // SAFETY: the guard proves the flag is set
        unsafe { &*self.lock.value.get() }
    }
}

impl<T> DerefMut for SpinGuard<'_, T> {
    fn deref_mut(&mut self) -> &mut T {
        // SAFETY: the guard proves the flag is set, and `&mut self` that this is the only borrow
        unsafe { &mut *self.lock.value.get() }
    }
}

impl<T> Drop for SpinGuard<'_, T> {
    fn drop(&mut self) {
        self.lock.locked.store(false, Ordering::Release);
    }
}

/// A mutex that parks the threads that can't get in.
pub struct Mutex<T> {
    /// 0 free, 1 held
    state: AtomicU32,
    waiters: SpinLock<Vec<Thread>>,
    value: UnsafeCell<T>,
}

// SAFETY: the value is reached only through a guard, which only exists after a successful
// compare_exchange on `state` and until the store that frees it
unsafe impl<T: Send> Sync for Mutex<T> {}

pub struct Guard<'a, T> {
    mutex: &'a Mutex<T>,
}

static PARKS: AtomicU64 = AtomicU64::new(0);

impl<T> Mutex<T> {
    pub const fn new(value: T) -> Mutex<T> {
        Mutex {
            state: AtomicU32::new(0),
            waiters: SpinLock::new(Vec::new()),
            value: UnsafeCell::new(value),
        }
    }

    pub fn lock(&self) -> Guard<'_, T> {
        loop {
            if self
                .state
                .compare_exchange(0, 1, Ordering::Acquire, Ordering::Relaxed)
                .is_ok()
            {
                return Guard { mutex: self };
            }
            // on the list before the last look at the state, so an unlock in between finds it
            {
                let mut waiters = self.waiters.lock();
                if self.state.load(Ordering::Relaxed) == 0 {
                    continue;
                }
                waiters.push(thread::current());
            }
            PARKS.fetch_add(1, Ordering::Relaxed);
            thread::park();
        }
    }
}

impl<T> Deref for Guard<'_, T> {
    type Target = T;

    fn deref(&self) -> &T {
        // SAFETY: this guard is the only one, so nothing else holds a reference to the value
        unsafe { &*self.mutex.value.get() }
    }
}

impl<T> DerefMut for Guard<'_, T> {
    fn deref_mut(&mut self) -> &mut T {
        // SAFETY: as above, and `&mut self` makes this the only reference through the guard
        unsafe { &mut *self.mutex.value.get() }
    }
}

impl<T> Drop for Guard<'_, T> {
    fn drop(&mut self) {
        self.mutex.state.store(0, Ordering::Release);
        for waiter in self.mutex.waiters.lock().drain(..) {
            waiter.unpark();
        }
    }
}

fn main() {
    let counter = Mutex::new(0u32);
    thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                for _ in 0..25_000 {
                    *counter.lock() += 1;
                }
            });
        }
    });
    println!(
        "{} with {} parks",
        *counter.lock(),
        PARKS.load(Ordering::Relaxed)
    );

    let held = Mutex::new(0u32);
    let start = Instant::now();
    thread::scope(|s| {
        s.spawn(|| {
            let mut guard = held.lock();
            thread::sleep(Duration::from_millis(300));
            *guard += 1;
        });
        thread::sleep(Duration::from_millis(20));
        for _ in 0..3 {
            s.spawn(|| {
                *held.lock() += 1;
            });
        }
    });
    println!(
        "{} in {} ms, {} parks in all",
        *held.lock(),
        start.elapsed().as_millis(),
        PARKS.load(Ordering::Relaxed)
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_increment_lands() {
        let counter = Mutex::new(0u32);
        thread::scope(|s| {
            for _ in 0..2 {
                s.spawn(|| {
                    for _ in 0..50 {
                        *counter.lock() += 1;
                    }
                });
            }
        });
        assert_eq!(*counter.lock(), 100);
    }
}
$ cargo run -q --release
100000 with 89 parks
4 in 301 ms, 92 parks in all
```

The `state` is an `AtomicU32` rather than a bool, 0 free and 1 held, because that is the shape a futex wants if the wait list is ever replaced by one.

The registration order in `lock` is the whole correctness argument. A thread that fails the compare-exchange takes the wait-list lock, re-reads the state, and only pushes its handle if the lock still looks held — then releases the wait-list lock and parks. The unlocking thread stores 0 and then drains the list, waking everyone on it. Because the push happens before the park and the drain happens after the store, a thread cannot be on the list without being woken, and a wakeup that arrives between the push and the park is kept by the token. The standard library's own warning is that "the coordination via the shared data structure is crucial" and that you "must not call unknown code between setting up for parking and calling park" — the `println!` in such a window is its example, because printing can park too.

The re-read of the state inside the wait-list lock is the other half: without it, a thread could decide to park just as the holder finished draining an empty list, and sleep with the lock free.

Spurious wakeups are handled by the loop. `park` may return without the token, so returning from it proves nothing; the thread goes back to the top and tries the compare-exchange again. Nothing in this lock ever assumes a wake means the lock is free.

The counts tell the story. The same four threads and 100000 increments park 89 times in all — the contended increments are so short that the flag is usually free by the second look. The 300 ms holder costs 3 parks, not four million tries: the waiters stop running and the core is free for something else.

What this lock does not have: fairness, so a thread can be passed over repeatedly; a `try_lock`; a timeout; and any protection against being locked twice by the same thread, which parks it forever. Those are the next chapters, and they are why a real implementation is longer than a page.

## Miri on the mutex

The reasoning above is reasoning. Miri checks it, by running the test under an interpreter that tracks every access and every borrow:

```console runnable
$ cargo +nightly miri test --offline 2>&1 | tail -n 5
running 1 test
test tests::every_increment_lands ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.43s
```

The test is small on purpose — two threads, fifty increments each — because Miri is slow, and a schedule bug shows up in fifty steps as readily as in 25_000.

Now weaken the release. The flag stays atomic, so there is still exactly one holder at a time; only the publishing is gone:

```console runnable
$ sed -i 's/store(0, Ordering::Release)/store(0, Ordering::Relaxed)/' src/main.rs
$ MIRIFLAGS=-Zmiri-many-seeds=0..8 cargo +nightly miri test --offline 2>&1 | grep -m 1 -A 13 "Data race detected"
test tests::every_increment_lands ... test tests::every_increment_lands ... error: Undefined Behavior: Data race detected between (1) non-atomic write on thread `unnamed-2` and (2) retag write of type `u32` on thread `unnamed-3` at alloc78125+0x24
   --> src/main.rs:124:18
    |
124 |         unsafe { &mut *self.mutex.value.get() }
    |                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ (2) just happened here
    |
help: and (1) occurred earlier here
   --> src/main.rs:184:25
    |
184 |                         *counter.lock() += 1;
    |                         ^^^^^^^^^^^^^^^^^^^^
    = help: retags occur on all (re)borrows and as well as when references are copied or moved
    = help: retags permit optimizations that insert speculative reads or writes
    = help: therefore from the perspective of data races, a retag has the same implications as a read or write
```

Miri reports a data race between a non-atomic write on one thread and a retag write on another, and names both sides: the `&mut *self.mutex.value.get()` inside `DerefMut`, and the `*counter.lock() += 1` that called it. A retag is what the model does at every borrow — the help text says retags occur on all reborrows and when references are copied or moved, and that a retag carries the same weight as a read or a write for race detection. Without the release store and its matching acquire, the two threads' accesses to the value are unordered, and unordered conflicting accesses are undefined behavior no matter which one wins.

The flag `-Zmiri-many-seeds=0..8` is doing real work here. Miri runs one schedule per execution, and a single default run can step through the race without hitting it — the same relaxed program passed when it was run once. The range is exclusive, so 0..8 asks for eight of them. A single clean Miri run is weak evidence about a concurrent program; a sweep of seeds is the honest version, and it is what [[capstone-unsafe]] used on the ring buffer.

## What std's Mutex adds

The hand-built mutex is a wait list and a flag. The standard library's is a futex and a poison flag:

```console runnable
$ cat src/main.rs
use std::panic::{self, AssertUnwindSafe};
use std::sync::Mutex;

fn main() {
    println!(
        "std's Mutex<u32> is {} bytes, its guard {}",
        size_of::<Mutex<u32>>(),
        size_of::<std::sync::MutexGuard<'_, u32>>()
    );

    let shared = Mutex::new(0u32);
    let caught = panic::catch_unwind(AssertUnwindSafe(|| {
        let mut guard = shared.lock().expect("a lock no one has poisoned");
        *guard += 1;
        panic!("while the lock was held");
    }));
    println!("the thread panicked: {}", caught.is_err());
    println!("poisoned: {}", shared.is_poisoned());
    match shared.lock() {
        Ok(_) => println!("the lock still hands out the value"),
        Err(poisoned) => println!("the value is still there: {}", *poisoned.into_inner()),
    }
}
$ cargo run -q
std's Mutex<u32> is 12 bytes, its guard 16

thread 'main' (14542) panicked at src/main.rs:15:9:
while the lock was held
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
the thread panicked: true
poisoned: true
the value is still there: 1
```

Twelve bytes: a 4-byte futex word, a 1-byte poison flag, and the `u32` itself, padded. There is no `Vec` of thread handles, because on Linux the kernel keeps the wait queue — the futex syscall parks the thread against the address of that word, and the unlock wakes one waiter through the same address, only bothering with a syscall when the word says someone is waiting. The guard is 16 bytes: a reference to the mutex and the poison guard it restores on drop.

Poisoning is the other addition, and the reason `lock` returns a `Result`. The strategy is one "where a mutex becomes poisoned if it recognizes that the thread holding it has panicked", so a guard dropped during a panic marks the mutex and every later `lock` returns an error. The value is not gone: "Poisoning is only advisory", and `PoisonError::into_inner` hands over the guard that would otherwise have been returned — which is how the last line prints the increment that the panicking thread had already made. What poisoning says is that an invariant may be half-written, and that the next thread should decide rather than assume.

Neither addition changes the three parts. A flag, a cell, a guard — the rest is how long a waiter is willing to wait, and what it is told when the last holder left in a hurry.

## Check yourself

```quiz
id: why-the-cell-is-not-sync
question: "The struct with an `UnsafeCell<u32>` field fails to compile the moment a scoped thread captures a reference to it. Read the chain in E0277: where does the refusal start?"
options:
  - text: "`Scope::spawn` requires the closure to be `Send`; the closure holds a `&Lock<u32>`, which is `Send` only if `Lock<u32>` is `Sync`, and it is not because `UnsafeCell<u32>` is not"
    correct: true
  - text: "`UnsafeCell` is not `Send`, so nothing holding one can be moved into a thread"
    why: "`UnsafeCell<T>` is `Send` when `T` is. The missing trait the error names is `Sync`."
  - text: "`thread::scope` requires every captured value to be `'static`"
    why: "A scoped thread exists so that it can borrow locals; `'static` is what `thread::spawn` would have required."
  - text: "The atomic field cannot be shared without an `Arc`"
    why: "An `AtomicBool` is `Sync` and shares happily behind a reference. The cell beside it is what stops this."
explain: "`UnsafeCell` is the one type in the language that is deliberately not `Sync`, exactly so that this error happens. The documentation is blunt about what it does not give you: UnsafeCell does nothing to avoid data races; they are still undefined behavior."
```

```quiz
id: the-bound-on-the-promise
question: "The lock overrules that with `unsafe impl<T: Send> Sync for SpinLock<T> {}`. Why is the `T: Send` not decoration?"
options:
  - text: "A shared reference to the lock lets another thread take it and get a `&mut T`, which is enough to move the value out — so the value must be one that may cross threads"
    correct: true
  - text: "Without it the compiler would reject the `unsafe impl`"
    why: "An `unsafe impl` is a promise; the compiler checks nothing about it. The bound is there because the promise would otherwise be false."
  - text: "`Sync` requires `Send` for every type"
    why: "Neither trait implies the other. A `MutexGuard` is `Sync` and not `Send`, and an `Rc` is neither."
  - text: "It makes the guard `Send`, which `thread::scope` needs"
    why: "The guard never leaves the thread that took the lock in this lesson. The bound is about the value inside."
explain: "Writing `unsafe impl Sync` is claiming that sharing the lock between threads is sound. Sharing the lock is sharing the ability to own the value for a while, so the claim is only true for values that may be owned by another thread."
```

```quiz
id: the-four-arguments
question: "`compare_exchange_weak(false, true, Ordering::Acquire, Ordering::Relaxed)` — what are the last two arguments, and why are they different?"
options:
  - text: "The ordering if the swap happens and the ordering if it does not; a failed attempt learns nothing worth ordering, so it can be `Relaxed`"
    correct: true
  - text: "The ordering for the load and the ordering for the store halves of the operation"
    why: "The operation is one indivisible step; it has no separable halves to order."
  - text: "The ordering this thread wants and the strongest ordering it will accept"
    why: "An ordering is not negotiated. Each argument applies to one of the two outcomes."
  - text: "The success ordering and the ordering of the retry's spin hint"
    why: "`spin_loop` is a hint to the processor and takes no ordering at all."
explain: "The weak form may also fail when the flag was free, which compiles to a tighter loop on machines with load-linked/store-conditional instructions, aarch64 among them. In a loop that retries anyway, a spurious failure costs one more turn."
```

```quiz
id: what-the-release-publishes
question: "`Ordering::Release` in the guard's `Drop` is weakened to `Relaxed`. The flag is still atomic, so there is still one holder at a time. What breaks?"
options:
  - text: "Nothing the previous holder wrote is published to the next one, so the two threads' accesses to the value are unordered — and unordered conflicting accesses are undefined behavior"
    correct: true
  - text: "Two threads can now hold the lock at once"
    why: "The compare-exchange is still indivisible, so the flag still admits one thread. Only the publishing is gone."
  - text: "The increments are lost, so the total comes out below 100000"
    why: "A wrong total would be the lucky outcome. The program has undefined behavior, which may also look like the right answer."
  - text: "The guard's `Drop` may now run before the value is written"
    why: "Nothing reorders the body of the critical section past the end of the guard's lifetime in the source; the order that is lost is the one between threads."
explain: "Miri names both sides of the race: the `&mut *self.mutex.value.get()` in `DerefMut`, and the increment that called it. One clean Miri run is weak evidence here — the same relaxed program passed when it was run once, and the race needed a sweep of seeds to appear."
```

```quiz
id: what-the-spin-hint-does
question: "`std::hint::spin_loop()` is the body of the wait. What does it do?"
options:
  - text: "It emits the processor's pause-like instruction, so the core can lower its effort for a moment; it does not yield to the scheduler and it does not sleep"
    correct: true
  - text: "It yields the rest of the thread's time slice to the operating system"
    why: "That is `thread::yield_now`. The hint stays in user space and keeps the thread running."
  - text: "It sleeps for the shortest interval the platform supports"
    why: "No sleeping happens, which is exactly why the next section can count four million attempts."
  - text: "It inserts a memory fence so the next read of the flag is fresh"
    why: "No ordering is implied. The flag is read by an atomic operation, which does its own ordering."
explain: "On aarch64 it compiles to a `yield` instruction. The thread is still on the core, still asking for the flag — which is why the measurement that follows is about the cost of waiting while running."
```

```quiz
id: when-spinning-is-the-wrong-tool
question: "A holder sleeps 300 ms with the lock held. The spin lock's waiters try the flag about four million times; the parking mutex parks three times instead. What is the rule to take from that?"
options:
  - text: "Spin when the critical section is a handful of instructions and the wait is shorter than a context switch; park when it is longer, so the cores are free for other work"
    correct: true
  - text: "Spin locks are always wrong outside the kernel"
    why: "The same lesson's 100000 contended increments park only 89 times, because the sections are short — that is the case a spin lock is built for."
  - text: "The parking mutex is faster, so it should always be used"
    why: "Both finish the 300 ms case in about the same wall time. What differs is what the three cores were doing while they waited."
  - text: "The four million attempts mean the spin lock loses increments"
    why: "Every increment lands in both versions. The cost is burnt cores, not wrong answers."
explain: "Both numbers move with the machine and its load; the shape does not. Three cores held at full tilt doing nothing is the price of spinning through a long wait."
```

```quiz
id: the-order-that-cannot-lose-a-wakeup
question: "A waiter takes the wait-list lock, re-reads the state, pushes its handle and then parks; the unlocker stores 0 and then drains the list. What does the re-read inside the wait-list lock prevent?"
options:
  - text: "Parking with the lock free: without it a thread could decide to park just as the holder finished draining an empty list"
    correct: true
  - text: "Two threads pushing the same handle twice"
    why: "The wait-list lock already makes the push indivisible; a duplicate handle would only cost a spurious wakeup anyway."
  - text: "A deadlock between the wait-list lock and the mutex"
    why: "The wait-list lock is held for a push and nothing more, and never while parking."
  - text: "The lost wakeup, which is what the whole ordering is about"
    why: "That is what pushing before the park prevents, together with the drain happening after the store. The re-read is the other half."
explain: "Parking is also allowed to return without the token, so returning from `park` proves nothing: the thread goes back to the top and tries the compare-exchange again. The standard library's warning is that the coordination via the shared data structure is crucial, and that you must not call unknown code between setting up for parking and calling park — printing, for one, can park too."
```

```quiz
id: what-std-adds
question: "`std::sync::Mutex<u32>` is 12 bytes and its `lock` returns a `Result`. What are the two additions, and what do they cost?"
options:
  - text: "A futex word in place of the wait list, so the kernel keeps the queue and a syscall happens only when someone is waiting; and a poison flag, which makes `lock` report that a holder panicked while the value stays reachable"
    correct: true
  - text: "A wait list of thread handles and a reference count, which is why it is larger than the hand-built one"
    why: "There is no `Vec` of handles at all: 4 bytes of futex word, 1 byte of poison flag, the `u32`, and padding."
  - text: "Fairness and a timeout, which the hand-built lock lacks"
    why: "Those are real gaps in the hand-built lock, and the standard library does not fill them either."
  - text: "A poison flag that destroys the value, so a panic while holding the lock loses it"
    why: "Poisoning is only advisory: `PoisonError::into_inner` hands over the guard, and the lesson prints the increment the panicking thread had already made."
explain: "Neither addition changes the three parts. A flag, a cell, a guard — the rest is how long a waiter is willing to wait, and what it is told when the last holder left in a hurry."
```

## Practice

```task
id: the-ordering-miri-catches
title: The ordering Miri catches
goal: |
  `~/lab/spin` is a library crate with a spin lock and a test that two threads each increment through. The test passes. Miri, run over several schedules, does not: both of the lock's orderings are `Relaxed`, so nothing a thread writes under the lock is published to the thread that takes it next.

  Give the lock the pair of orderings that makes it a lock, without changing anything else. `cargo test` must still pass, and `MIRIFLAGS=-Zmiri-many-seeds=0..8 cargo +nightly miri test` must come back clean.
hints:
  - "Two lines take an `Ordering`: the swap in `lock`, and the store in the guard's `Drop`."
  - "The one that takes the lock needs everything the previous holder wrote; the one that frees it needs to publish everything this holder wrote."
  - "Miri prints the pair of accesses it raced, one in `deref_mut` and one at the call site. Both go away when the orderings pair up."
folder: /home/learner/lab/spin
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/spin/Cargo.toml ]; then
    pkg /home/learner/lab/spin
    cat > /home/learner/lab/spin/src/lib.rs <<'RS'
  use std::cell::UnsafeCell;
  use std::ops::{Deref, DerefMut};
  use std::sync::atomic::{AtomicBool, Ordering};

  /// A lock that holds the processor until it gets in.
  pub struct SpinLock<T> {
      locked: AtomicBool,
      value: UnsafeCell<T>,
  }

  // SAFETY: the value is reached only through a guard, and a guard exists only between the swap
  // that takes the flag and the store that frees it.
  unsafe impl<T: Send> Sync for SpinLock<T> {}

  pub struct Guard<'a, T> {
      lock: &'a SpinLock<T>,
  }

  impl<T> SpinLock<T> {
      pub const fn new(value: T) -> SpinLock<T> {
          SpinLock { locked: AtomicBool::new(false), value: UnsafeCell::new(value) }
      }

      pub fn lock(&self) -> Guard<'_, T> {
          while self.locked.swap(true, Ordering::Relaxed) {
              std::hint::spin_loop();
          }
          Guard { lock: self }
      }
  }

  impl<T> Deref for Guard<'_, T> {
      type Target = T;

      fn deref(&self) -> &T {
          // SAFETY: the guard proves the flag is ours
          unsafe { &*self.lock.value.get() }
      }
  }

  impl<T> DerefMut for Guard<'_, T> {
      fn deref_mut(&mut self) -> &mut T {
          // SAFETY: the guard proves the flag is ours, and `&mut self` that this is the only borrow
          unsafe { &mut *self.lock.value.get() }
      }
  }

  impl<T> Drop for Guard<'_, T> {
      fn drop(&mut self) {
          self.lock.locked.store(false, Ordering::Relaxed);
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use std::thread;

      #[test]
      fn every_increment_lands() {
          let counter = SpinLock::new(0u32);
          thread::scope(|s| {
              for _ in 0..2 {
                  s.spawn(|| {
                      for _ in 0..50 {
                          *counter.lock() += 1;
                      }
                  });
              }
          });
          assert_eq!(*counter.lock(), 100);
      }
  }
  RS
  fi
checks:
  - name: the test still passes
    run: |
      cd /home/learner/lab/spin || exit 0
      cargo test -q --offline --lib 2>&1 | grep -c "1 passed; 0 failed"
    expect: |
      1
    timeout: 300
  - name: miri finds nothing over eight schedules
    run: |
      cd /home/learner/lab/spin || exit 0
      MIRIFLAGS=-Zmiri-many-seeds=0..8 cargo +nightly miri test --offline > /var/tmp/spin.miri 2>&1 && echo "miri is clean" || echo "miri: $(grep -m 1 -o 'Undefined Behavior: [^(]*' /var/tmp/spin.miri)"
    expect: |
      miri is clean
    timeout: 300
  - name: the orderings pair up
    run: |
      cd /home/learner/lab/spin || exit 0
      grep -c -F "swap(true, Ordering::Acquire)" src/lib.rs
      grep -c -F "store(false, Ordering::Release)" src/lib.rs
      grep -c -F "Ordering::Relaxed" src/lib.rs
    expect: |
      1
      1
      0
    timeout: 300
solution: |
  cd /home/learner/lab/spin
  python3 - <<'PY'
  p = "src/lib.rs"
  t = open(p).read()
  t = t.replace("swap(true, Ordering::Relaxed)", "swap(true, Ordering::Acquire)")
  t = t.replace("store(false, Ordering::Relaxed)", "store(false, Ordering::Release)")
  open(p, "w").write(t)
  PY
  cargo test -q --offline --lib
  MIRIFLAGS=-Zmiri-many-seeds=0..8 cargo +nightly miri test --offline
```

```task
id: the-bound-that-makes-it-true
title: The bound that makes it true
goal: |
  `~/lab/shared` is a library crate with a working lock, and two `unsafe impl Sync` lines that promise more than the lock can keep. One says a `Mutex<T>` may be shared for any `T` at all, which would let a thread hand an `Rc` to another thread. The other says a `Guard<'_, T>` may be shared for any `T`, and sharing a guard shares the value behind it.

  Put the bound on each impl that makes the promise true, and leave everything else alone. Afterwards the crate's test must still pass, and a type that must not pass the bound must be rejected by the compiler.
hints:
  - "A `&Mutex<T>` lets another thread take the lock and get a `&mut T` — enough to move the value out, so the value must be one that may cross threads."
  - "A `&Guard<'_, T>` derefs to a `&T`, so two threads holding a reference to one guard both have a reference to the value."
  - "`Send` is the trait for crossing a thread boundary, `Sync` the one for being referenced from two threads at once."
folder: /home/learner/lab/shared
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shared/Cargo.toml ]; then
    pkg /home/learner/lab/shared
    cat > /home/learner/lab/shared/src/lib.rs <<'RS'
  use std::cell::UnsafeCell;
  use std::ops::{Deref, DerefMut};
  use std::sync::atomic::{AtomicBool, Ordering};

  /// A lock that holds the processor until it gets in.
  pub struct Mutex<T> {
      locked: AtomicBool,
      value: UnsafeCell<T>,
  }

  // SAFETY: the value is reached only through a guard, and a guard exists only between the swap
  // that takes the flag and the store that frees it.
  unsafe impl<T> Sync for Mutex<T> {}

  pub struct Guard<'a, T> {
      lock: &'a Mutex<T>,
  }

  // SAFETY: a shared reference to the guard hands out a shared reference to the value.
  unsafe impl<T> Sync for Guard<'_, T> {}

  impl<T> Mutex<T> {
      pub const fn new(value: T) -> Mutex<T> {
          Mutex { locked: AtomicBool::new(false), value: UnsafeCell::new(value) }
      }

      pub fn lock(&self) -> Guard<'_, T> {
          while self.locked.swap(true, Ordering::Acquire) {
              std::hint::spin_loop();
          }
          Guard { lock: self }
      }
  }

  impl<T> Deref for Guard<'_, T> {
      type Target = T;

      fn deref(&self) -> &T {
          // SAFETY: the guard proves the flag is ours
          unsafe { &*self.lock.value.get() }
      }
  }

  impl<T> DerefMut for Guard<'_, T> {
      fn deref_mut(&mut self) -> &mut T {
          // SAFETY: the guard proves the flag is ours, and `&mut self` that this is the only borrow
          unsafe { &mut *self.lock.value.get() }
      }
  }

  impl<T> Drop for Guard<'_, T> {
      fn drop(&mut self) {
          self.lock.locked.store(false, Ordering::Release);
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use std::thread;

      #[test]
      fn every_increment_lands() {
          let counter = Mutex::new(0u32);
          thread::scope(|s| {
              for _ in 0..2 {
                  s.spawn(|| {
                      for _ in 0..50 {
                          *counter.lock() += 1;
                      }
                  });
              }
          });
          assert_eq!(*counter.lock(), 100);
      }
  }
  RS
  fi
checks:
  - name: the test still passes
    run: |
      cd /home/learner/lab/shared || exit 0
      cargo test -q --offline --lib 2>&1 | grep -c "1 passed; 0 failed"
    expect: |
      1
    timeout: 300
  - name: both impls carry a bound
    run: |
      cd /home/learner/lab/shared || exit 0
      grep -c -E "^unsafe impl<T: Send> Sync for Mutex<T> \{\}" src/lib.rs
      grep -c -E "^unsafe impl<T: Sync> Sync for Guard<'_, T> \{\}" src/lib.rs
    expect: |
      1
      1
    timeout: 300
  - name: the bounds reject what they should
    run: |
      cd /home/learner/lab/shared || exit 0
      mkdir -p tests
      cat > tests/probe.rs <<'RS'
      use shared::{Guard, Mutex};

      fn assert_sync<T: Sync>() {}

      #[test]
      fn bounds_hold() {
          assert_sync::<Mutex<std::rc::Rc<u32>>>();
          assert_sync::<Guard<'static, std::cell::Cell<u32>>>();
      }
      RS
      cargo test -q --offline --test probe 2>&1 | grep -c -E "^error\[E0277\]"
      rm -f tests/probe.rs
    expect: |
      2
    timeout: 300
solution: |
  cd /home/learner/lab/shared
  python3 - <<'PY'
  p = "src/lib.rs"
  t = open(p).read()
  t = t.replace("unsafe impl<T> Sync for Mutex<T> {}", "unsafe impl<T: Send> Sync for Mutex<T> {}")
  t = t.replace("unsafe impl<T> Sync for Guard<'_, T> {}", "unsafe impl<T: Sync> Sync for Guard<'_, T> {}")
  open(p, "w").write(t)
  PY
  cargo test -q --offline --lib
```
