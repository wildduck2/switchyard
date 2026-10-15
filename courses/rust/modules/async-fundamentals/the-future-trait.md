---
id: the-future-trait
title: "The Future trait"
summary: "Under every `.await` is one method, `poll`. This lesson implements `Future` by hand: a future that's ready at once, an async function polled step by step with no runtime, a future that wakes its task and one that forgets to, and a timer woken from another thread. Then it looks at what rustc makes of an `async fn`: a state machine, whose size is whatever lives across its awaits, written out by hand as an enum."
minutes: 50
objectives:
  - "Read the `Future` trait: `Output`, `poll`, `Poll::Ready` and `Poll::Pending`"
  - "Implement `Future` for a type of your own, and poll a future by hand with a `Context` and a no-op `Waker`"
  - "Explain why a future that returns `Pending` must arrange a wake, and show what happens when it doesn't"
  - "Write a future that is woken from another thread through a stored `Waker`"
  - "See an `async fn` as the state machine rustc generates, explain its size, and write one by hand"
sources:
  - title: "The Rust Programming Language, 17.5 A Closer Look at the Traits for Async"
    url: https://doc.rust-lang.org/book/ch17-05-traits-for-async.html
  - title: "std, Trait std::future::Future"
    url: https://doc.rust-lang.org/std/future/trait.Future.html
  - title: "std, Struct std::task::Waker"
    url: https://doc.rust-lang.org/std/task/struct.Waker.html
  - title: "The Rust Reference, Await expressions"
    url: https://doc.rust-lang.org/reference/expressions/await-expr.html
  - title: "Asynchronous Programming in Rust, Task Wakeups with Waker"
    url: https://rust-lang.github.io/async-book/02_execution/03_wakeups.html
resources:
  - title: "std, Function std::future::poll_fn"
    url: https://doc.rust-lang.org/std/future/fn.poll_fn.html
    kind: reference
    note: "A future from a closure that's called on every poll."
  - title: "Asynchronous Programming in Rust, The Future Trait"
    url: https://rust-lang.github.io/async-book/02_execution/02_future.html
    kind: article
    note: "The trait built up from a simpler one, with a join and an and-then written by hand."
  - title: "std, Struct std::task::Context"
    url: https://doc.rust-lang.org/std/task/struct.Context.html
    kind: reference
    note: "What `poll` is given: for now, only the waker."
---

## The trait

"A future is a value that might not have finished computing yet." The trait has one method:

```rust
pub trait Future {
    type Output;

    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output>;
}

pub enum Poll<T> {
    Ready(T),
    Pending,
}
```

- `Output` is what the future gives when it's done, like `Iterator`'s `Item`.
- `poll` tries to finish the work. It returns `Poll::Ready(value)` if it has, or `Poll::Pending`: "The Pending variant indicates that the future still has work to do, so the caller will need to check again later."
- `self: Pin<&mut Self>` is a pinned reference to the future. The pinning lesson explains it; the futures in this lesson are all `Unpin`, and for those it works like `&mut self`.
- `cx: &mut Context<'_>`: "Currently, Context only serves to provide access to a &Waker which can be used to wake the current task."

`Future` is in the 2024 prelude, so it needs no `use`; `Pin`, `Context` and `Poll` do. This lesson's package needs tokio only, for its runtime:

```console runnable
$ cargo new handmade
    Creating binary (application) `handmade` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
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
     Locking 2 packages to highest Rust 1.99.0 compatible versions
```

## A future that's ready at once

`Answer` is ready the first time it's polled:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::task::{Context, Poll};

struct Answer;

impl Future for Answer {
    type Output = u32;

    fn poll(self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<u32> {
        println!("Answer polled");
        Poll::Ready(42)
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let answer = runtime.block_on(async {
        let future = Answer;
        println!("made the future");
        future.await
    });
    println!("the answer is {answer}");
}
$ cargo run -q
made the future
Answer polled
the answer is 42
```

- `impl Future for Answer` with `type Output = u32` makes `Answer` a future of a `u32`, so `future.await` gave `42`.
- `made the future` came before `Answer polled`: making the future ran nothing. "Futures alone are inert; they must be actively polled for the underlying computation to make progress".
- `.await` called `poll`. It returned `Poll::Ready(42)` the first time, so it was called once.
- `_cx` isn't used: a future that's always ready never needs its waker.

## Polling by hand

`.await` is only allowed in async code, but `poll` is an ordinary method, and any code can call it with a `Context`. `Waker::noop()` gives a waker that does nothing, "mostly useful for writing tests that need a Context to poll some futures". Here the program polls an async function itself, with no runtime:

```console runnable
$ cat src/main.rs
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

async fn three_steps() -> &'static str {
    println!("  step 1");
    YieldOnce(false).await;
    println!("  step 2");
    YieldOnce(false).await;
    println!("  step 3");
    "done"
}

fn main() {
    let mut cx = Context::from_waker(Waker::noop());
    let mut future = pin!(three_steps());
    for i in 1..=4 {
        let poll = future.as_mut().poll(&mut cx);
        println!("poll {i}: {poll:?}");
    }
}
$ cargo run -q
  step 1
poll 1: Pending
  step 2
poll 2: Pending
  step 3
poll 3: Ready("done")

thread 'main' (96399) panicked at src/main.rs:20:40:
`async fn` resumed after completion
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `YieldOnce` returns `Pending` the first time it's polled and `Ready(())` the second. Before returning `Pending`, it calls `wake_by_ref`, which "Wakes up the task associated with this Waker without consuming the Waker.", here a waker that does nothing.
- `pin!(three_steps())` pins the async function's future in place, so `future.as_mut().poll(&mut cx)` can poll it again and again.
- Poll 1 ran `three_steps` up to its first `.await`: `step 1`, then `YieldOnce` returned `Pending`, so the whole future returned `Pending`. "If the call to poll returns Poll::Pending, then the future returns Poll::Pending, suspending its state".
- Poll 2 picked up where it stopped: the first `YieldOnce`, now ready, then `step 2`, then the second `YieldOnce`'s `Pending`. Poll 3 ran the rest and gave `Ready("done")`.
- Poll 4 panicked: `` `async fn` resumed after completion ``. A finished future must not be polled again: "Many futures will panic if polled again after becoming ready." The thread name is followed by its id, here `96399`.

## Pending means someone must wake

A runtime doesn't poll a pending future again and again in a loop: it waits until the future's waker is woken. "A Waker is a handle for waking up a task by notifying its executor that it is ready to be run." `Countdown` wakes its own task each time it returns `Pending`:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::task::{Context, Poll};

// pending `left` times, then ready with the number of times it was polled
struct Countdown {
    left: u32,
    polls: u32,
}

impl Future for Countdown {
    type Output = u32;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<u32> {
        self.polls += 1;
        println!("poll {}", self.polls);
        if self.left == 0 {
            return Poll::Ready(self.polls);
        }
        self.left -= 1;
        cx.waker().wake_by_ref();
        Poll::Pending
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let polls = runtime.block_on(Countdown { left: 2, polls: 0 });
    println!("ready after {polls} polls");
}
$ cargo run -q
poll 1
poll 2
poll 3
ready after 3 polls
```

- With `left: 2`, `Countdown` returned `Pending` twice and `Ready(3)` on the third poll.
- Each `cx.waker().wake_by_ref()` told tokio the task was ready to run again, so tokio polled it again at once.

The same future, without the `wake_by_ref`:

```console runnable
$ grep -c wake src/main.rs
0
$ timeout 3 cargo run -q; echo "exit status: $?"
warning: unused variable: `cx`
  --> src/main.rs:13:39
   |
13 |     fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<u32> {
   |                                       ^^ help: if this is intentional, prefix it with an underscore: `_cx`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

poll 1
exit status: 124
```

- The compiler warns that `cx` is now unused, a good hint: a future that returns `Pending` without touching its waker is usually a bug.
- It was polled once, returned `Pending`, and was never polled again: nothing woke it. `timeout` killed it after 3 seconds, exit status 124.
- `Poll::Pending`'s docs: "When a function returns Pending, the function must also ensure that the current task is scheduled to be awoken when progress can be made."

Waking at once, as `Countdown` does, is the simplest arrangement. A real future wakes when there's a reason to poll it again: data on a socket, a timer gone off.

## A timer woken from another thread

"When a future is not ready yet, poll returns Poll::Pending and stores a clone of the Waker copied from the current Context." Then whatever it's waiting for wakes it. `Delay` waits on a thread of its own, as the Async Book's timer does:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Waker};
use std::thread;
use std::time::{Duration, Instant};

// what the timer thread and the future share
struct Shared {
    done: bool,
    waker: Option<Waker>,
}

// ready `duration` after it's first polled
struct Delay {
    duration: Duration,
    shared: Arc<Mutex<Shared>>,
    started: bool,
}

impl Delay {
    fn new(duration: Duration) -> Delay {
        let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
        Delay { duration, shared, started: false }
    }
}

impl Future for Delay {
    type Output = ();

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        println!("Delay polled");
        let mut shared = self.shared.lock().unwrap();
        if shared.done {
            return Poll::Ready(());
        }
        // keep the waker of the latest poll, for the thread to wake
        shared.waker = Some(cx.waker().clone());
        drop(shared);
        if !self.started {
            self.started = true;
            let shared = self.shared.clone();
            let duration = self.duration;
            thread::spawn(move || {
                thread::sleep(duration);
                let mut shared = shared.lock().unwrap();
                shared.done = true;
                if let Some(waker) = shared.waker.take() {
                    println!("timer thread: waking the task");
                    waker.wake();
                }
            });
        }
        Poll::Pending
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        Delay::new(Duration::from_millis(200)).await;
        // rounded to the nearest 100ms
        println!("waited about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    });
}
$ cargo run -q
Delay polled
timer thread: waking the task
Delay polled
waited about 200ms
```

- On the first poll, `Delay` stored a clone of the waker in `Shared`, started a thread that sleeps for `duration`, and returned `Pending`. The thread starts on the first poll, not in `new`, so `Delay` is lazy like any future.
- The task slept: tokio didn't poll it again until the thread, 200ms later, set `done` and called `waker.wake()`. Then it was polled a second time, saw `done`, and returned `Ready(())`.
- The thread isn't tokio's: "a waker may be invoked from any thread, including ones not in any way managed by the executor".
- Each poll stores the waker again, since the task may have moved: "Note that on multiple calls to poll, only the Waker from the Context passed to the most recent call should be scheduled to receive a wakeup."
- `poll` itself never sleeps. "An implementation of poll should strive to return quickly, and should not block." Calling `thread::sleep` inside `poll` would hold up the runtime's thread and every task waiting for it.

```diagram poll-and-wake
The runtime polls the task, the future stores the waker and returns Pending, and the timer thread wakes it.
```

The diagram is the `Delay` program: one poll that returns `Pending` and leaves the waker with the timer thread, the wake 200ms later, and the poll that returns `Ready`.

## poll_fn

`std::future::poll_fn` "Creates a future that wraps a function returning Poll.", handy when a future is a few lines of `poll` with no type of its own:

```console runnable
$ cat src/main.rs
use std::future;
use std::task::Poll;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let mut polls = 0;
        let answer = future::poll_fn(|cx| {
            polls += 1;
            if polls < 3 {
                cx.waker().wake_by_ref();
                Poll::Pending
            } else {
                Poll::Ready(polls * 10)
            }
        })
        .await;
        println!("{answer}, after {polls} polls");
    });
}
$ cargo run -q
30, after 3 polls
```

- The closure is called on each poll with the `Context`. It returned `Pending` twice, waking each time, and `Ready(30)` on the third poll.
- The closure borrows `polls` mutably, and `println!` could read it again once the future was done.

## An async fn is a state machine

An `async fn` is turned into a type that implements `Future`: "async transforms a block of code into a state machine that implements a trait called Future." The Book: "This is an invisible state machine, as if you'd written an enum like this to save the current state at each await point". Its variables that live across an `.await` are stored in the future, and its size shows it:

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

async fn nothing() {}

async fn small() -> usize {
    let len = {
        let buffer = [0u8; 1024];
        buffer.len()
    };
    YieldOnce(false).await;
    len
}

async fn large() -> usize {
    let buffer = [0u8; 1024];
    YieldOnce(false).await;
    buffer.len()
}

async fn both() -> usize {
    large().await + large().await
}

fn main() {
    println!("nothing: {} bytes", size_of_val(&nothing()));
    println!("small:   {} bytes", size_of_val(&small()));
    println!("large:   {} bytes", size_of_val(&large()));
    println!("both:    {} bytes", size_of_val(&both()));
}
$ cargo run -q
nothing: 1 bytes
small:   16 bytes
large:   1026 bytes
both:    1048 bytes
```

- `nothing`, with no `.await`, is 1 byte: the state alone, not started or finished.
- `small` makes a 1KB array, but only keeps `len`, a `usize`, across the `.await`. The array is gone before the future can stop, so it needn't be stored: 16 bytes.
- `large` uses the array after the `.await`, so it must be kept while the future waits: 1026 bytes.
- `both` awaits two `large` futures, one after the other: 1048 bytes, not twice 1026. Only one `large` future is alive at a time, and the states share their space, as an enum's variants do. The other 22 bytes hold the first result, a `usize` kept across the second `.await`, and the state's own bookkeeping.
- The sizes come from `size_of_val` on futures never polled: they're the futures' own types, fixed at compile time.

A small `async fn`, and the same state machine written by hand:

```console runnable
$ cat src/main.rs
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

async fn greet(name: String) -> usize {
    println!("hello, {name}");
    YieldOnce(false).await;
    println!("goodbye, {name}");
    name.len()
}

// the same, as a state machine written by hand: one variant per place it can stop
enum Greet {
    Start { name: String },
    Waiting { name: String, step: YieldOnce },
    Done,
}

impl Future for Greet {
    type Output = usize;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<usize> {
        loop {
            match &mut *self {
                Greet::Start { name } => {
                    println!("hello, {name}");
                    let name = std::mem::take(name);
                    *self = Greet::Waiting { name, step: YieldOnce(false) };
                }
                Greet::Waiting { name, step } => match Pin::new(step).poll(cx) {
                    Poll::Pending => return Poll::Pending,
                    Poll::Ready(()) => {
                        println!("goodbye, {name}");
                        let len = name.len();
                        *self = Greet::Done;
                        return Poll::Ready(len);
                    }
                },
                Greet::Done => panic!("Greet polled after it was done"),
            }
        }
    }
}

// polls until ready, counting the polls; these futures are ready again as soon as they wake
fn run<F: Future>(future: F) -> F::Output {
    let mut cx = Context::from_waker(Waker::noop());
    let mut future = pin!(future);
    let mut polls = 0;
    loop {
        polls += 1;
        if let Poll::Ready(output) = future.as_mut().poll(&mut cx) {
            println!("(ready after {polls} polls)");
            return output;
        }
    }
}

fn main() {
    println!("async fn: {}", run(greet(String::from("Ferris"))));
    println!("by hand:  {}", run(Greet::Start { name: String::from("Ferris") }));
}
$ cargo run -q
hello, Ferris
goodbye, Ferris
(ready after 2 polls)
async fn: 6
hello, Ferris
goodbye, Ferris
(ready after 2 polls)
by hand:  6
```

- `Greet` has a variant for each place the future can be: `Start`, before the first poll, holding the argument; `Waiting`, stopped at the `.await`, holding `name` and the `YieldOnce` it's waiting on; `Done`.
- `poll` loops over the states. `Start` prints and moves to `Waiting`, with `std::mem::take` to move `name` out of the old variant. `Waiting` polls the inner `YieldOnce`, and returns `Pending` if it's pending: the `.await`.
- Both printed the same lines, took 2 polls, and gave `6`.
- `Done` panics if polled again, as the async fn's future did.

```diagram async-state-machine
The async fn greet as an enum: a variant for each place it can stop, and the poll that moves between them.
```

rustc writes this for every `async fn` and async block, with the borrow checking done for you: "the compiler makes sure that state machine follows all of Rust's normal rules around safety, including borrowing and ownership."

## Check yourself

```quiz
id: poll-pending-meaning
question: "What does `poll` returning `Poll::Pending` tell the caller?"
options:
  - text: "The future isn't done, and will see that its task is woken when polling again could get further"
    correct: true
  - text: "The future failed"
    why: "Failure would be in the output, such as `Ready(Err(...))`. `Pending` means not done yet."
  - text: "The caller should poll it again straight away, in a loop"
    why: "A runtime waits for the wake. The future that didn't wake was never polled again."
explain: "`Ready(value)` is the end; `Pending` is a promise to wake the task."
```

```quiz
id: three-steps-polls
question: "`three_steps` has two `.await`s on futures that are pending once each. How many polls did it take, and what happened on the next one?"
options:
  - text: "3 polls to `Ready(\"done\")`, and the 4th panicked: `` `async fn` resumed after completion ``"
    correct: true
  - text: "1 poll, since it's one async function"
    why: "Each `Pending` from inside stops the whole future; poll 1 got as far as `step 1`."
  - text: "3 polls, and the 4th gave `Ready(\"done\")` again"
    why: "A finished async fn's future panics if polled again."
explain: "Each poll runs the async fn from where it stopped to its next `Pending` or its end."
```

```quiz
id: no-wake-hang
question: "A future returns `Pending` without calling its waker or storing it anywhere. What does tokio do?"
options:
  - text: "Never polls it again: the task waits forever"
    correct: true
  - text: "Polls it again after a short while"
    why: "tokio polls a task again only when it's woken. It was polled once, and `timeout` had to kill it."
  - text: "Panics"
    why: "Nothing detects it: the program just hangs."
explain: "The compiler's unused-`cx` warning was the only sign."
```

```quiz
id: delay-thread
question: "Why does `Delay` sleep on a thread of its own instead of calling `thread::sleep` in `poll`?"
options:
  - text: "`poll` must return quickly: sleeping in it would hold up the runtime's thread and every task waiting for it"
    correct: true
  - text: "`thread::sleep` doesn't work inside a future"
    why: "It works, and that's the trouble: it blocks the whole thread for that long."
  - text: "A waker can only be called from a new thread"
    why: "A waker can be called from any thread, the runtime's included, as `Countdown` did."
explain: "\"An implementation of poll should strive to return quickly, and should not block.\""
```

```quiz
id: future-size
question: "`large` keeps a 1KB array across an `.await`; `small` drops it before. Why is `large`'s future 1026 bytes and `small`'s 16?"
options:
  - text: "What lives across an `.await` must be stored in the future, to be there when it's polled again"
    correct: true
  - text: "`small` is optimized away"
    why: "It's still a future, of 16 bytes: the `len` it keeps, and its state."
  - text: "Arrays in async functions go on the heap"
    why: "Nothing is boxed: the array is inside `large`'s future, which is why it's 1026 bytes."
explain: "An async fn's variables are kept in the state machine only while it's stopped at an `.await` that needs them."
```

```quiz
id: noop-waker
question: "What is `Waker::noop()` for?"
options:
  - text: "Polling a future by hand, in a test, when nothing needs to happen on a wake"
    correct: true
  - text: "Running futures in production without a runtime"
    why: "A no-op waker discards every wake. Real code needs an executor that acts on them, which the executor lesson builds."
  - text: "Making a future that never wakes"
    why: "It's a waker, not a future. The futures polled with it can call it; nothing happens."
explain: "With it, `Context::from_waker` gives a context for calling `poll` directly."
```

```command
id: run-or-kill
question: "Run the package quietly with Cargo, killed after 3 seconds if it hasn't finished, and then print `exit status: ` and its exit status."
accept: ['timeout 3 cargo run -q; echo "exit status: $?"']
pattern: '^timeout 3s? cargo run (-q|--quiet); echo "exit status: \$\?"$'
placeholder: timeout …
```

```command
id: add-tokio-rt
question: "Add tokio to the package with Cargo, with the features `rt-multi-thread` and `time`."
accept: ["cargo add tokio -F rt-multi-thread,time", "cargo add tokio --features rt-multi-thread,time"]
pattern: '^cargo add tokio (-F|--features) (rt-multi-thread,time|time,rt-multi-thread)$'
placeholder: cargo add tokio …
```

## Practice

```task
id: yields
title: Pending n times
goal: |
  In `~/lab/yields`, `src/lib.rs` has `yields(n)` and the type it returns, `Yields`, to finish. `Yields` is a future that returns `Pending` the first `n` times it's polled, waking its task each time, and then `Ready` with the number of times it was polled: `n + 1`. Give `Yields` the fields it needs.

  `cargo run` prints `ready after 4 polls` and exits.
hints:
  - "Two counts are enough: how many polls are left before it's ready, and how many there have been."
  - "Before returning `Poll::Pending`, call `cx.waker().wake_by_ref()`, or the runtime never polls it again."
folder: /home/learner/lab/yields
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/yields/Cargo.toml ]; then
    pkg /home/learner/lab/yields
    cat > /home/learner/lab/yields/src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// A future that's pending the first `n` times it's polled, waking its task each time, and then
  /// ready with the number of times it was polled.
  pub struct Yields {
      // the fields it needs
  }

  pub fn yields(n: u32) -> Yields {
      todo!()
  }

  impl Future for Yields {
      type Output = u32;

      fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<u32> {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/yields/src/main.rs <<'RS'
  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let polls = runtime.block_on(yields::yields(3));
      println!("ready after {polls} polls");
  }
  RS
  fi
checks:
  - name: The program prints the polls and exits
    run: |
      cd /home/learner/lab/yields || exit 1
      cargo build -q 2>/var/cache/sy-grade/yields.err || { grep -m 1 -E '^error' /var/cache/sy-grade/yields.err; exit 0; }
      timeout 10 ./target/debug/yields 2>/var/cache/sy-grade/yields.run
      echo "exit status: $?"
    expect: |
      ready after 4 polls
      exit status: 0
    timeout: 300
  - name: Pending n times, waking each time, then ready
    run: |
      # a test of the learner's library, polled by hand with a waker that counts its wakes
      d=/var/cache/sy-grade/yields
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/yields/src /home/learner/lab/yields/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/wakes.rs <<'RS'
      use std::pin::pin;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicUsize, Ordering};
      use std::task::{Context, Poll, Wake, Waker};

      struct Count(AtomicUsize);

      impl Wake for Count {
          fn wake(self: Arc<Self>) {
              self.0.fetch_add(1, Ordering::SeqCst);
          }
      }

      #[test]
      fn pending_n_times_waking_each_time() {
          for n in [0, 1, 5] {
              let count = Arc::new(Count(AtomicUsize::new(0)));
              let waker = Waker::from(count.clone());
              let mut cx = Context::from_waker(&waker);
              let mut future = pin!(yields::yields(n));
              for i in 1..=n {
                  assert_eq!(future.as_mut().poll(&mut cx), Poll::Pending, "poll {i} of yields({n})");
                  assert_eq!(count.0.load(Ordering::SeqCst), i as usize, "wakes after poll {i} of yields({n})");
              }
              assert_eq!(future.as_mut().poll(&mut cx), Poll::Ready(n + 1), "the last poll of yields({n})");
          }
      }
      RS
      if timeout 100 cargo test -q --test wakes >/dev/null 2>&1; then echo "pending n times, waking each time"; else echo "the test fails"; fi
    expect: "pending n times, waking each time"
    timeout: 300
solution: |
  cd /home/learner/lab/yields
  cat > src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// A future that's pending the first `n` times it's polled, waking its task each time, and then
  /// ready with the number of times it was polled.
  pub struct Yields {
      left: u32,
      polls: u32,
  }

  pub fn yields(n: u32) -> Yields {
      Yields { left: n, polls: 0 }
  }

  impl Future for Yields {
      type Output = u32;

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<u32> {
          self.polls += 1;
          if self.left == 0 {
              return Poll::Ready(self.polls);
          }
          self.left -= 1;
          cx.waker().wake_by_ref();
          Poll::Pending
      }
  }
  RS
  cargo run
```

```task
id: delay-future
title: A timer future
goal: |
  In `~/lab/delay`, write `Delay` in `src/lib.rs`: a future that's ready `duration` after it's first polled. It must not block the thread that polls it, and it must start timing on its first poll, not when it's made. Give `Delay` the fields it needs.

  `main` spawns ten delays of 300ms at once and waits for them all, so `cargo run` prints `all ten delays are done` and exits, and on stderr how long it took.
hints:
  - "On the first poll, store a clone of `cx.waker()` where a thread can reach it, start a thread that sleeps and then wakes it, and return `Poll::Pending`."
  - "`Arc<Mutex<...>>` around a `done` flag and an `Option<Waker>` lets the future and the thread share them."
folder: /home/learner/lab/delay
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/delay/Cargo.toml ]; then
    pkg /home/learner/lab/delay
    cat > /home/learner/lab/delay/src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};
  use std::time::Duration;

  /// A future that's ready `duration` after it's first polled, without blocking the thread that
  /// polls it.
  pub struct Delay {
      // the fields it needs
  }

  impl Delay {
      pub fn new(duration: Duration) -> Delay {
          todo!()
      }
  }

  impl Future for Delay {
      type Output = ();

      fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/delay/src/main.rs <<'RS'
  use delay::Delay;
  use std::time::{Duration, Instant};

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let start = Instant::now();
          // ten delays at once, each a task of its own
          let handles: Vec<_> = (0..10)
              .map(|_| tokio::spawn(Delay::new(Duration::from_millis(300))))
              .collect();
          for handle in handles {
              handle.await.unwrap();
          }
          println!("all ten delays are done");
          eprintln!("in {}ms", start.elapsed().as_millis());
      });
  }
  RS
  fi
checks:
  - name: The program waits for the ten delays and exits
    run: |
      cd /home/learner/lab/delay || exit 1
      cargo build -q 2>/var/cache/sy-grade/delay.err || { grep -m 1 -E '^error' /var/cache/sy-grade/delay.err; exit 0; }
      timeout 20 ./target/debug/delay 2>/var/cache/sy-grade/delay.run
      echo "exit status: $?"
    expect: |
      all ten delays are done
      exit status: 0
    timeout: 300
  - name: Delay starts on its first poll, doesn't block it, and wakes the task when it's done
    run: |
      # a test of the learner's library, polled by hand with a waker that counts its wakes
      d=/var/cache/sy-grade/delay
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/delay/src /home/learner/lab/delay/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/wake.rs <<'RS'
      use std::pin::pin;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicUsize, Ordering};
      use std::task::{Context, Poll, Wake, Waker};
      use std::thread;
      use std::time::{Duration, Instant};

      struct Count(AtomicUsize);

      impl Wake for Count {
          fn wake(self: Arc<Self>) {
              self.0.fetch_add(1, Ordering::SeqCst);
          }
      }

      #[test]
      fn starts_on_first_poll_and_wakes() {
          let count = Arc::new(Count(AtomicUsize::new(0)));
          let waker = Waker::from(count.clone());
          let mut cx = Context::from_waker(&waker);
          let mut delay = pin!(delay::Delay::new(Duration::from_millis(400)));
          // made, but not polled: the 400ms mustn't have started
          thread::sleep(Duration::from_millis(600));
          let first = Instant::now();
          assert_eq!(delay.as_mut().poll(&mut cx), Poll::Pending, "the first poll, 600ms after it was made");
          assert!(first.elapsed() < Duration::from_millis(200), "the first poll took {:?}", first.elapsed());
          while count.0.load(Ordering::SeqCst) == 0 {
              assert!(first.elapsed() < Duration::from_secs(5), "no wake after 5 seconds");
              thread::sleep(Duration::from_millis(10));
          }
          assert!(first.elapsed() >= Duration::from_millis(400), "woken after {:?}", first.elapsed());
          assert_eq!(delay.as_mut().poll(&mut cx), Poll::Ready(()), "the poll after the wake");
      }
      RS
      if timeout 100 cargo test -q --test wake >/dev/null 2>&1; then echo "lazy, quick to poll, and woken"; else echo "the test fails"; fi
    expect: "lazy, quick to poll, and woken"
    timeout: 300
solution: |
  cd /home/learner/lab/delay
  cat > src/lib.rs <<'RS'
  use std::pin::Pin;
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Poll, Waker};
  use std::thread;
  use std::time::Duration;

  struct Shared {
      done: bool,
      waker: Option<Waker>,
  }

  /// A future that's ready `duration` after it's first polled, without blocking the thread that
  /// polls it.
  pub struct Delay {
      duration: Duration,
      shared: Arc<Mutex<Shared>>,
      started: bool,
  }

  impl Delay {
      pub fn new(duration: Duration) -> Delay {
          let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
          Delay { duration, shared, started: false }
      }
  }

  impl Future for Delay {
      type Output = ();

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          let mut shared = self.shared.lock().unwrap();
          if shared.done {
              return Poll::Ready(());
          }
          shared.waker = Some(cx.waker().clone());
          drop(shared);
          if !self.started {
              self.started = true;
              let shared = self.shared.clone();
              let duration = self.duration;
              thread::spawn(move || {
                  thread::sleep(duration);
                  let mut shared = shared.lock().unwrap();
                  shared.done = true;
                  if let Some(waker) = shared.waker.take() {
                      waker.wake();
                  }
              });
          }
          Poll::Pending
      }
  }
  RS
  cargo run
```

```task
id: brew-by-hand
title: An async fn, by hand
goal: |
  `~/lab/brew` has an `async fn brew` in `src/lib.rs`, which awaits two `YieldOnce`s, futures that are pending once each. In `src/by_hand.rs`, write the same thing as a state machine by hand: an enum `Brew`, with a variant for each place it can be, `brew_by_hand(tea)` to make one, and `impl Future for Brew`. No `async` or `.await` in `by_hand.rs`, and no calling `brew`. Don't change `lib.rs` or `yield_once.rs`.

  `main` makes each future, then polls it to the end, counting the polls. `cargo run` prints the same for both:

  ```
  (made the future)
  boiling water for green tea
  steeping the green tea
  (ready after 3 polls)
  async fn: a cup of green tea
  (made the future)
  boiling water for green tea
  steeping the green tea
  (ready after 3 polls)
  by hand:  a cup of green tea
  ```
hints:
  - "Four variants: before the first poll, waiting on the first `YieldOnce`, waiting on the second, and done. The waiting ones hold `tea` and the `YieldOnce`."
  - "`YieldOnce` is `Unpin`: `Pin::new(step).poll(cx)` polls it through a `&mut`. `std::mem::take(tea)` moves the `String` out of the old variant."
folder: /home/learner/lab/brew
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/brew/Cargo.toml ]; then
    pkg /home/learner/lab/brew
    cat > /home/learner/lab/brew/src/yield_once.rs <<'RS'
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// Pending the first time it's polled, waking its task, and ready the second.
  pub struct YieldOnce {
      polled: bool,
  }

  impl YieldOnce {
      pub fn new() -> YieldOnce {
          YieldOnce { polled: false }
      }
  }

  impl Future for YieldOnce {
      type Output = ();

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          if self.polled {
              return Poll::Ready(());
          }
          self.polled = true;
          cx.waker().wake_by_ref();
          Poll::Pending
      }
  }
  RS
    cat > /home/learner/lab/brew/src/lib.rs <<'RS'
  pub mod by_hand;
  mod yield_once;

  pub use yield_once::YieldOnce;

  pub async fn brew(tea: String) -> String {
      println!("boiling water for {tea}");
      YieldOnce::new().await;
      println!("steeping the {tea}");
      YieldOnce::new().await;
      format!("a cup of {tea}")
  }
  RS
    cat > /home/learner/lab/brew/src/by_hand.rs <<'RS'
  use crate::YieldOnce;
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// `brew`, as a state machine written by hand
  pub enum Brew {
      // a variant for each place it can be
  }

  pub fn brew_by_hand(tea: String) -> Brew {
      todo!()
  }

  impl Future for Brew {
      type Output = String;

      fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<String> {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/brew/src/main.rs <<'RS'
  use std::pin::pin;
  use std::task::{Context, Poll, Waker};

  // polls until ready, counting the polls; these futures are ready again as soon as they wake
  fn run<F: Future>(future: F) -> F::Output {
      let mut cx = Context::from_waker(Waker::noop());
      let mut future = pin!(future);
      let mut polls = 0;
      loop {
          polls += 1;
          if let Poll::Ready(output) = future.as_mut().poll(&mut cx) {
              println!("(ready after {polls} polls)");
              return output;
          }
      }
  }

  fn main() {
      let future = brew::brew(String::from("green tea"));
      println!("(made the future)");
      println!("async fn: {}", run(future));
      let future = brew::by_hand::brew_by_hand(String::from("green tea"));
      println!("(made the future)");
      println!("by hand:  {}", run(future));
  }
  RS
  fi
checks:
  - name: cargo run prints the same for both
    run: |
      cd /home/learner/lab/brew || exit 1
      cargo run -q 2>/var/cache/sy-grade/brew.err || grep -m 1 -E '^error|panicked' /var/cache/sy-grade/brew.err
    expect: |
      (made the future)
      boiling water for green tea
      steeping the green tea
      (ready after 3 polls)
      async fn: a cup of green tea
      (made the future)
      boiling water for green tea
      steeping the green tea
      (ready after 3 polls)
      by hand:  a cup of green tea
    timeout: 300
  - name: by_hand.rs has no async or .await, and doesn't call brew
    run: |
      grep -c -E '\basync\b|\.await|(^|[^_])brew\(' /home/learner/lab/brew/src/by_hand.rs
    expect: "0"
    timeout: 30
  - name: lib.rs and yield_once.rs are as they were
    run: |
      cd /home/learner/lab/brew/src || exit 1
      grep -c -F -e 'YieldOnce::new().await;' -e 'format!("a cup of {tea}")' lib.rs
      grep -c -F -e 'self.polled = true;' -e 'cx.waker().wake_by_ref();' yield_once.rs
    expect: |
      3
      2
    timeout: 30
solution: |
  cd /home/learner/lab/brew
  cat > src/by_hand.rs <<'RS'
  use crate::YieldOnce;
  use std::pin::Pin;
  use std::task::{Context, Poll};

  /// `brew`, as a state machine written by hand
  pub enum Brew {
      Start { tea: String },
      Boiling { tea: String, step: YieldOnce },
      Steeping { tea: String, step: YieldOnce },
      Done,
  }

  pub fn brew_by_hand(tea: String) -> Brew {
      Brew::Start { tea }
  }

  impl Future for Brew {
      type Output = String;

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<String> {
          loop {
              match &mut *self {
                  Brew::Start { tea } => {
                      println!("boiling water for {tea}");
                      let tea = std::mem::take(tea);
                      *self = Brew::Boiling { tea, step: YieldOnce::new() };
                  }
                  Brew::Boiling { tea, step } => {
                      if Pin::new(step).poll(cx).is_pending() {
                          return Poll::Pending;
                      }
                      println!("steeping the {tea}");
                      let tea = std::mem::take(tea);
                      *self = Brew::Steeping { tea, step: YieldOnce::new() };
                  }
                  Brew::Steeping { tea, step } => {
                      if Pin::new(step).poll(cx).is_pending() {
                          return Poll::Pending;
                      }
                      let cup = format!("a cup of {tea}");
                      *self = Brew::Done;
                      return Poll::Ready(cup);
                  }
                  Brew::Done => panic!("Brew polled after it was done"),
              }
          }
      }
  }
  RS
  cargo run
```
