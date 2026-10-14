---
id: concurrency-with-async
title: "Concurrency with async"
summary: "Awaiting futures one after the other runs them one after the other. This lesson runs them at the same time instead: two with `join!`, any number with `join_all`, and the first to finish with `select`, which it uses to build a timeout. It spawns tasks with `tokio::spawn`, reads the error for a task that borrows, sends messages between futures over a channel, finds why a receiver can wait forever, and ends with a thread and an async block working together."
minutes: 45
objectives:
  - "Explain why futures awaited one after another run in sequence, and run them concurrently with `join!`"
  - "Await any number of futures with `join_all`, and say what order its results are in"
  - "Race two futures with `select`, say what happens to the slower one, and build a timeout from it"
  - "Spawn tasks with `tokio::spawn`, await their `JoinHandle`s, and fix the error for a task that borrows"
  - "Send messages between futures with an async channel, and close it by dropping every sender"
  - "Choose between threads and tasks, and combine them"
sources:
  - title: "The Rust Programming Language, 17.2 Applying Concurrency with Async"
    url: https://doc.rust-lang.org/book/ch17-02-concurrency-with-async.html
  - title: "The Rust Programming Language, 17.3 Working With Any Number of Futures"
    url: https://doc.rust-lang.org/book/ch17-03-more-futures.html
  - title: "The Rust Programming Language, 17.6 Putting It All Together: Futures, Tasks, and Threads"
    url: https://doc.rust-lang.org/book/ch17-06-futures-tasks-threads.html
  - title: "futures, Macro futures::join"
    url: https://docs.rs/futures/latest/futures/macro.join.html
  - title: "futures, Function futures::future::select"
    url: https://docs.rs/futures/latest/futures/future/fn.select.html
  - title: "tokio, Function tokio::task::spawn"
    url: https://docs.rs/tokio/latest/tokio/task/fn.spawn.html
resources:
  - title: "futures, Function futures::future::join_all"
    url: https://docs.rs/futures/latest/futures/future/fn.join_all.html
    kind: reference
    note: "Results in the order the futures were given, and `FuturesOrdered` and `FuturesUnordered` for more control."
  - title: "tokio, Module tokio::sync::mpsc"
    url: https://docs.rs/tokio/latest/tokio/sync/mpsc/index.html
    kind: reference
    note: "Bounded and unbounded channels, and sending between sync and async code."
  - title: "Asynchronous Programming in Rust, Composing futures concurrently"
    url: https://rust-lang.github.io/async-book/part-guide/concurrency-primitives.html
    kind: article
    note: "The Async Book on join, select and race, and how they differ from spawning tasks."
---

## Two dependencies

This lesson uses the futures crate as well as tokio: "The futures crate is an official home for Rust experimentation for async code". It has `join!`, `join_all` and `select`. Tokio needs its `sync` feature for channels:

```console runnable
$ cargo new together
    Creating binary (application) `together` package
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
$ cargo add tokio -F rt-multi-thread,time,sync
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + rt
             + rt-multi-thread
             + sync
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
             - taskdump
             - test-util
             - tokio-macros
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding tokio v1.53.3
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "time", "sync"] }
```

- `cargo add futures` added futures 0.3.34 with its default features, the `+` ones. `async-await` is the one with the `join!` and `select!` macros.
- `-F rt-multi-thread,time,sync` turned on the runtime, the timers, and `sync`, for `tokio::sync::mpsc`. `rt` is on too, since `rt-multi-thread` needs it.

## Awaited in turn

"Within a given async block, the order in which await keywords appear in the code is also the order in which they're executed when the program runs." Two futures awaited one after the other run one after the other:

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        let a = async {
            for i in 1..=3 {
                println!("a{i}");
                sleep(Duration::from_millis(100)).await;
            }
        };
        let b = async {
            for i in 1..=3 {
                println!("b{i}");
                sleep(Duration::from_millis(100)).await;
            }
        };
        a.await;
        b.await;
        // rounded to the nearest 100ms
        println!("took about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    });
}
$ cargo run -q
a1
a2
a3
b1
b2
b3
took about 600ms
```

- `a` and `b` are async blocks, each printing three lines with a 100ms `sleep` after each.
- `a.await` ran `a` to the end, 300ms, and only then did `b.await` start `b`. All of `a`'s lines came first.
- The total, about 600ms, is the sum of the two. There's no concurrency yet: `b` didn't run while `a` slept.

## join!

`join!` "Polls multiple futures simultaneously, returning a tuple of all results once complete." The same two blocks, joined:

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        let a = async {
            for i in 1..=3 {
                println!("a{i}");
                sleep(Duration::from_millis(100)).await;
            }
        };
        let b = async {
            for i in 1..=3 {
                println!("b{i}");
                sleep(Duration::from_millis(100)).await;
            }
        };
        futures::join!(a, b);
        // rounded to the nearest 100ms
        println!("took about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    });
}
$ cargo run -q
a1
b1
a2
b2
a3
b3
took about 300ms
```

- `futures::join!(a, b)` replaced the two `await`s. It's a future of its own, awaited for us, that polls `a` and `b`.
- The lines interleaved: while `a` slept, `b` ran. "While join!(a, b) is similar to (a.await, b.await), join! polls both futures concurrently".
- It took about 300ms, the longer of the two, not the sum.
- Everything ran in one task, on one thread: no thread was spawned. The concurrency is in how `join!` polls its two futures.
- Each time `join!` is polled, it polls `a`, then `b`, so when both can go on, `a`'s line comes first. The Book calls its `trpl::join` "fair, meaning it checks each future equally often".

`join!` takes a fixed number of futures, written out. Its output here is `((), ())`, one value per future, which this program ignores.

## Any number: join_all

`join_all` takes any number of futures of the same type, in a `Vec` or any iterator, and "Creates a future which represents a collection of the outputs of the futures given":

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use futures::future::join_all;
use tokio::time::sleep;

// pretend to download a file: the longer the name, the longer it takes
async fn download(name: &str) -> String {
    sleep(Duration::from_millis(50 * name.len() as u64)).await;
    format!("{name}: {} bytes", name.len() * 100)
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let names = ["a.txt", "notes.md", "img.png", "big-archive.tar"];
        let start = Instant::now();
        let futures: Vec<_> = names.iter().map(|name| download(name)).collect();
        let results = join_all(futures).await;
        for line in &results {
            println!("{line}");
        }
        println!("took about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    });
}
$ cargo run -q
a.txt: 500 bytes
notes.md: 800 bytes
img.png: 700 bytes
big-archive.tar: 1500 bytes
took about 800ms
```

- `names.iter().map(|name| download(name))` made four futures, and `collect` put them in a `Vec`. Making them ran nothing: futures are lazy.
- `join_all(futures).await` ran all four at once. The whole took about 800ms, the time of the slowest, `big-archive.tar`, 15 characters at 50ms each.
- The results are in the names' order, although `a.txt` finished first and `big-archive.tar` last: `join_all` collects "the results into a destination Vec<T> in the same order as they were provided."
- Each `download(name)` future has the same type, since they all come from the same `async fn`. Two different async blocks have two different types, so they can't go in one `Vec` without boxing them, which the Future trait lesson shows.

## The first to finish: select

`select` "Waits for either one of two differently-typed futures to complete." It returns as soon as one does:

```console runnable
$ cat src/main.rs
use std::pin::pin;
use std::time::Duration;
use futures::future::{select, Either};
use tokio::time::sleep;

async fn wait_then(name: &str, ms: u64) -> String {
    sleep(Duration::from_millis(ms)).await;
    println!("{name} finished");
    name.to_string()
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let fast = pin!(wait_then("fast", 100));
        let slow = pin!(wait_then("slow", 300));
        match select(fast, slow).await {
            Either::Left((winner, _slow)) => println!("left won: {winner}"),
            Either::Right((winner, _fast)) => println!("right won: {winner}"),
        }
        // wait long enough for slow to have finished, had it still been running
        sleep(Duration::from_millis(400)).await;
        println!("done");
    });
}
$ cargo run -q
fast finished
left won: fast
done
```

- `fast` finished first, so `select(fast, slow)` returned `Either::Left`, for its first argument, with `fast`'s output. `Either` is "one or the other", with no success or failure meant by `Left` and `Right`.
- With the winner's output, `select` also returns the other future, unfinished: "The returned future will finish with both the value resolved and a future representing the completion of the other work."
- The program called it `_slow` and didn't await it, so it was dropped at the end of the `match` arm. `slow finished` was never printed, though the program waited 400ms more: a dropped future stops where it is. The cancellation lesson builds on this.
- `select` needs futures that are `Unpin`. `pin!` pins each future in place so that `select` can poll it. The pinning lesson explains why; for now, futures given to `select` go through `pin!`.

## A timeout from select

The Book builds a timeout from what's here: race the future against a `sleep`:

```console runnable
$ cat src/main.rs
use std::pin::pin;
use std::time::Duration;
use futures::future::{select, Either};
use tokio::time::sleep;

// runs `future`, unless `max` passes first
async fn timeout<F: Future>(future: F, max: Duration) -> Result<F::Output, Duration> {
    match select(pin!(future), pin!(sleep(max))).await {
        Either::Left((output, _)) => Ok(output),
        Either::Right(_) => Err(max),
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let quick = async {
            sleep(Duration::from_millis(50)).await;
            "quick answer"
        };
        let slow = async {
            sleep(Duration::from_secs(5)).await;
            "slow answer"
        };
        println!("{:?}", timeout(quick, Duration::from_millis(200)).await);
        println!("{:?}", timeout(slow, Duration::from_millis(200)).await);
    });
}
$ cargo run -q
Ok("quick answer")
Err(200ms)
```

- `timeout` is an async function generic over any future `F`. It returns `Ok` with `F::Output` if the future wins, and `Err(max)` if the sleep wins.
- `quick` slept 50ms, under the limit of 200ms: `Ok("quick answer")`.
- `slow` would have slept 5 seconds. The 200ms sleep won, `select` returned `Right`, and `slow` was dropped: `Err(200ms)`, after 200ms, not 5 seconds.
- `select` polls its first argument first. Here that's the future, so a future that's already done wins at once, before the timer is looked at.

Tokio has one built in, `tokio::time::timeout`, which "Requires a Future to complete before the specified duration has elapsed." It works the same way: "Otherwise, an error is returned and the future is canceled."

## Spawning tasks

`join!` runs futures concurrently inside one task. `tokio::spawn` "Spawns a new asynchronous task, returning a JoinHandle for it." The runtime runs each task on its own, maybe on another thread:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let handle = tokio::spawn(async {
            for i in 1..=5 {
                println!("spawned task: {i}, on {}", std::thread::current().name().unwrap());
                sleep(Duration::from_millis(100)).await;
            }
            "the task's result"
        });
        for i in 1..=3 {
            println!("main task: {i}");
            sleep(Duration::from_millis(100)).await;
        }
        let result = handle.await;
        println!("{result:?}");
    });
}
$ cargo run -q
main task: 1
spawned task: 1, on tokio-rt-worker
spawned task: 2, on tokio-rt-worker
main task: 2
spawned task: 3, on tokio-rt-worker
main task: 3
spawned task: 4, on tokio-rt-worker
spawned task: 5, on tokio-rt-worker
Ok("the task's result")
$ cat src/main.rs
use std::time::Duration;
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let _handle = tokio::spawn(async {
            for i in 1..=5 {
                println!("spawned task: {i}, on {}", std::thread::current().name().unwrap());
                sleep(Duration::from_millis(100)).await;
            }
            "the task's result"
        });
        for i in 1..=3 {
            println!("main task: {i}");
            sleep(Duration::from_millis(100)).await;
        }
        println!("main is done, and doesn't await the handle");
    });
}
$ cargo run -q
main task: 1
spawned task: 1, on tokio-rt-worker
spawned task: 2, on tokio-rt-worker
main task: 2
spawned task: 3, on tokio-rt-worker
main task: 3
spawned task: 4, on tokio-rt-worker
main is done, and doesn't await the handle
```

- "The provided future will start running in the background immediately when spawn is called, even if you don't await the returned JoinHandle." The spawned task's lines started at once, alongside `main task`'s.
- The two tasks' lines interleave, in an order that can change from run to run, as with threads: the tasks really do run at the same time.
- `on tokio-rt-worker`: the spawned task ran on one of the runtime's worker threads, which tokio names `tokio-rt-worker`. The block given to `block_on` runs on the thread that called it, `main`'s.
- `handle.await` waited for the task and gave `Ok("the task's result")`: a `Result`, because a task can panic, and the handle reports it as `Err` instead of panicking in turn.
- In the second run, `main` didn't await the handle. Its block ended after 3 steps, `block_on` returned, and dropping the runtime at the end of `main` dropped the task too: it got to step 4 of 5. "When a runtime is shutdown, all outstanding tasks are dropped, regardless of the lifecycle of that task."

Dropping a `JoinHandle` doesn't stop its task: "If a JoinHandle is dropped, then the task continues running in the background and its return value is lost." Only the runtime's shutdown did.

## A task can't borrow

A spawned task runs on its own, maybe after the function that spawned it has returned, so `spawn` requires `F: Future + Send + 'static`:

```console runnable
$ cat src/main.rs
fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let name = String::from("Ferris");
        let handle = tokio::spawn(async {
            println!("hello, {name}");
        });
        handle.await.unwrap();
    });
}
$ cargo build -q
error[E0373]: async block may outlive the current function, but it borrows `name`, which is owned by the current function
 --> src/main.rs:5:35
  |
5 |         let handle = tokio::spawn(async {
  |                                   ^^^^^ may outlive borrowed value `name`
6 |             println!("hello, {name}");
  |                               ---- `name` is borrowed here
  |
  = note: async blocks are not executed immediately and must either take a reference or ownership of outside variables they use
help: to force the async block to take ownership of `name` (and any other referenced variables), use the `move` keyword
  |
5 |         let handle = tokio::spawn(async move {
  |                                         ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `together` (bin "together") due to 1 previous error
$ grep -n 'async move' src/main.rs
5:        let handle = tokio::spawn(async move {
$ cargo run -q
hello, Ferris
```

- [E0373](https://doc.rust-lang.org/error_codes/E0373.html): the async block borrows `name`, a local of the outer block, and could outlive it. It's the error `thread::spawn` gave for a closure.
- The `help` gives the fix, `async move`, which moves `name` into the task's future. Then it printed `hello, Ferris`.
- `join!` has no such rule: its futures borrow freely, since `join!` finishes before the block that holds them does.

## Channels

Tokio's `mpsc` channels work like std's, but `recv` is async. `unbounded_channel` "Creates an unbounded mpsc channel for communicating between asynchronous tasks without backpressure":

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let (tx, mut rx) = mpsc::unbounded_channel();

        let send = async {
            for word in ["hi", "from", "the", "future"] {
                tx.send(word).unwrap();
                sleep(Duration::from_millis(200)).await;
            }
        };
        let receive = async {
            while let Some(word) = rx.recv().await {
                println!("received '{word}'");
            }
            println!("the channel is closed");
        };
        futures::join!(send, receive);
    });
}
$ timeout 3 cargo run -q; echo "exit status: $?"
received 'hi'
received 'from'
received 'the'
received 'future'
exit status: 124
$ grep -n 'async move' src/main.rs
10:        let send = async move {
$ timeout 3 cargo run -q; echo "exit status: $?"
received 'hi'
received 'from'
received 'the'
received 'future'
the channel is closed
exit status: 0
```

- `send` sends the four words, sleeping 200ms between them. It doesn't await `tx.send`: on an unbounded channel, sending never waits.
- `receive` loops with `while let Some(word) = rx.recv().await`. `recv` waits for the next message without blocking the thread. It "returns None if the channel has been closed and there are no remaining messages in the channel's buffer."
- The first run printed the four words, then hung. `timeout 3` killed it after 3 seconds, and the exit status 124 is `timeout`'s, for a command it had to kill. `the channel is closed` was never printed.
- The reason: "The channel is closed when all senders have been dropped, or when close is called." `send` only borrowed `tx`, so `tx` lived on in the outer block, which waited for `join!`, which waited for `receive`, which waited for the channel to close.
- `async move` moved `tx` into `send`. When `send` finished, `tx` was dropped with it, the channel closed, `recv` returned `None`, and the program ended with exit status 0.

## Threads and tasks together

"If the work is very parallelizable (that is, CPU-bound), such as processing a bunch of data where each part can be processed separately, threads are a better choice." "If the work is very concurrent (that is, I/O-bound), such as handling messages from a bunch of different sources that may come in at different intervals or different rates, async is a better choice." A program can use both:

```console runnable
$ cat src/main.rs
use std::thread;
use std::time::Duration;
use tokio::sync::mpsc;

fn main() {
    let (tx, mut rx) = mpsc::unbounded_channel();

    // blocking work on a thread of its own, sending into the async channel
    thread::spawn(move || {
        for i in 1..=3 {
            tx.send(i * i).unwrap();
            thread::sleep(Duration::from_millis(100));
        }
    });

    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        while let Some(square) = rx.recv().await {
            println!("got {square}");
        }
    });
}
$ cargo run -q
got 1
got 4
got 9
```

- A plain `thread::spawn` did blocking work, sleeping with `thread::sleep`, and sent each square into the async channel. `send` on tokio's `UnboundedSender` doesn't need a runtime, so a thread can call it.
- The async block received the squares with `recv().await`, and the loop ended when the thread finished and dropped `tx`.
- "A task is similar to a thread, but instead of being managed by the operating system, it's managed by library-level code: the runtime." The runtime itself runs its tasks on threads: work that blocks belongs on a thread of its own, as here, so it doesn't hold up the runtime's.

## Check yourself

```quiz
id: in-turn-time
question: "`a` and `b` each take 300ms, mostly sleeping. How long do `a.await; b.await;` take, and how long does `futures::join!(a, b)`?"
options:
  - text: "About 600ms, and about 300ms"
    correct: true
  - text: "About 300ms both times"
    why: "Awaited in turn, `b` didn't start until `a` had finished: all of `a`'s lines came first, and it took about 600ms."
  - text: "About 600ms both times, since one thread runs both"
    why: "One thread can wait for two sleeps at once. While `a` slept, `join!` polled `b`."
explain: "Concurrency in async comes from polling several futures, not from more threads."
```

```quiz
id: join-all-order
question: "`join_all` runs four downloads; `big-archive.tar` finishes last. Where is its result in the `Vec`?"
options:
  - text: "At its position in the input, fourth, wherever it finished"
    correct: true
  - text: "Last, since it finished last"
    why: "That's how it came out here, but only because it was also fourth in the input. `join_all` keeps \"the same order as they were provided\"."
  - text: "First, since its future was the largest"
    why: "Size has nothing to do with it. The input order decides."
explain: "`FuturesUnordered` gives results as they finish instead."
```

```quiz
id: select-loser
question: "`select(fast, slow)` returns `Either::Left((winner, _slow))`, and `_slow` isn't awaited. What happens to `slow`?"
options:
  - text: "It's dropped at the end of the match arm, and never finishes"
    correct: true
  - text: "It keeps running in the background, and prints later"
    why: "A future only runs when polled. Nothing polled it again, and `slow finished` never appeared in the next 400ms."
  - text: "`select` waits for it before returning"
    why: "That's `join!`. `select` returns as soon as one finishes."
explain: "That's how the timeout cancels its future: by dropping it."
```

```quiz
id: spawn-start
question: "When does a future given to `tokio::spawn` start running?"
options:
  - text: "Right away, in the background, whether or not its `JoinHandle` is awaited"
    correct: true
  - text: "When its `JoinHandle` is awaited"
    why: "That's an un-spawned future. The spawned task's lines started alongside `main`'s, before the `await`."
  - text: "When `block_on` returns"
    why: "Then the runtime is about to shut down. The task got to step 4 while `main`'s block was still running."
explain: "Awaiting the handle waits for the task's end and gives its output, as a `Result`."
```

```quiz
id: spawn-move
question: "`tokio::spawn(async { println!(\"hello, {name}\"); })` is E0373. Why does the same block compile in `join!`?"
options:
  - text: "A spawned task may outlive the block, so it must own what it uses; `join!` finishes before the block does"
    correct: true
  - text: "`join!` copies `name` into each future"
    why: "It doesn't copy anything. The futures borrow `name`, and that's fine because `join!` ends first."
  - text: "`tokio::spawn` can't print"
    why: "With `async move` it printed `hello, Ferris`."
explain: "`spawn` requires `Future + Send + 'static`, like `thread::spawn`'s closure."
```

```quiz
id: channel-hang
question: "Why did the first channel program hang after receiving all four words?"
options:
  - text: "`tx` was only borrowed by the sending block, so it was never dropped and the channel never closed"
    correct: true
  - text: "Unbounded channels never close"
    why: "With `async move`, the same channel closed, and `recv` returned `None`."
  - text: "`recv` blocks the thread"
    why: "`recv` waits without blocking. The problem is that a sender was still alive."
explain: "`recv` returns `None` once every sender has been dropped and the buffer is empty."
```

```quiz
id: threads-or-tasks
question: "A program has to handle messages from a thousand slow network clients. Threads or async?"
options:
  - text: "Async: the work is mostly waiting, and a task is far cheaper than a thread"
    correct: true
  - text: "Threads: one per client is the fastest"
    why: "Each thread costs memory and switching; a thousand mostly-waiting threads is a lot of both. CPU-bound work is where threads shine."
  - text: "It makes no difference"
    why: "The Book's rule of thumb: CPU-bound work suits threads, I/O-bound work suits async."
explain: "Programs often mix them: tasks for the waiting, threads for the computing."
```

```command
id: add-futures
question: "Add the futures crate to the package with Cargo."
accept: ["cargo add futures"]
pattern: '^cargo add futures(@[0-9.]+)?$'
placeholder: cargo add …
```

```command
id: kill-after
question: "Run the package quietly with Cargo, and have the `timeout` command kill it if it's still running after 3 seconds."
accept: ["timeout 3 cargo run -q"]
pattern: '^timeout 3s? cargo run (-q|--quiet)$'
placeholder: timeout …
```

## Practice

```task
id: fetch-all
title: All the downloads at once
goal: |
  `~/lab/fetch` downloads five files, pretend ones, one after the other. `download`, in `src/lib.rs`, takes 20ms per character of the name, and keeps count of how many downloads run at the same time. Don't change `lib.rs`.

  Change `main` so that all five downloads run at the same time, with the sizes in the names' order. `cargo run` prints:

  ```
  sizes: [500, 800, 700, 1500, 600]
  ```

  and on stderr, `most at once: 5`.
hints:
  - "`futures::future::join_all` takes an iterator of futures and gives a `Vec` of their outputs, in order. futures is already a dependency."
  - "`names.iter().map(|name| fetch::download(name))` makes the futures without running them."
folder: /home/learner/lab/fetch
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/fetch/Cargo.toml ]; then
    pkg /home/learner/lab/fetch
    cat > /home/learner/lab/fetch/src/lib.rs <<'RS'
  use std::sync::atomic::{AtomicUsize, Ordering};
  use std::time::Duration;

  static RUNNING: AtomicUsize = AtomicUsize::new(0);
  static MOST: AtomicUsize = AtomicUsize::new(0);

  /// Pretends to download `name`, 20ms per character, and returns its size.
  pub async fn download(name: &str) -> usize {
      let now = RUNNING.fetch_add(1, Ordering::SeqCst) + 1;
      MOST.fetch_max(now, Ordering::SeqCst);
      tokio::time::sleep(Duration::from_millis(20 * name.len() as u64)).await;
      RUNNING.fetch_sub(1, Ordering::SeqCst);
      name.len() * 100
  }

  /// The most downloads that have run at the same time.
  pub fn most_at_once() -> usize {
      MOST.load(Ordering::SeqCst)
  }
  RS
    cat > /home/learner/lab/fetch/src/main.rs <<'RS'
  fn main() {
      let names = ["a.txt", "notes.md", "img.png", "big-archive.tar", "readme"];
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let sizes = runtime.block_on(async {
          let mut sizes = Vec::new();
          for name in names {
              sizes.push(fetch::download(name).await);
          }
          sizes
      });
      println!("sizes: {sizes:?}");
      eprintln!("most at once: {}", fetch::most_at_once());
  }
  RS
  fi
checks:
  - name: cargo run prints the sizes in order
    run: |
      cd /home/learner/lab/fetch || exit 1
      cargo run -q 2>/var/cache/sy-grade/fetch.err || grep -m 1 -E '^error' /var/cache/sy-grade/fetch.err
    expect: "sizes: [500, 800, 700, 1500, 600]"
    timeout: 300
  - name: All five downloads run at the same time
    run: |
      cd /home/learner/lab/fetch || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ./target/debug/fetch 2>&1 >/dev/null | grep '^most at once'
    expect: "most at once: 5"
    timeout: 300
  - name: lib.rs is as it was
    run: |
      grep -c -F -e 'let now = RUNNING.fetch_add(1, Ordering::SeqCst) + 1;' -e 'MOST.fetch_max(now, Ordering::SeqCst);' -e 'tokio::time::sleep(Duration::from_millis(20 * name.len() as u64)).await;' -e 'RUNNING.fetch_sub(1, Ordering::SeqCst);' -e 'MOST.load(Ordering::SeqCst)' /home/learner/lab/fetch/src/lib.rs
    expect: "5"
    timeout: 30
solution: |
  cd /home/learner/lab/fetch
  cat > src/main.rs <<'RS'
  use futures::future::join_all;

  fn main() {
      let names = ["a.txt", "notes.md", "img.png", "big-archive.tar", "readme"];
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let sizes = runtime.block_on(async {
          join_all(names.iter().map(|name| fetch::download(name))).await
      });
      println!("sizes: {sizes:?}");
      eprintln!("most at once: {}", fetch::most_at_once());
  }
  RS
  cargo run
```

```task
id: timeout-fn
title: A timeout of your own
goal: |
  `~/lab/deadline` has a library function to write, in `src/lib.rs`:

  ```rust
  pub async fn timeout<F: Future>(future: F, max: Duration) -> Result<F::Output, Duration>
  ```

  It runs `future` and returns `Ok` with its output, unless `max` passes first: then it drops `future` and returns `Err(max)`. A future that's ready at once gives `Ok`, even with a `max` of zero. Write it with `futures::future::select` and `tokio::time::sleep`, not with `tokio::time::timeout`.

  `cargo run` prints:

  ```
  Ok(7)
  Err(100ms)
  Ok(())
  ```
hints:
  - "`select(pin!(future), pin!(sleep(max))).await` gives `Either::Left((output, _))` if the future finished first. `std::pin::pin!` pins each one."
  - "The first argument to `select` is polled first."
folder: /home/learner/lab/deadline
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/deadline/Cargo.toml ]; then
    pkg /home/learner/lab/deadline
    cat > /home/learner/lab/deadline/src/lib.rs <<'RS'
  use std::time::Duration;

  /// Runs `future` to the end, unless `max` passes first: then drops it and returns Err(max).
  pub async fn timeout<F: Future>(future: F, max: Duration) -> Result<F::Output, Duration> {
      todo!()
  }
  RS
    cat > /home/learner/lab/deadline/src/main.rs <<'RS'
  use deadline::timeout;
  use std::time::Duration;

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          println!("{:?}", timeout(async { 7 }, Duration::from_millis(100)).await);
          println!("{:?}", timeout(std::future::pending::<u32>(), Duration::from_millis(100)).await);
          println!("{:?}", timeout(tokio::time::sleep(Duration::from_millis(20)), Duration::from_secs(5)).await);
      });
  }
  RS
  fi
checks:
  - name: cargo run prints the three results
    run: |
      cd /home/learner/lab/deadline || exit 1
      cargo run -q 2>/var/cache/sy-grade/deadline.err || grep -m 1 -E '^error|panicked' /var/cache/sy-grade/deadline.err
    expect: |
      Ok(7)
      Err(100ms)
      Ok(())
    timeout: 300
  - name: The losing future is dropped, and a ready one wins a zero timeout
    run: |
      # a test of the learner's library: a future that never ends must be dropped by the time
      # timeout returns, and a ready future must win even with no time at all
      d=/var/cache/sy-grade/deadline
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/deadline/src /home/learner/lab/deadline/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/drop.rs <<'RS'
      use std::sync::Arc;
      use std::sync::atomic::{AtomicBool, Ordering};
      use std::time::Duration;

      struct Guard(Arc<AtomicBool>);
      impl Drop for Guard {
          fn drop(&mut self) {
              self.0.store(true, Ordering::SeqCst);
          }
      }

      #[test]
      fn drops_and_wins() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let dropped = Arc::new(AtomicBool::new(false));
          let guard = Guard(dropped.clone());
          let never = async move {
              let _guard = guard;
              std::future::pending::<()>().await
          };
          let result = runtime.block_on(deadline::timeout(never, Duration::from_millis(50)));
          assert_eq!(result, Err(Duration::from_millis(50)));
          assert!(dropped.load(Ordering::SeqCst));
          assert_eq!(runtime.block_on(deadline::timeout(async { 1 }, Duration::ZERO)), Ok(1));
      }
      RS
      if cargo test -q --test drop >/dev/null 2>&1; then echo "dropped, and the ready future won"; else echo "the test fails"; fi
    expect: "dropped, and the ready future won"
    timeout: 300
  - name: timeout is built on select, not tokio's timeout
    run: |
      f=/home/learner/lab/deadline/src/lib.rs
      if grep -q 'time::timeout' $f; then echo "uses tokio::time::timeout"; elif grep -q 'select' $f; then echo "built on select"; else echo "no select in lib.rs"; fi
    expect: "built on select"
    timeout: 30
solution: |
  cd /home/learner/lab/deadline
  cat > src/lib.rs <<'RS'
  use futures::future::{select, Either};
  use std::pin::pin;
  use std::time::Duration;

  /// Runs `future` to the end, unless `max` passes first: then drops it and returns Err(max).
  pub async fn timeout<F: Future>(future: F, max: Duration) -> Result<F::Output, Duration> {
      match select(pin!(future), pin!(tokio::time::sleep(max))).await {
          Either::Left((output, _)) => Ok(output),
          Either::Right(_) => Err(max),
      }
  }
  RS
  cargo run
```

```task
id: close-the-channel
title: Close the channel
goal: |
  `~/lab/workers` spawns three tasks that each send an amount over a channel, and adds up what arrives. It prints the three amounts, then hangs: `total` never comes.

  Make it finish, without changing the tasks. `cargo run` prints:

  ```
  received 100
  received 200
  received 300
  total: 600
  ```

  and exits.
hints:
  - "`recv` returns `None` only when every sender has been dropped. Each task has a clone of `tx`; who else has one?"
  - "`drop(tx)` drops a value before the end of its scope."
folder: /home/learner/lab/workers
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/workers/Cargo.toml ]; then
    pkg /home/learner/lab/workers
    cat > /home/learner/lab/workers/src/main.rs <<'RS'
  use std::time::Duration;
  use tokio::sync::mpsc;

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let (tx, mut rx) = mpsc::unbounded_channel();
          for id in 1..=3u64 {
              let tx = tx.clone();
              tokio::spawn(async move {
                  tokio::time::sleep(Duration::from_millis(200 * id)).await;
                  tx.send(id * 100).unwrap();
              });
          }
          let mut total = 0;
          while let Some(amount) = rx.recv().await {
              println!("received {amount}");
              total += amount;
          }
          println!("total: {total}");
      });
  }
  RS
  fi
checks:
  - name: The program prints the total and exits
    run: |
      cd /home/learner/lab/workers || exit 1
      cargo build -q 2>/var/cache/sy-grade/workers.err || { grep -m 1 -E '^error' /var/cache/sy-grade/workers.err; exit 0; }
      timeout 10 ./target/debug/workers
      echo "exit status: $?"
    expect: |
      received 100
      received 200
      received 300
      total: 600
      exit status: 0
    timeout: 300
  - name: The three tasks still send over the channel
    run: |
      f=/home/learner/lab/workers/src/main.rs
      grep -c -F -e 'tokio::spawn(async move {' -e 'tx.send(id * 100).unwrap();' -e 'while let Some(amount) = rx.recv().await {' $f
    expect: "3"
    timeout: 30
solution: |
  cd /home/learner/lab/workers
  cat > src/main.rs <<'RS'
  use std::time::Duration;
  use tokio::sync::mpsc;

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let (tx, mut rx) = mpsc::unbounded_channel();
          for id in 1..=3u64 {
              let tx = tx.clone();
              tokio::spawn(async move {
                  tokio::time::sleep(Duration::from_millis(200 * id)).await;
                  tx.send(id * 100).unwrap();
              });
          }
          drop(tx);
          let mut total = 0;
          while let Some(amount) = rx.recv().await {
              println!("received {amount}");
              total += amount;
          }
          println!("total: {total}");
      });
  }
  RS
  cargo run
```
