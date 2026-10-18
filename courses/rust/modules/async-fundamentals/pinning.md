---
id: pinning
title: "Pinning"
summary: "`poll` takes `self: Pin<&mut Self>`, and the compiler asks for `pin!` or `Box::pin` whenever a future is polled outside an `.await`. This lesson shows why: values move, and an async block can hold a reference into itself across an `.await`. It pins a value that notices when it's moved, with `pin!` and with `Box::pin`, reads the errors for moving it anyway, puts futures of different types in one `Vec`, sorts out which types are `Unpin`, and wraps a future of any type in a future of its own."
minutes: 45
objectives:
  - "Explain why an async block's future may hold references into itself, and why that makes it unsafe to move once it's polled"
  - "Pin a value with `pin!` and with `Box::pin`, and choose between them"
  - "Read the errors for moving a pinned value and for `Pin::new` on a type that isn't `Unpin`"
  - "Tell which types are `Unpin`, and opt a type out with `PhantomPinned`"
  - "Store futures of different types in one collection, and wrap a future of any type in one of your own"
sources:
  - title: "The Rust Programming Language, 17.5 A Closer Look at the Traits for Async"
    url: https://doc.rust-lang.org/book/ch17-05-traits-for-async.html
  - title: "std, Module std::pin"
    url: https://doc.rust-lang.org/std/pin/index.html
  - title: "std, Struct std::pin::Pin"
    url: https://doc.rust-lang.org/std/pin/struct.Pin.html
  - title: "std, Macro std::pin::pin"
    url: https://doc.rust-lang.org/std/pin/macro.pin.html
  - title: "std, Trait std::marker::Unpin"
    url: https://doc.rust-lang.org/std/marker/trait.Unpin.html
resources:
  - title: "Asynchronous Programming in Rust, Pinning"
    url: https://rust-lang.github.io/async-book/part-reference/pinning.html
    kind: article
    note: "Pinning from the start, with the projections and pinned fields this lesson leaves to the libraries."
  - title: "std, Struct std::marker::PhantomPinned"
    url: https://doc.rust-lang.org/std/marker/struct.PhantomPinned.html
    kind: reference
    note: "The marker that makes a type `!Unpin`."
  - title: "pin-project-lite"
    url: https://docs.rs/pin-project-lite
    kind: reference
    note: "The crate tokio and futures use to poll a future field without boxing it, with no unsafe in your code."
---

## Values move

"All values in Rust are trivially moveable." Moving a value, with a `let`, a function call, `Box::new` or a push onto a `Vec`, may copy its bytes to a new place. "The compiler is allowed to move a value to a new address without running any code to notify that value that its address has changed."

That's fine for nearly every type. Here is one that minds. `AddrTracker` is the std::pin docs' example, with a message of its own: it notes its address the first time it's checked, and panics if it's ever checked somewhere else. The package needs futures and tokio later in the lesson:

```console runnable
$ cargo new pinned
    Creating binary (application) `pinned` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add futures
    Updating crates.io index
      Adding futures v0.3.34 to dependencies
             Features:
             + alloc
             + async-await
             + executor
             + std
             - bilock
             - cfg-target-has-atomic
             - compat
             - futures-executor
             - io-compat
             - spin
             - thread-pool
             - unstable
             - write-all-vectored
    Updating crates.io index
     Locking 16 packages to highest Rust 1.99.0 compatible versions
$ cargo add tokio -F rt-multi-thread,time
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + rt
             + rt-multi-thread
             + time
             - bytes
             - fs
             - full
             - io-std
             - io-uring
             - io-util
             - libc
             - macros
             - mio
             - net
             - parking_lot
             - process
             - schedule-latency
             - signal
             - signal-hook-registry
             - socket2
             - sync
             - taskdump
             - test-util
             - tokio-macros
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding tokio v1.53.3
```

```console runnable
$ cat src/main.rs
// remembers the address it was first checked at, and panics if it's checked anywhere else
#[derive(Default)]
struct AddrTracker(Option<usize>);

impl AddrTracker {
    fn check_for_move(&mut self) {
        let current = self as *mut Self as usize;
        match self.0 {
            None => self.0 = Some(current),
            Some(first) => assert!(first == current, "moved: checked at two addresses"),
        }
    }
}

fn main() {
    let mut tracker = AddrTracker::default();
    tracker.check_for_move();
    tracker.check_for_move();
    println!("checked twice, in the same place");
    let mut boxed = Box::new(tracker);
    println!("moved into a Box");
    boxed.check_for_move();
}
$ cargo run -q
checked twice, in the same place
moved into a Box

thread 'main' (107505) panicked at src/main.rs:10:28:
moved: checked at two addresses
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `self as *mut Self as usize` is the address of the value `check_for_move` was called on. Turning a reference into a raw pointer and a number is safe; only reading through a raw pointer needs `unsafe`.
- The two checks on `tracker` were at the same address, a local of `main`.
- `Box::new(tracker)` moved it onto the heap. The bytes came along, including the old address in `self.0`, so the next check panicked.
- The panic's thread name is followed by its id, here `107505`; it differs on each run.

`AddrTracker` only notices. A type that relies on its address, by holding a pointer into itself, is broken by a move: "if that value is moved, the pointer will still point to the old address where the value was located and not into the new location of self, thus becoming invalid." "A key example of such self-referential types are the state machines generated by the compiler to implement Future for async fns."

## Pinning a value

"We say that a value has been pinned when it has been put into a state where it is guaranteed to remain located at the same place in memory from the time it is pinned until its drop is called." Rust does it with the type `Pin`, wrapped around a pointer: `Pin<&mut T>`, `Pin<Box<T>>`. "A Pin<Ptr> does not pin the Ptr; instead, it pins the pointer’s pointee value." Safe code can reach the value through the `Pin`, but never in a way that lets it move.

Here `AddrTracker` is pinned with the `pin!` macro, which "Constructs a Pin<&mut T>, by pinning a value: T locally.". Two changes make it a type that can be pinned:

```console runnable
$ cat src/main.rs
use std::cell::Cell;
use std::marker::PhantomPinned;
use std::pin::{Pin, pin};

// remembers the address it was first checked at, and panics if it's checked anywhere else
struct AddrTracker {
    first: Cell<Option<usize>>,
    // makes AddrTracker !Unpin: once it's pinned, it stays put
    _pin: PhantomPinned,
}

impl AddrTracker {
    fn new() -> AddrTracker {
        AddrTracker { first: Cell::new(None), _pin: PhantomPinned }
    }

    fn check_for_move(self: Pin<&Self>) {
        let current = &*self as *const Self as usize;
        match self.first.get() {
            None => self.first.set(Some(current)),
            Some(first) => assert!(first == current, "moved: checked at two addresses"),
        }
    }
}

fn main() {
    let tracker: Pin<&mut AddrTracker> = pin!(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker.as_ref().check_for_move();
    println!("checked twice, in the same place");
}
$ cargo run -q
checked twice, in the same place
```

- `PhantomPinned` is a field of size zero whose only job is to make `AddrTracker` not `Unpin`. The next sections show what that means.
- `check_for_move` takes `self: Pin<&Self>`, so it can only be called on a pinned tracker. `tracker.as_ref()` turns the `Pin<&mut AddrTracker>` into a `Pin<&AddrTracker>`, the way `as_mut()` reborrowed a `Pin<&mut>` for each poll in the last lesson.
- `first` is a `Cell`, so `check_for_move` can set it through a shared reference. A `Pin<&mut AddrTracker>` doesn't give out a `&mut AddrTracker`, as the next section shows.
- Both checks were at the same address. `pin!(AddrTracker::new())` moved the tracker into a place of its own and handed back a `Pin<&mut AddrTracker>`; the tracker can't be reached any other way.

## What a Pin won't do

Moving the tracker out of its `Pin`:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let tracker: Pin<&mut AddrTracker> = pin!(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker.as_ref().check_for_move();
    println!("checked twice, in the same place");
    let boxed = Box::new(*tracker);
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0507]: cannot move out of dereference of `Pin<&mut AddrTracker>`
  --> src/main.rs:31:26
   |
31 |     let boxed = Box::new(*tracker);
   |                          ^^^^^^^^ move occurs because value has type `AddrTracker`, which does not implement the `Copy` trait
   |
note: if `AddrTracker` implemented `Clone`, you could clone the value
  --> src/main.rs:6:1
   |
 6 | struct AddrTracker {
   | ^^^^^^^^^^^^^^^^^^ consider implementing `Clone` for this type
...
31 |     let boxed = Box::new(*tracker);
   |                          -------- you could clone this value
```

- `*tracker` goes through the `Pin` to the tracker, and `Box::new` would move it out: ``cannot move out of dereference of `Pin<&mut AddrTracker>` ``. A `Pin`, like a `&mut`, doesn't own what it points to.

Swapping a new tracker in with `std::mem::replace`, which moves the old one out:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let mut tracker: Pin<&mut AddrTracker> = pin!(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker.as_ref().check_for_move();
    println!("checked twice, in the same place");
    let old = std::mem::replace(&mut *tracker, AddrTracker::new());
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0596]: cannot borrow data in dereference of `Pin<&mut AddrTracker>` as mutable
  --> src/main.rs:31:33
   |
31 |     let old = std::mem::replace(&mut *tracker, AddrTracker::new());
   |                                 ^^^^^^^^^^^^^ cannot borrow as mutable
   |
   = help: trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Pin<&mut AddrTracker>`
```

- `mem::replace` needs a `&mut AddrTracker`, and the `Pin` won't give one out: ``trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Pin<&mut AddrTracker>` ``.
- That's the whole trick. "Pin disallows the ability to access the wrapped pointer in ways that would allow the user to move the underlying pointee value or otherwise re-use that memory for something else without using unsafe." It's done with types alone: "Pinning does not require nor make use of any compiler “magic”".

## Without PhantomPinned

The same program with the `PhantomPinned` field taken out, and the moved-out tracker checked again:

```console runnable
$ cat src/main.rs
use std::cell::Cell;
use std::pin::{Pin, pin};

// remembers the address it was first checked at, and panics if it's checked anywhere else
struct AddrTracker {
    first: Cell<Option<usize>>,
}

impl AddrTracker {
    fn new() -> AddrTracker {
        AddrTracker { first: Cell::new(None) }
    }

    fn check_for_move(self: Pin<&Self>) {
        let current = &*self as *const Self as usize;
        match self.first.get() {
            None => self.first.set(Some(current)),
            Some(first) => assert!(first == current, "moved: checked at two addresses"),
        }
    }
}

fn main() {
    let mut tracker: Pin<&mut AddrTracker> = pin!(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker.as_ref().check_for_move();
    println!("checked twice, in the same place");
    // AddrTracker is Unpin now, so the Pin hands out a &mut, and a &mut can move it out
    let old = std::mem::replace(&mut *tracker, AddrTracker::new());
    let boxed = Box::new(old);
    Pin::new(&*boxed).check_for_move();
}
$ cargo run -q
checked twice, in the same place

thread 'main' (107803) panicked at src/main.rs:18:28:
moved: checked at two addresses
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- Now it compiled: `&mut *tracker` gave a `&mut AddrTracker`, `mem::replace` moved the old tracker out, and `Box::new` moved it onto the heap.
- The check panicked. The `pin!` didn't stop anything, because `AddrTracker` is now `Unpin`.

`Unpin` is an auto trait, like `Send` and `Sync`: the compiler implements it for a type whose fields are all `Unpin`, and nearly every type is. For a type that is `Unpin`, a `Pin` is no restriction at all: "When T: Unpin, Pin<Box<T>> functions identically to a non-pinning Box<T>; similarly, Pin<&mut T> would impose no additional restrictions above a regular &mut T." `Cell<Option<usize>>` is `Unpin`, so the tracker was too, until `PhantomPinned` opted it out.

So a type that relies on not moving must not be `Unpin`, or its `Pin`s promise nothing: "It is the responsibility of the implementor of a type that relies upon pinning for soundness to ensure that type is not marked as Unpin by adding PhantomPinned field."

## Box::pin

`pin!` pins a value where it is, in the function's frame. `Box::pin` puts the value on the heap and pins it there, in one step, giving a `Pin<Box<T>>`:

```console runnable
$ cat src/main.rs
use std::cell::Cell;
use std::marker::PhantomPinned;
use std::pin::Pin;

// remembers the address it was first checked at, and panics if it's checked anywhere else
struct AddrTracker {
    first: Cell<Option<usize>>,
    _pin: PhantomPinned,
}

impl AddrTracker {
    fn new() -> AddrTracker {
        AddrTracker { first: Cell::new(None), _pin: PhantomPinned }
    }

    fn check_for_move(self: Pin<&Self>) {
        let current = &*self as *const Self as usize;
        match self.first.get() {
            None => self.first.set(Some(current)),
            Some(first) => assert!(first == current, "moved: checked at two addresses"),
        }
    }
}

// makes a tracker, checks it once, and returns it
fn checked_tracker() -> Pin<Box<AddrTracker>> {
    let tracker = Box::pin(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker
}

fn main() {
    let tracker = checked_tracker();
    let mut trackers = Vec::new();
    trackers.push(tracker);
    trackers[0].as_ref().check_for_move();
    println!("the Box moved twice, the tracker didn't");
}
$ cargo run -q
the Box moved twice, the tracker didn't
```

- `checked_tracker` made a tracker in a `Box::pin`, checked it, and returned the `Pin<Box<AddrTracker>>`. Returning it moved the box, and so did `trackers.push(tracker)`.
- The tracker didn't move: it stayed where the box put it on the heap, so the check in `main` found the same address. "In fact, the Box pointer can still move around freely. Remember: we care about making sure the data ultimately being referenced stays in place."

`pin!` can't do that. The same function with `pin!`:

```console runnable
$ sed -n '/^\/\/ makes a tracker/,$p' src/main.rs
// makes a tracker, checks it once, and returns it
fn checked_tracker() -> Pin<&'static mut AddrTracker> {
    let tracker = pin!(AddrTracker::new());
    tracker.as_ref().check_for_move();
    tracker
}

fn main() {
    let tracker = checked_tracker();
    tracker.as_ref().check_for_move();
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0515]: cannot return value referencing temporary value
  --> src/main.rs:29:5
   |
27 |     let tracker = pin!(AddrTracker::new());
   |                   ------------------------ temporary value created here
28 |     tracker.as_ref().check_for_move();
29 |     tracker
   |     ^^^^^^^ returns a value referencing data owned by the current function
```

- The tracker lives in `checked_tracker`'s frame, and the `Pin<&mut>` borrows it: ``returns a value referencing data owned by the current function``. `'static` is only there to get past the missing lifetime; no lifetime would make it work.

Use `pin!` for a value pinned and used in one place, with no allocation. Use `Box::pin` when the pinned value must be returned, stored, or kept in a collection: the compiler's note says the same, ``consider using `Box::pin` if you need to access the pinned value outside of the current scope``.

## Why futures are pinned

An async block's future holds the block's local variables, and a local can borrow another local across an `.await`:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::task::{Context, Poll, Waker};

// pending the first time it's polled, ready the second
struct YieldOnce(bool);

impl Future for YieldOnce {
    type Output = ();

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        if self.0 {
            return Poll::Ready(());
        }
        self.0 = true;
        cx.waker().wake_by_ref();
        Poll::Pending
    }
}

fn main() {
    let mut cx = Context::from_waker(Waker::noop());

    let mut step = YieldOnce(false);
    println!("YieldOnce: {:?}", Pin::new(&mut step).poll(&mut cx));

    let mut future = async {
        let numbers = [1, 2, 3];
        // a reference into the future's own state, kept across the .await
        let first = &numbers[0];
        YieldOnce(false).await;
        println!("first is still {first}");
    };
    println!("async block: {:?}", Pin::new(&mut future).poll(&mut cx));
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0277]: `{async block@src/main.rs:26:22: 26:27}` cannot be unpinned
    --> src/main.rs:33:44
     |
  33 |     println!("async block: {:?}", Pin::new(&mut future).poll(&mut cx));
     |                                   -------- ^^^^^^^^^^^ the trait `Unpin` is not implemented for `{async block@src/main.rs:26:22: 26:27}`
     |                                   |
     |                                   required by a bound introduced by this call
     |
     = note: consider using the `pin!` macro
             consider using `Box::pin` if you need to access the pinned value outside of the current scope
note: required by a bound in `Pin::<Ptr>::new`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/pin.rs:1159:25
     |
1159 | impl<Ptr: Deref<Target: Unpin>> Pin<Ptr> {
     |                         ^^^^^ required by this bound in `Pin::<Ptr>::new`
...
1181 |     pub const fn new(pointer: Ptr) -> Pin<Ptr> {
     |                  --- required by a bound in this associated function

$ cargo build -q 2>&1 | grep -E '^error'
error[E0277]: `{async block@src/main.rs:26:22: 26:27}` cannot be unpinned
error: could not compile `pinned` (bin "pinned") due to 1 previous error
```

- `numbers` lives in the future while it waits at the `.await`, and so does `first`, a reference to `numbers[0]`. The future holds a pointer into itself; if it moved between polls, `first` would point at where it used to be.
- So async blocks and async fns are never `Unpin`: `` `{async block@src/main.rs:26:22: 26:27}` cannot be unpinned ``. `Pin::new` only takes a pointer to an `Unpin` type, as its `impl` line in the error shows: `impl<Ptr: Deref<Target: Unpin>> Pin<Ptr>`.
- `YieldOnce`, a struct with one `bool`, is `Unpin`, and `Pin::new(&mut step)` was fine. That's why `Greet` in the last lesson could poll its `YieldOnce` with `Pin::new`.

Pinned with `pin!`, as the note suggests:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let mut cx = Context::from_waker(Waker::noop());

    let mut step = YieldOnce(false);
    println!("YieldOnce: {:?}", Pin::new(&mut step).poll(&mut cx));

    let mut future = pin!(async {
        let numbers = [1, 2, 3];
        // a reference into the future's own state, kept across the .await
        let first = &numbers[0];
        YieldOnce(false).await;
        println!("first is still {first}");
    });
    println!("async block: {:?}", future.as_mut().poll(&mut cx));
    println!("async block: {:?}", future.as_mut().poll(&mut cx));
}
$ cargo run -q
YieldOnce: Pending
async block: Pending
first is still 1
async block: Ready(())
```

- The first poll ran to the `.await`, with `first` pointing into the future, and returned `Pending`. The second picked up there and printed `first is still 1`.
- The future didn't move between the polls, and couldn't have: it's only reachable through its `Pin`. A future must be pinned before its first poll, and stays pinned until it's dropped. Moving it before the first poll is fine, which is how `pin!` could move it into place.

That's the reason for `self: Pin<&mut Self>` in `poll`: whoever polls a future must first promise it won't move again. `.await` makes that promise for you: the future it awaits is pinned in the awaiting future's state, which is itself pinned. "Directly awaiting a future with await pins the future implicitly."

## A collection of futures

The Book's case: futures of different types, in one `Vec`. Each async block is a type of its own, so the `Vec` holds trait objects, `Box<dyn Future<Output = ()>>`, and `join_all` from futures awaits them all:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use futures::future::join_all;
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let slow = async {
            sleep(Duration::from_millis(200)).await;
            println!("slow is done");
        };
        let fast = async {
            sleep(Duration::from_millis(100)).await;
            println!("fast is done");
        };
        let at_once = async {
            println!("at_once is done");
        };
        let futures: Vec<Box<dyn Future<Output = ()>>> =
            vec![Box::new(slow), Box::new(fast), Box::new(at_once)];
        join_all(futures).await;
    });
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0277]: `dyn futures::Future<Output = ()>` cannot be unpinned
   --> src/main.rs:21:18
    |
 21 |         join_all(futures).await;
    |         -------- ^^^^^^^ the trait `Unpin` is not implemented for `dyn futures::Future<Output = ()>`
    |         |
    |         required by a bound introduced by this call
    |
    = note: consider using the `pin!` macro
            consider using `Box::pin` if you need to access the pinned value outside of the current scope
    = note: required for `Box<dyn futures::Future<Output = ()>>` to implement `futures::Future`
note: required by a bound in `join_all`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/futures-util-0.3.34/src/future/join_all.rs:105:14
    |
102 | pub fn join_all<I>(iter: I) -> JoinAll<I::Item>
    |        -------- required by a bound in this function
...
105 |     I::Item: Future,
    |              ^^^^^^ required by this bound in `join_all`

$ cargo build -q 2>&1 | grep -E '^error'
error[E0277]: `dyn futures::Future<Output = ()>` cannot be unpinned
error[E0277]: `dyn futures::Future<Output = ()>` cannot be unpinned
error[E0277]: `dyn futures::Future<Output = ()>` cannot be unpinned
error: could not compile `pinned` (bin "pinned") due to 3 previous errors
```

- ``required for `Box<dyn futures::Future<Output = ()>>` to implement `futures::Future` ``: a `Box<F>` is a future only if `F` is `Unpin`, and a `dyn Future` might not be.
- `futures::Future` is std's `Future`, which futures re-exports under its own name.

`Box::pin` instead of `Box::new`, and `Pin<Box<...>>` in the type:

```console runnable
$ grep -n -E 'Pin|pin' src/main.rs
1:use std::pin::Pin;
20:        let futures: Vec<Pin<Box<dyn Future<Output = ()>>>> =
21:            vec![Box::pin(slow), Box::pin(fast), Box::pin(at_once)];
$ cargo run -q
at_once is done
fast is done
slow is done
```

- `Pin<Box<dyn Future<Output = ()>>>` is a future whatever the boxed future is, so `join_all` took the `Vec` and ran the three together: `at_once` first, `fast` after 100ms, `slow` after 200ms.

Or pinned in place with `pin!`, and a `Vec` of `Pin<&mut dyn Future<Output = ()>>`, as the Book does:

```console runnable
$ grep -n -E 'Pin|pin' src/main.rs
1:use std::pin::{Pin, pin};
9:        let slow = pin!(async {
13:        let fast = pin!(async {
17:        let at_once = pin!(async {
20:        let futures: Vec<Pin<&mut dyn Future<Output = ()>>> = vec![slow, fast, at_once];
$ cargo run -q
at_once is done
fast is done
slow is done
```

- The same result, without the three allocations. The `Vec` borrows the futures, so it can't outlive this block; a function that returns its futures needs `Box::pin`.

## Which types are Unpin

`assert_unpin` compiles only for an `Unpin` argument. Nine calls, three errors:

```console runnable
$ cat src/main.rs
use std::marker::PhantomPinned;

fn assert_unpin<T: Unpin>(_: &T) {}

struct Plain {
    count: u32,
    name: String,
}

struct Pinned {
    count: u32,
    _pin: PhantomPinned,
}

async fn nothing() {}

fn main() {
    assert_unpin(&5);
    assert_unpin(&String::from("text"));
    assert_unpin(&Plain { count: 0, name: String::new() });
    assert_unpin(&Box::new(nothing()));
    assert_unpin(&Box::pin(nothing()));
    assert_unpin(&std::future::ready(5));
    assert_unpin(&nothing());
    assert_unpin(&async {});
    assert_unpin(&Pinned { count: 0, _pin: PhantomPinned });
}
$ cargo build -q 2>&1 | grep -A1 '^error'
error[E0277]: `{async fn body of nothing()}` cannot be unpinned
  --> src/main.rs:24:18
--
error[E0277]: `{async block@src/main.rs:25:19: 25:24}` cannot be unpinned
  --> src/main.rs:25:18
--
error[E0277]: `PhantomPinned` cannot be unpinned
  --> src/main.rs:26:18
--
error: could not compile `pinned` (bin "pinned") due to 3 previous errors
```

- Lines 18 to 23 compiled: `5`, a `String`, a struct of `Unpin` fields, a `Box<T>` of anything, a `Pin<Box<T>>`, and `std::future::ready(5)`, a future with no `.await` in it.
- A `Box<T>` is `Unpin` even when `T` isn't: moving the box doesn't move the `T`. That's why `Pin<Box<T>>` can always be moved and polled.
- Line 24, an async fn's future, and line 25, an async block that borrows nothing, aren't `Unpin`. The compiler doesn't look inside: every async fn and block is `!Unpin`.
- Line 26: a struct with a `PhantomPinned` field isn't `Unpin`.

`Unpin` can also be implemented by hand, `impl Unpin for Wrapper {}`, with no `unsafe`. It's a promise that the type never gives out a `Pin` to a field that needs one: "You may also in this situation impl Unpin for Struct {} even if the type of field is not Unpin." Written without that care, it lets safe code move the field, so it's rarely what you want. Leave `Unpin` to the compiler, and add a `PhantomPinned` field to a type whose soundness depends on not moving.

## A future that wraps a future

`Logged` wraps any future and prints each time it's polled. Its `poll` has a `Pin<&mut Logged<F>>`, and must poll `inner` with a `Pin<&mut F>`:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::task::{Context, Poll};

// pending the first time it's polled, ready the second
struct YieldOnce(bool);

impl Future for YieldOnce {
    type Output = ();

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        if self.0 {
            return Poll::Ready(());
        }
        self.0 = true;
        cx.waker().wake_by_ref();
        Poll::Pending
    }
}

// wraps a future, printing each time it's polled
struct Logged<F> {
    name: &'static str,
    polls: u32,
    inner: F,
}

impl<F: Future> Future for Logged<F> {
    type Output = F::Output;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<F::Output> {
        self.polls += 1;
        println!("{} poll {}", self.name, self.polls);
        Pin::new(&mut self.inner).poll(cx)
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let job = async {
        YieldOnce(false).await;
        YieldOnce(false).await;
        42
    };
    let answer = runtime.block_on(Logged { name: "job", polls: 0, inner: job });
    println!("the answer is {answer}");
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0277]: `F` cannot be unpinned
    --> src/main.rs:33:18
     |
  33 |         Pin::new(&mut self.inner).poll(cx)
     |         -------- ^^^^^^^^^^^^^^^ the trait `Unpin` is not implemented for `F`
     |         |
     |         required by a bound introduced by this call
     |
     = note: consider using the `pin!` macro
             consider using `Box::pin` if you need to access the pinned value outside of the current scope
note: required by a bound in `Pin::<Ptr>::new`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/pin.rs:1159:25
     |
1159 | impl<Ptr: Deref<Target: Unpin>> Pin<Ptr> {
     |                         ^^^^^ required by this bound in `Pin::<Ptr>::new`
...
1181 |     pub const fn new(pointer: Ptr) -> Pin<Ptr> {
     |                  --- required by a bound in this associated function
help: consider further restricting type parameter `F` with trait `Unpin`
     |
  27 | impl<F: Future + std::marker::Unpin> Future for Logged<F> {
     |                ++++++++++++++++++++
```

- `Pin::new(&mut self.inner)` needs `F: Unpin`, and `F` could be anything. The compiler's help is to add the bound.

With `F: Future + Unpin`:

```console runnable
$ grep -n 'impl<F' src/main.rs
27:impl<F: Future + Unpin> Future for Logged<F> {
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error[E0277]: `{async block@src/main.rs:39:15: 39:20}` cannot be unpinned
  --> src/main.rs:44:26
   |
44 |     let answer = runtime.block_on(Logged { name: "job", polls: 0, inner: job });
   |                          ^^^^^^^^ the trait `Unpin` is not implemented for `{async block@src/main.rs:39:15: 39:20}`
   |
   = note: consider using the `pin!` macro
           consider using `Box::pin` if you need to access the pinned value outside of the current scope
note: required for `Logged<{async block@src/main.rs:39:15: 39:20}>` to implement `Future`
  --> src/main.rs:27:25
   |
27 | impl<F: Future + Unpin> Future for Logged<F> {
   |                  -----  ^^^^^^     ^^^^^^^^^
   |                  |
   |                  unsatisfied trait bound introduced here
```

- `Logged` compiled, and the error moved to the caller: `job` is an async block, and not `Unpin`. The bound shuts out the futures most worth wrapping.

Storing the future pinned in a box, `Pin<Box<F>>`:

```console runnable
$ sed -n '/^\/\/ wraps a future/,$p' src/main.rs
// wraps a future, printing each time it's polled
struct Logged<F> {
    name: &'static str,
    polls: u32,
    inner: Pin<Box<F>>,
}

impl<F: Future> Future for Logged<F> {
    type Output = F::Output;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<F::Output> {
        self.polls += 1;
        println!("{} poll {}", self.name, self.polls);
        self.inner.as_mut().poll(cx)
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let job = async {
        YieldOnce(false).await;
        YieldOnce(false).await;
        42
    };
    let answer = runtime.block_on(Logged { name: "job", polls: 0, inner: Box::pin(job) });
    println!("the answer is {answer}");
}
$ cargo run -q
job poll 1
job poll 2
job poll 3
the answer is 42
$ cargo tree -i pin-project-lite
pin-project-lite v0.2.17
├── futures-util v0.3.34
│   ├── futures v0.3.34
│   │   └── pinned v0.1.0 (/home/learner/lab/pinned)
│   └── futures-executor v0.3.34
│       └── futures v0.3.34 (*)
└── tokio v1.53.3
    └── pinned v0.1.0 (/home/learner/lab/pinned)
```

- `Logged<F>` takes any future now. `self.inner.as_mut()` gives the `Pin<&mut F>` that `poll` needs.
- `Logged` itself is `Unpin` whatever `F` is: its fields are a `&str`, a `u32` and a `Pin<Box<F>>`. So `self.polls += 1` went through the `Pin` to the field, which it couldn't for a `!Unpin` type.
- Three polls: `job` was pending at each `YieldOnce`, and ready on the third.

The cost is one allocation per `Logged`. Libraries avoid it by keeping `inner: F` in place and turning a `Pin<&mut Self>` into a `Pin<&mut F>` for that one field, a "projection", which takes `unsafe` code following the rules in the std::pin docs. The pin-project-lite crate writes that code for you from a macro, and it's what tokio and futures use: `cargo tree -i` showed both depending on it. For your own wrappers, `Pin<Box<F>>` is simple and safe.

## Check yourself

```quiz
id: pin-box-what-moves
question: "`trackers.push(tracker)` moved a `Pin<Box<AddrTracker>>`, and the next check found the same address. Why?"
options:
  - text: "The `Box` moved; the tracker it points to stayed where it was on the heap"
    correct: true
  - text: "`Pin` stops the `Box` from moving"
    why: "\"A Pin<Ptr> does not pin the Ptr; instead, it pins the pointer’s pointee value.\" The box was returned and pushed: moved twice."
  - text: "`push` doesn't move its argument"
    why: "It does. Only the tracker on the heap didn't move."
explain: "A `Pin<Box<T>>` is a pointer that can move freely to a `T` that can't."
```

```quiz
id: async-not-unpin
question: "Why aren't the futures of async blocks and async fns `Unpin`?"
options:
  - text: "A local can borrow another local across an `.await`, so the future may hold a pointer into itself"
    correct: true
  - text: "They're stored on the heap"
    why: "An async block's future is a value like any other; `pin!` kept one on the stack."
  - text: "Only the ones with references inside are `!Unpin`"
    why: "`async {}`, which borrows nothing, wasn't `Unpin` either. The compiler doesn't look inside."
explain: "\"A key example of such self-referential types are the state machines generated by the compiler to implement Future for async fns.\""
```

```quiz
id: unpin-pin-no-guard
question: "Without `PhantomPinned`, the pinned tracker was moved out with `mem::replace` and the check panicked. Why did it compile?"
options:
  - text: "`AddrTracker` was `Unpin`, and a `Pin<&mut T>` of an `Unpin` `T` gives out a `&mut T`"
    correct: true
  - text: "`mem::replace` is allowed to ignore a `Pin`"
    why: "With `PhantomPinned`, the same line was refused: no `DerefMut`, so no `&mut`."
  - text: "`pin!` only works on async blocks"
    why: "It pins any value; for an `Unpin` value, the pin just doesn't restrict anything."
explain: "A type that relies on staying put must not be `Unpin`."
```

```quiz
id: pin-or-box-pin
question: "A function makes a future and must return it pinned. Which works?"
options:
  - text: "`Box::pin(future)`, returning a `Pin<Box<...>>`"
    correct: true
  - text: "`pin!(future)`, returning a `Pin<&mut ...>`"
    why: "`pin!` pins the value in the function's frame: ``returns a value referencing data owned by the current function``."
  - text: "Returning the future and pinning it with `Pin::new` in the caller"
    why: "`Pin::new` only takes pointers to `Unpin` types, and an async block's future isn't one."
explain: "`pin!` for here and now, with no allocation; `Box::pin` to return, store or collect."
```

```quiz
id: join-all-unpin
question: "`join_all` refused a `Vec<Box<dyn Future<Output = ()>>>`. What's the smallest fix that keeps the `Vec` of boxes?"
options:
  - text: "`Box::pin` instead of `Box::new`, and `Vec<Pin<Box<dyn Future<Output = ()>>>>`"
    correct: true
  - text: "Add `+ Unpin` to the trait object type"
    why: "Then the async blocks couldn't go in the `Vec` at all: they aren't `Unpin`."
  - text: "Await each future in turn instead"
    why: "That compiles, but runs them one after another; `join_all` ran them together."
explain: "A `Pin<Box<F>>` is a future for any `F`; a `Box<F>` only for an `Unpin` `F`."
```

```quiz
id: wrapper-box
question: "Why did storing `inner` as a `Pin<Box<F>>` let `Logged` wrap an async block?"
options:
  - text: "The box pins `F` on the heap, `as_mut()` gives the `Pin<&mut F>` to poll it, and `Logged` itself stays `Unpin`"
    correct: true
  - text: "`Box` makes `F` `Unpin`"
    why: "`F` is still `!Unpin`; it's the `Pin<Box<F>>` that is `Unpin`."
  - text: "`Pin<Box<F>>` skips the pinning rules"
    why: "It follows them: the `F` never moves after `Box::pin`."
explain: "The cost is one allocation; projections avoid it, with `unsafe` or pin-project-lite."
```

```command
id: tree-invert
question: "Show which packages in the dependency tree depend on `pin-project-lite`, with Cargo."
accept: ["cargo tree -i pin-project-lite", "cargo tree --invert pin-project-lite"]
pattern: '^cargo tree (-i|--invert) pin-project-lite$'
placeholder: cargo tree …
```

```command
id: errors-with-lines
question: "Build the package quietly with Cargo, and show only the lines that start with `error`, each with the line after it."
accept: ["cargo build -q 2>&1 | grep -A1 '^error'", "cargo build -q 2>&1 | grep -A 1 '^error'"]
pattern: '^cargo build (-q|--quiet) 2>&1 \| grep (-A ?1|--after-context=1) (''\^error''|"\^error"|\^error)$'
placeholder: cargo build …
```

## Practice

```task
id: mixed-jobs
title: Jobs of different kinds
goal: |
  In `~/lab/jobs`, write `start` in `src/lib.rs`. It takes a list of `Job`s and returns a future for each, in the same order, so they can all run together. Each job is a different async block, so the `Vec` holds them boxed and pinned:

  - `Job::Wait(ms)` sleeps `ms` milliseconds with `tokio::time::sleep`, then gives `waited 300ms` for `Wait(300)`.
  - `Job::Sum(numbers)` gives `the sum is 6` for `Sum(vec![1, 2, 3])`.
  - `Job::Echo(text)` gives `echo: hello` for `Echo("hello")`.

  `cargo run` prints:

  ```
  waited 300ms
  the sum is 6
  echo: hello
  waited 100ms
  ```
hints:
  - "`jobs.into_iter().map(...)` with a `match` inside: each arm makes a `Box::pin(async move { ... })`."
  - "The arms are different types until they're boxed. Give the closure a return type, `|job| -> Pin<Box<dyn Future<Output = String>>> { ... }`, and each arm is converted to it."
folder: /home/learner/lab/jobs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/jobs/Cargo.toml ]; then
    pkg /home/learner/lab/jobs
    cat > /home/learner/lab/jobs/src/lib.rs <<'RS'
  use std::pin::Pin;

  pub enum Job {
      /// sleeps this many milliseconds, then gives "waited 300ms"
      Wait(u64),
      /// gives "the sum is 6" for 1, 2 and 3
      Sum(Vec<u32>),
      /// gives "echo: hello" for "hello"
      Echo(String),
  }

  /// A future for each job, in the same order, to run together.
  pub fn start(jobs: Vec<Job>) -> Vec<Pin<Box<dyn Future<Output = String>>>> {
      todo!()
  }
  RS
    cat > /home/learner/lab/jobs/src/main.rs <<'RS'
  use futures::future::join_all;
  use jobs::{Job, start};

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let jobs = vec![
              Job::Wait(300),
              Job::Sum(vec![1, 2, 3]),
              Job::Echo(String::from("hello")),
              Job::Wait(100),
          ];
          for result in join_all(start(jobs)).await {
              println!("{result}");
          }
      });
  }
  RS
  fi
checks:
  - name: cargo run prints each job's result
    run: |
      cd /home/learner/lab/jobs || exit 1
      cargo build -q 2>/var/cache/sy-grade/jobs.err || { grep -m 1 -E '^error' /var/cache/sy-grade/jobs.err; exit 0; }
      timeout 20 ./target/debug/jobs 2>/var/cache/sy-grade/jobs.run || grep -m 1 panicked /var/cache/sy-grade/jobs.run
    expect: |
      waited 300ms
      the sum is 6
      echo: hello
      waited 100ms
    timeout: 300
  - name: Ten waits of 300ms run together
    run: |
      # a test of the learner's library: ten Wait(300) jobs must take well under the 3s they'd take in turn
      d=/var/cache/sy-grade/jobs
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/jobs/src /home/learner/lab/jobs/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/together.rs <<'RS'
      use futures::future::join_all;
      use jobs::{Job, start};
      use std::time::{Duration, Instant};

      #[test]
      fn ten_waits_run_together() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let started = Instant::now();
          let results = runtime.block_on(join_all(start((0..10).map(|_| Job::Wait(300)).collect())));
          assert_eq!(results, vec![String::from("waited 300ms"); 10]);
          assert!(started.elapsed() < Duration::from_millis(2000), "took {:?}", started.elapsed());
      }

      #[test]
      fn sums_and_echoes() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let jobs = vec![Job::Sum(vec![]), Job::Echo(String::new()), Job::Sum(vec![40, 2])];
          let results = runtime.block_on(join_all(start(jobs)));
          assert_eq!(results, ["the sum is 0", "echo: ", "the sum is 42"]);
      }
      RS
      if timeout 100 cargo test -q --test together >/dev/null 2>&1; then echo "together, in order"; else echo "the test fails"; fi
    expect: "together, in order"
    timeout: 300
solution: |
  cd /home/learner/lab/jobs
  cat > src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::time::Duration;

  pub enum Job {
      /// sleeps this many milliseconds, then gives "waited 300ms"
      Wait(u64),
      /// gives "the sum is 6" for 1, 2 and 3
      Sum(Vec<u32>),
      /// gives "echo: hello" for "hello"
      Echo(String),
  }

  /// A future for each job, in the same order, to run together.
  pub fn start(jobs: Vec<Job>) -> Vec<Pin<Box<dyn Future<Output = String>>>> {
      jobs.into_iter()
          .map(|job| -> Pin<Box<dyn Future<Output = String>>> {
              match job {
                  Job::Wait(ms) => Box::pin(async move {
                      tokio::time::sleep(Duration::from_millis(ms)).await;
                      format!("waited {ms}ms")
                  }),
                  Job::Sum(numbers) => Box::pin(async move { format!("the sum is {}", numbers.iter().sum::<u32>()) }),
                  Job::Echo(text) => Box::pin(async move { format!("echo: {text}") }),
              }
          })
          .collect()
  }
  RS
  cargo run
```

```task
id: race
title: Race two futures
goal: |
  In `~/lab/race`, write `race(a, b)` and the future it returns, `Race`, in `src/lib.rs`. `Race` polls `a`, then `b`, and is ready with whichever is ready first: `Winner::First` with `a`'s output, or `Winner::Second` with `b`'s. If both are ready on the same poll, `a` wins.

  `race` must take any two futures, async blocks and async fns included, and use no `unsafe`. Give `Race` the fields it needs.

  `cargo run` prints:

  ```
  Second("b finished")
  First("a finished")
  First(1)
  ```
hints:
  - "Async blocks aren't `Unpin`, so `Race` can't poll `a` and `b` with `Pin::new`. Store them as `Pin<Box<A>>` and `Pin<Box<B>>`."
  - "`self.a.as_mut().poll(cx)` gives a `Poll<A::Output>`. If it's `Pending`, try `b`; return `Poll::Pending` only if both are."
folder: /home/learner/lab/race
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/race/Cargo.toml ]; then
    pkg /home/learner/lab/race
    cat > /home/learner/lab/race/src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// Which of the two futures was ready first, and its output.
  #[derive(Debug, PartialEq)]
  pub enum Winner<A, B> {
      First(A),
      Second(B),
  }

  /// A future that polls `a`, then `b`, and is ready with whichever is ready first.
  pub struct Race<A, B> {
      // the fields it needs
  }

  pub fn race<A: Future, B: Future>(a: A, b: B) -> Race<A, B> {
      todo!()
  }

  impl<A: Future, B: Future> Future for Race<A, B> {
      type Output = Winner<A::Output, B::Output>;

      fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/race/src/main.rs <<'RS'
  use race::race;
  use tokio::task::yield_now;

  // yields to the runtime `turns` times, then finishes
  async fn runner(name: &str, turns: u32) -> String {
      for _ in 0..turns {
          yield_now().await;
      }
      format!("{name} finished")
  }

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          println!("{:?}", race(runner("a", 3), runner("b", 1)).await);
          println!("{:?}", race(runner("a", 0), runner("b", 0)).await);
          println!("{:?}", race(async { 1 }, async { 2 }).await);
      });
  }
  RS
  fi
checks:
  - name: cargo run prints the three winners
    run: |
      cd /home/learner/lab/race || exit 1
      cargo build -q 2>/var/cache/sy-grade/race.err || { grep -m 1 -E '^error' /var/cache/sy-grade/race.err; exit 0; }
      timeout 20 ./target/debug/race 2>/var/cache/sy-grade/race.run || grep -m 1 panicked /var/cache/sy-grade/race.run
    expect: |
      Second("b finished")
      First("a finished")
      First(1)
    timeout: 300
  - name: Race polls a, then b, and takes any futures
    run: |
      # a test of the learner's library, polled by hand
      d=/var/cache/sy-grade/race
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/race/src /home/learner/lab/race/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/polls.rs <<'RS'
      use race::{Winner, race};
      use std::future::{pending, ready};
      use std::pin::{Pin, pin};
      use std::task::{Context, Poll, Waker};

      // pending the first time it's polled, ready the second
      struct YieldOnce(bool);

      impl Future for YieldOnce {
          type Output = ();

          fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
              if self.0 {
                  return Poll::Ready(());
              }
              self.0 = true;
              cx.waker().wake_by_ref();
              Poll::Pending
          }
      }

      #[test]
      fn a_wins_a_tie() {
          let mut cx = Context::from_waker(Waker::noop());
          let mut both = pin!(race(ready(1), ready("two")));
          assert_eq!(both.as_mut().poll(&mut cx), Poll::Ready(Winner::First(1)));
      }

      #[test]
      fn b_wins_when_a_is_pending() {
          let mut cx = Context::from_waker(Waker::noop());
          let mut b_wins = pin!(race(pending::<u8>(), ready("b")));
          assert_eq!(b_wins.as_mut().poll(&mut cx), Poll::Ready(Winner::Second("b")));
      }

      #[test]
      fn async_blocks_take_turns() {
          let mut cx = Context::from_waker(Waker::noop());
          let a = async {
              YieldOnce(false).await;
              YieldOnce(false).await;
              'a'
          };
          let b = async {
              YieldOnce(false).await;
              'b'
          };
          let mut blocks = pin!(race(a, b));
          assert_eq!(blocks.as_mut().poll(&mut cx), Poll::Pending, "the first poll");
          assert_eq!(blocks.as_mut().poll(&mut cx), Poll::Ready(Winner::Second('b')), "the second poll");
      }
      RS
      if timeout 100 cargo test -q --test polls >/dev/null 2>&1; then echo "a first, then b, any futures"; else echo "the test fails"; fi
    expect: "a first, then b, any futures"
    timeout: 300
  - name: lib.rs has no unsafe
    run: |
      grep -c unsafe /home/learner/lab/race/src/lib.rs
    expect: "0"
    timeout: 30
solution: |
  cd /home/learner/lab/race
  cat > src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// Which of the two futures was ready first, and its output.
  #[derive(Debug, PartialEq)]
  pub enum Winner<A, B> {
      First(A),
      Second(B),
  }

  /// A future that polls `a`, then `b`, and is ready with whichever is ready first.
  pub struct Race<A, B> {
      a: Pin<Box<A>>,
      b: Pin<Box<B>>,
  }

  pub fn race<A: Future, B: Future>(a: A, b: B) -> Race<A, B> {
      Race { a: Box::pin(a), b: Box::pin(b) }
  }

  impl<A: Future, B: Future> Future for Race<A, B> {
      type Output = Winner<A::Output, B::Output>;

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
          if let Poll::Ready(output) = self.a.as_mut().poll(cx) {
              return Poll::Ready(Winner::First(output));
          }
          if let Poll::Ready(output) = self.b.as_mut().poll(cx) {
              return Poll::Ready(Winner::Second(output));
          }
          Poll::Pending
      }
  }
  RS
  cargo run
```

```task
id: stay-put
title: A type that stays put
goal: |
  `~/lab/tracker` has `Tracker`, which notes its address on its first `check` and panics if it's checked anywhere else. Its `check` takes `Pin<&Self>`, but `Tracker` is `Unpin`, so a pinned tracker can still be moved out with `std::mem::replace` and checked somewhere else.

  Change `Tracker` in `src/lib.rs` so that once it's pinned, safe code can't move it: `mem::replace` through its `Pin` must not compile. `check` must still work, and no `unsafe`. `cargo run` prints `checked twice, in the same place`.
hints:
  - "A field of type `std::marker::PhantomPinned` makes the struct `!Unpin`."
  - "`impl !Unpin for Tracker {}` is a nightly-only feature; the field is the stable way."
folder: /home/learner/lab/tracker
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tracker/Cargo.toml ]; then
    pkg /home/learner/lab/tracker
    cat > /home/learner/lab/tracker/src/lib.rs <<'RS'
  use std::cell::Cell;
  use std::pin::Pin;

  /// Notes its address on its first check, and panics if it's ever checked somewhere else.
  pub struct Tracker {
      first: Cell<Option<usize>>,
  }

  impl Tracker {
      pub fn new() -> Tracker {
          Tracker { first: Cell::new(None) }
      }

      pub fn check(self: Pin<&Self>) {
          let current = &*self as *const Self as usize;
          match self.first.get() {
              None => self.first.set(Some(current)),
              Some(first) => assert!(first == current, "moved: checked at two addresses"),
          }
      }
  }
  RS
    cat > /home/learner/lab/tracker/src/main.rs <<'RS'
  use std::pin::pin;
  use tracker::Tracker;

  fn main() {
      let tracker = pin!(Tracker::new());
      tracker.as_ref().check();
      tracker.as_ref().check();
      println!("checked twice, in the same place");
  }
  RS
  fi
checks:
  - name: cargo run checks twice
    run: |
      cd /home/learner/lab/tracker || exit 1
      cargo build -q 2>/var/cache/sy-grade/tracker.err || { grep -m 1 -E '^error' /var/cache/sy-grade/tracker.err; exit 0; }
      timeout 20 ./target/debug/tracker 2>/var/cache/sy-grade/tracker.run || grep -m 1 panicked /var/cache/sy-grade/tracker.run
    expect: "checked twice, in the same place"
    timeout: 300
  - name: A pinned Tracker can't be moved out
    run: |
      # a program that moves a pinned tracker out with mem::replace must not compile
      d=/var/cache/sy-grade/tracker
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/tracker/src /home/learner/lab/tracker/Cargo.toml $d/ && cd $d || exit 1
      cat > src/main.rs <<'RS'
      use std::pin::pin;
      use tracker::Tracker;

      fn main() {
          let mut tracker = pin!(Tracker::new());
          tracker.as_ref().check();
          let old = std::mem::replace(&mut *tracker, Tracker::new());
          drop(old);
      }
      RS
      if cargo build -q 2>err.txt; then echo "it compiled: the tracker can be moved out"
      elif grep -q 'cannot borrow data in dereference of `Pin<&mut' err.txt; then echo "refused: no &mut through the Pin"
      else grep -m 1 '^error' err.txt; fi
    expect: "refused: no &mut through the Pin"
    timeout: 300
  - name: lib.rs has no unsafe
    run: |
      grep -c unsafe /home/learner/lab/tracker/src/lib.rs
    expect: "0"
    timeout: 30
solution: |
  cd /home/learner/lab/tracker
  cat > src/lib.rs <<'RS'
  use std::cell::Cell;
  use std::marker::PhantomPinned;
  use std::pin::Pin;

  /// Notes its address on its first check, and panics if it's ever checked somewhere else.
  pub struct Tracker {
      first: Cell<Option<usize>>,
      _pin: PhantomPinned,
  }

  impl Tracker {
      pub fn new() -> Tracker {
          Tracker { first: Cell::new(None), _pin: PhantomPinned }
      }

      pub fn check(self: Pin<&Self>) {
          let current = &*self as *const Self as usize;
          match self.first.get() {
              None => self.first.set(Some(current)),
              Some(first) => assert!(first == current, "moved: checked at two addresses"),
          }
      }
  }
  RS
  cargo run
```
