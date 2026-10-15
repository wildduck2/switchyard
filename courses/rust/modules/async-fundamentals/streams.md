---
id: streams
title: "Streams"
summary: "A stream is to a future what an iterator is to a value: items that arrive over time. This lesson turns an iterator into a stream and finds the trait its `next` needs, chains adapters and meets the filter that wants a future, runs a stream's futures one at a time with `then` and a few at a time with `buffered` and `buffer_unordered`, reads a channel as a stream, builds a lazy stream with `unfold`, pins one to call `next`, merges two streams, and writes a `Stream` by hand."
minutes: 45
objectives:
  - "Make a stream from an iterator, and read it with `while let` and `next().await`, with `StreamExt` in scope"
  - "Chain `map`, `filter`, `take` and `collect` on a stream, giving `filter` a future"
  - "Run a stream's futures one at a time with `then`, or a few at a time with `buffered` and `buffer_unordered`, and say what order each gives"
  - "Produce a stream with `unfold`, and show that it does no more work than its reader asks for"
  - "Pin a stream that isn't `Unpin` to call `next` on it, and merge two streams with `select`"
  - "Implement `Stream` by hand with `poll_next`"
sources:
  - title: "The Rust Programming Language, 17.4 Streams: Futures in Sequence"
    url: https://doc.rust-lang.org/book/ch17-04-streams.html
  - title: "The Rust Programming Language, 17.5 A Closer Look at the Traits for Async"
    url: https://doc.rust-lang.org/book/ch17-05-traits-for-async.html
  - title: "futures, Trait futures::stream::Stream"
    url: https://docs.rs/futures/latest/futures/stream/trait.Stream.html
  - title: "futures, Trait futures::stream::StreamExt"
    url: https://docs.rs/futures/latest/futures/stream/trait.StreamExt.html
  - title: "futures, Function futures::stream::unfold"
    url: https://docs.rs/futures/latest/futures/stream/fn.unfold.html
resources:
  - title: "Asynchronous Programming in Rust, Iteration and Concurrency"
    url: https://rust-lang.github.io/async-book/05_streams/02_iteration_and_concurrency.html
    kind: article
    note: "`while let` over a stream, `try_next`, and `for_each_concurrent` for handling items at the same time."
  - title: "futures, Module futures::stream"
    url: https://docs.rs/futures/latest/futures/stream/index.html
    kind: reference
    note: "Every stream constructor and adapter the crate has, among them `repeat`, `once`, `select_all` and `FuturesUnordered`."
  - title: "futures, Function futures::channel::mpsc::unbounded"
    url: https://docs.rs/futures/latest/futures/channel/mpsc/fn.unbounded.html
    kind: reference
    note: "The futures crate's own channels, whose receivers are streams."
---

## Futures in sequence

A future gives one value, once. Many things give values over time instead: "items becoming available in a queue, chunks of data being pulled incrementally from the filesystem when the full data set is too large for the computer's memory, or data arriving over the network over time." The receiver of the last lesson's channel was one: `recv().await` again and again, until `None`.

The general form is a stream. "If Future<Output = T> is an asynchronous version of T, then Stream<Item = T> is an asynchronous version of Iterator<Item = T>." The futures crate defines it, since "Stream and StreamExt are not yet part of Rust's standard library, but most ecosystem crates use similar definitions." A new package, with the same two dependencies as the last lesson:

```console runnable
$ cargo new flow
    Creating binary (application) `flow` package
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
```

## A stream from an iterator

`stream::iter` "Converts an Iterator into a Stream which is always ready to yield the next value." A stream's items come one at a time from `next().await`:

```console runnable
$ cat src/main.rs
use futures::stream;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let values = [1, 2, 3, 4, 5];
        let mut stream = stream::iter(values.iter().map(|n| n * 2));
        while let Some(value) = stream.next().await {
            println!("the value was: {value}");
        }
    });
}
$ cargo build -q
error[E0599]: no method named `next` found for struct `futures::stream::Iter<I>` in the current scope
   --> src/main.rs:8:40
    |
  8 |         while let Some(value) = stream.next().await {
    |                                        ^^^^ method not found in `Iter<Map<Iter<'_, {integer}>, {closure@main.rs:7:57}>>`
    |
   ::: /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/futures-util-0.3.34/src/stream/stream/mod.rs:273:8
    |
273 |     fn next(&mut self) -> Next<'_, Self>
    |        ---- the method is available for `futures::stream::Iter<std::iter::Map<std::slice::Iter<'_, {integer}>, {closure@src/main.rs:7:57: 7:60}>>` here
    |
    = help: items from traits can only be used if the trait is in scope
    = note: the full name for the type has been written to '/home/learner/lab/flow/target/debug/deps/flow-6c4f596259a06b92.long-type-2753756312204785795.txt'
    = note: consider using `--verbose` to print the full type name to the console
help: trait `StreamExt` which provides `next` is implemented but not in scope; perhaps you want to import it
    |
  1 + use futures::StreamExt;
    |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `flow` (bin "flow") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html): `Iter` has no method `next`. The `:::` part points into futures-util's source, where `next` is defined, on a trait that isn't in scope.
- The `help` names it: `StreamExt`. "Short for extension, Ext is a common pattern in the Rust community for extending one trait with another."
- `Stream` itself has only the low-level `poll_next`, the subject of the end of this lesson. `StreamExt` adds `next` and the adapters, and "StreamExt is automatically implemented for every type that implements Stream".

With `StreamExt` imported, it runs:

```console runnable
$ grep -n '^use' src/main.rs
1:use futures::stream::{self, StreamExt};
$ cargo run -q
the value was: 2
the value was: 4
the value was: 6
the value was: 8
the value was: 10
```

- `use futures::stream::{self, StreamExt}` brought in the `stream` module, for `stream::iter`, and the trait.
- The loop is a `while let`, not a `for`: "Unfortunately, for loops are not usable with Streams, but for imperative-style code, while let and the next/try_next functions can be used".
- `next()` returns a future of an `Option`: `Some(value)` for each item, then `None` when the stream has ended, as with an iterator.

## Adapters, and the filter that wants a future

`StreamExt` has adapters like `Iterator`'s: `map`, `filter`, `take`, `collect` and many more. One difference shows straight away:

```console runnable
$ cat src/main.rs
use futures::stream::{self, StreamExt};

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let odd_squares: Vec<u64> = stream::iter(1..)
            .map(|n| n * n)
            .filter(|n| n % 2 == 1)
            .take(4)
            .collect()
            .await;
        println!("{odd_squares:?}");
    });
}
$ cargo build -q 2>&1 | sed -n '1,/^$/p'
error[E0277]: `bool` is not a future
   --> src/main.rs:8:14
    |
  8 |             .filter(|n| n % 2 == 1)
    |              ^^^^^^ `bool` is not a future
    |
    = help: the trait `futures::Future` is not implemented for `bool`
note: required by a bound in `futures::StreamExt::filter`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/futures-util-0.3.34/src/stream/stream/mod.rs:423:14
    |
420 |     fn filter<Fut, F>(self, f: F) -> Filter<Self, Fut, F>
    |        ------ required by a bound in this associated function
...
423 |         Fut: Future<Output = bool>,
    |              ^^^^^^^^^^^^^^^^^^^^^ required by this bound in `StreamExt::filter`

$ cargo build -q 2>&1 | grep '^error'
error[E0277]: `bool` is not a future
error[E0599]: the method `take` exists for struct `Filter<Map<Iter<_>, {closure@...}>, bool, {closure@...}>`, but its trait bounds were not satisfied
error: could not compile `flow` (bin "flow") due to 2 previous errors
```

- `stream::iter(1..)` is a stream with no end: the numbers from 1 on. `take(4)` makes it end after four items.
- `` `bool` is not a future ``: the note shows `StreamExt::filter`'s bound, `Fut: Future<Output = bool>`. The closure must return a future of a `bool`, not a `bool`: "If the predicate returns a Future which resolves to true, then the stream will yield the value".
- The `grep` shows a second error, on `take`, which follows from the first: a `Filter` with a `bool` for its future isn't a stream, so it has no `take`.

`future::ready` makes a future that's ready at once with the value it's given:

```console runnable
$ cat src/main.rs
use futures::future;
use futures::stream::{self, StreamExt};

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let odd_squares: Vec<u64> = stream::iter(1..)
            .map(|n| n * n)
            .filter(|n| future::ready(n % 2 == 1))
            .take(4)
            .collect()
            .await;
        println!("{odd_squares:?}");
    });
}
$ cargo run -q
[1, 9, 25, 49]
```

- `.filter(|n| future::ready(n % 2 == 1))` kept the odd squares.
- `collect()` is a future too, of the whole collection, and `.await` ran the stream to its end: four items, then `take` ended it.
- `map`'s closure returns a value, not a future: "See StreamExt::then if you want to use a closure that returns a future instead of a value."

## then: one future at a time

`then` takes an async function or closure, and for each item "it returns a future which will then be run to completion to produce the next value on this stream":

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use futures::stream::{self, StreamExt};
use tokio::time::sleep;

async fn slow_double(n: u64) -> u64 {
    sleep(Duration::from_millis(100)).await;
    n * 2
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        let doubled: Vec<u64> = stream::iter(1..=5).then(slow_double).collect().await;
        println!("{doubled:?}");
        println!("took about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    });
}
$ cargo run -q
[2, 4, 6, 8, 10]
took about 500ms
```

- `slow_double` sleeps 100ms. `then(slow_double)` called it for each of the five numbers.
- It took about 500ms: `then` ran the five futures one after the other, each to its end before the next began, like awaiting them in turn.

## buffered and buffer_unordered: a few at a time

When the items are futures, `buffered(n)` runs up to `n` of them at once, and returns "the outputs in the same order as the underlying stream". `buffer_unordered(n)` returns them "in the order in which they complete":

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use futures::stream::{self, StreamExt};
use tokio::time::sleep;

// pretend to download a file that takes `ms` milliseconds
async fn download(name: &str, ms: u64, start: Instant) -> &str {
    println!("start {name} at about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
    sleep(Duration::from_millis(ms)).await;
    name
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let files = [("a", 600), ("b", 200), ("c", 300), ("d", 200)];
        let start = Instant::now();
        let mut done = stream::iter(files).map(|(name, ms)| download(name, ms, start)).buffered(2);
        while let Some(name) = done.next().await {
            // rounded to the nearest 100ms
            println!("got {name} at about {}ms", (start.elapsed().as_millis() + 50) / 100 * 100);
        }
    });
}
$ cargo run -q
start a at about 0ms
start b at about 0ms
got a at about 600ms
got b at about 600ms
start c at about 600ms
start d at about 600ms
got c at about 900ms
got d at about 900ms
$ grep -n 'buffer' src/main.rs
17:        let mut done = stream::iter(files).map(|(name, ms)| download(name, ms, start)).buffer_unordered(2);
$ cargo run -q
start a at about 0ms
start b at about 0ms
got b at about 200ms
start c at about 200ms
got c at about 500ms
start d at about 500ms
got a at about 600ms
got d at about 700ms
```

- `map(|(name, ms)| download(name, ms, start))` turned each file into a future, a stream of futures, not yet run. `buffered(2)` ran them two at a time.
- `buffered(2)`: `b` finished at about 200ms, but `a` comes first, so `b` waited, its slot still taken, until `a` finished at 600ms. Then both were handed out, and `c` and `d` started. All four took about 900ms.
- `buffer_unordered(2)`: `b` was handed out as soon as it finished, at 200ms, and `c` started in its slot straight away; `c` finished at 500ms and `d` started. The order is the order they finished, and all four took about 700ms.
- Neither ever ran more than two. Sending a thousand requests through `buffer_unordered(10)` keeps ten in flight at a time, where `join_all` would start all thousand at once.

The times are rounded to the nearest 100ms: timers fire a few milliseconds late, never early. "Sleep operates at millisecond granularity and should not be used for tasks that require high-resolution timers."

## A channel is a stream

The futures crate has channels of its own. `mpsc::unbounded` "Creates an unbounded mpsc channel for communicating between asynchronous tasks." and its receiver is a stream:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use futures::channel::mpsc;
use futures::stream::StreamExt;
use tokio::time::sleep;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let (tx, mut rx) = mpsc::unbounded();
        tokio::spawn(async move {
            for word in ["streams", "are", "async", "iterators"] {
                tx.unbounded_send(word).unwrap();
                sleep(Duration::from_millis(100)).await;
            }
        });
        while let Some(word) = rx.next().await {
            println!("{word}");
        }
        println!("the stream has ended");
    });
}
$ cargo run -q
streams
are
async
iterators
the stream has ended
```

- A spawned task sent the four words with `unbounded_send`, 100ms apart, and then ended, dropping `tx`.
- `rx.next().await` gave each word as it came, and `None` once `tx` was gone, which ended the loop: `the stream has ended`.
- Since `rx` is a stream, every adapter works on it: `rx.map(...)`, `rx.take(10)`, `rx.buffered(...)` for a channel of futures.

Tokio's `UnboundedReceiver`, from the last lesson, has `recv` and isn't a `Stream` itself: "This receiver can be turned into a Stream using UnboundedReceiverStream.", from the `tokio-stream` crate.

## unfold: a stream from a state

`unfold` "Creates a Stream from a seed and a closure returning a Future." The closure gets the state, and its future returns `Some((item, next_state))`, or `None` to end the stream: "It will then yield the value a, and use b as the next internal state." Here the state is a page number:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use futures::stream::{self, StreamExt};
use tokio::time::sleep;

// pretend to fetch one page of results; there are three
async fn fetch_page(page: u32) -> Option<Vec<String>> {
    sleep(Duration::from_millis(50)).await;
    println!("(fetched page {page})");
    if page > 3 {
        return None;
    }
    Some((1..=2).map(|i| format!("item {page}.{i}")).collect())
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let pages = stream::unfold(1, |page| async move {
            let items = fetch_page(page).await?;
            Some((items, page + 1))
        });
        let first_three: Vec<String> = pages.map(stream::iter).flatten().take(3).collect().await;
        println!("{first_three:?}");
    });
}
$ cargo run -q
(fetched page 1)
(fetched page 2)
["item 1.1", "item 1.2", "item 2.1"]
```

- `stream::unfold(1, |page| async move { ... })` starts at page 1. The `?` after `fetch_page(page).await` returns `None` from the async block when there's no page, ending the stream.
- Each item of `pages` is a `Vec` of a page's items. `map(stream::iter)` turned each `Vec` into a stream, and `flatten()` joined the streams into one stream of items.
- `take(3)` needed three items: both of page 1's, and the first of page 2's. Page 3 was never fetched. A stream does nothing until it's polled, like a future, and `take` stopped polling once it had three.

## Pinning a stream to call next

The same stream, read with `while let` and `next` instead of `collect`:

```console runnable
$ sed -n '/let mut items/,/^        }/p' src/main.rs
        let mut items = pages.map(stream::iter).flatten();
        while let Some(item) = items.next().await {
            println!("{item}");
        }
$ cargo build -q 2>&1 | sed -n '1,/^note/p'
error[E0277]: `{async block@src/main.rs:18:46: 18:56}` cannot be unpinned
    --> src/main.rs:23:38
     |
  23 |         while let Some(item) = items.next().await {
     |                                      ^^^^ unsatisfied trait bound
     |
     = help: within `futures_util::unfold_state::_::__Origin<'_, u32, {async block@src/main.rs:18:46: 18:56}>`, the trait `Unpin` is not implemented for `{async block@src/main.rs:18:46: 18:56}`
     = note: consider using the `pin!` macro
             consider using `Box::pin` if you need to access the pinned value outside of the current scope
note: required because it appears within the type `futures_util::unfold_state::_::__Origin<'_, u32, {async block@src/main.rs:18:46: 18:56}>`
$ cargo build -q 2>&1 | grep -E '^(error|note: required by)'
error[E0277]: `{async block@src/main.rs:18:46: 18:56}` cannot be unpinned
note: required by a bound in `futures::StreamExt::next`
error[E0277]: `{async block@src/main.rs:18:46: 18:56}` cannot be unpinned
error: could not compile `flow` (bin "flow") due to 2 previous errors
$ grep -n 'pin' src/main.rs
1:use std::pin::pin;
23:        let mut items = pin!(pages.map(stream::iter).flatten());
$ cargo run -q
(fetched page 1)
item 1.1
item 1.2
(fetched page 2)
item 2.1
item 2.2
(fetched page 3)
item 3.1
item 3.2
(fetched page 4)
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): the async block inside the `unfold` "cannot be unpinned": it isn't `Unpin`, and so neither is the stream built around it, `Unfold` inside `Map` inside `Flatten`. The `note: required by` line shows the bound: `StreamExt::next` needs `Self: Unpin`.
- The same error comes twice, the second time for the `.await` on what `next` returns.
- The futures docs say so: "Note that because next doesn't take ownership over the stream, the Stream type must be Unpin."
- The `= note` gives the fix: the `pin!` macro, as for `select` in the last lesson. `pin!(...)` pins the stream in place, and `next` works on the pinned stream.
- `collect`, `take` and the other adapters that take the stream by value don't need this. The pinning lesson explains what `Unpin` means.

With all pages read, the stream fetched page 4 too: that's the call that returned `None` and ended it.

## Merging two streams

`stream::select` merges two streams of the same item type: "Each stream will be polled in a round-robin fashion, and whenever a stream is ready to yield an item that item is yielded.":

```console runnable
$ cat src/main.rs
use std::pin::pin;
use std::time::{Duration, Instant};
use futures::stream::{self, Stream, StreamExt};
use tokio::time::sleep;

// a stream of `count` ticks, one every `every` milliseconds
fn ticks(name: &'static str, every: u64, count: u32) -> impl Stream<Item = String> {
    stream::unfold(1, move |n| async move {
        if n > count {
            return None;
        }
        sleep(Duration::from_millis(every)).await;
        Some((format!("{name} {n}"), n + 1))
    })
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        let mut merged = pin!(stream::select(ticks("fast", 150, 4), ticks("slow", 400, 2)));
        while let Some(tick) = merged.next().await {
            // rounded to the nearest 50ms
            println!("{tick} at about {}ms", (start.elapsed().as_millis() + 25) / 50 * 50);
        }
    });
}
$ cargo run -q
fast 1 at about 150ms
fast 2 at about 300ms
slow 1 at about 400ms
fast 3 at about 450ms
fast 4 at about 600ms
slow 2 at about 800ms
```

- `ticks` returns `impl Stream<Item = String>`, made with `unfold`: `count` ticks, `every` milliseconds apart.
- The merged stream gave each tick when it came: the fast ones every 150ms, the slow ones at 400ms and 800ms, in one sequence.
- "The returned stream completes when both input streams have completed.": the loop ended after `slow 2`, the last of both.
- `merged` needed `pin!` to call `next`, since `unfold`'s streams aren't `Unpin`.

## A Stream by hand

`Stream` has one required method:

```rust
pub trait Stream {
    type Item;

    fn poll_next(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>>;
}
```

"The outer type is Poll, because it has to be checked for readiness, just as a future does. The inner type is Option, because it needs to signal whether there are more messages, just as an iterator does." A countdown that always has its next item ready:

```console runnable
$ cat src/main.rs
use std::pin::Pin;
use std::task::{Context, Poll};
use futures::stream::{Stream, StreamExt};

struct Countdown(u32);

impl Stream for Countdown {
    type Item = u32;

    fn poll_next(mut self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<Option<u32>> {
        if self.0 == 0 {
            Poll::Ready(None)
        } else {
            self.0 -= 1;
            Poll::Ready(Some(self.0 + 1))
        }
    }
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        let mut countdown = Countdown(3);
        while let Some(n) = countdown.next().await {
            println!("{n}...");
        }
        println!("liftoff");
        let doubled: Vec<u32> = Countdown(4).map(|n| n * 2).collect().await;
        println!("{doubled:?}");
    });
}
$ cargo run -q
3...
2...
1...
liftoff
[8, 6, 4, 2]
```

- `poll_next` returned `Poll::Ready(Some(n))` for each number, and then `Poll::Ready(None)`: "Poll::Ready(None) means that the stream has terminated, and poll_next should not be invoked again."
- It never returned `Poll::Pending`, so it never needed `cx`, which holds the waker for telling the runtime to poll again. The Future trait lesson writes a future that does.
- `Countdown` holds only a `u32`, so it's `Unpin`: `next` worked without `pin!`, and `self.0` could be changed through the `Pin<&mut Self>`.
- `map` and `collect` worked on it with no more code: every `Stream` gets `StreamExt`.

## Check yourself

```quiz
id: next-not-found
question: "`stream::iter(values).next()` fails with E0599, no method named `next`. What's missing?"
options:
  - text: "`use futures::StreamExt`, the trait that has `next`"
    correct: true
  - text: "`use futures::Stream`, the trait that has `next`"
    why: "`Stream` has only `poll_next`. The help named `StreamExt`."
  - text: "An `.await` after `stream::iter`"
    why: "`stream::iter` returns a stream, not a future. It's `next()` that returns a future."
explain: "`StreamExt` is implemented for every `Stream`, but its methods need it in scope."
```

```quiz
id: filter-future
question: "Why is `.filter(|n| n % 2 == 1)` an error on a stream, when it's fine on an iterator?"
options:
  - text: "`StreamExt::filter` wants a closure that returns a future of a `bool`"
    correct: true
  - text: "Streams can't be filtered, only mapped"
    why: "With `future::ready(n % 2 == 1)` the same filter worked."
  - text: "`1..` has no end, so it can't be filtered"
    why: "`take(4)` ended it; the error was `` `bool` is not a future ``."
explain: "`future::ready(value)` turns a value into a future that's ready at once."
```

```quiz
id: then-time
question: "`stream::iter(1..=5).then(slow_double)`, where `slow_double` sleeps 100ms. About how long does collecting it take?"
options:
  - text: "About 500ms: `then` runs each future to its end before the next"
    correct: true
  - text: "About 100ms: the five futures run at once"
    why: "That's `buffer_unordered(5)` or `join_all`. `then` ran them one after the other."
  - text: "No time: streams are lazy"
    why: "Lazy until it's polled; `collect().await` polled it to its end."
explain: "Use `map` to make the futures, then `buffered` or `buffer_unordered` to run several at once."
```

```quiz
id: buffered-order
question: "`buffered(2)` and `buffer_unordered(2)` both run the same four downloads, two at a time. What's different?"
options:
  - text: "`buffered` gives the results in the stream's order; `buffer_unordered` in the order they finish"
    correct: true
  - text: "`buffer_unordered` runs all four at once"
    why: "It ran two at a time too: `c` only started when `b` was done."
  - text: "Nothing, apart from the name"
    why: "`buffered` handed out `a` before `b`, though `b` finished first; `buffer_unordered` handed out `b` first."
explain: "`buffered` holds a finished output until the ones before it are done, and it keeps its slot meanwhile."
```

```quiz
id: unfold-lazy
question: "A stream made with `unfold` fetches one page of 2 items each time it's polled for more. How many pages does `.flatten().take(3).collect()` fetch?"
options:
  - text: "2: three items need the first page and the start of the second"
    correct: true
  - text: "All of them, then it takes the first 3 items"
    why: "Streams are lazy: page 3 was never fetched."
  - text: "3, one per item"
    why: "Each page has 2 items; `flatten` hands them out one by one before asking for the next page."
explain: "`take` stops polling the stream once it has what it needs."
```

```quiz
id: next-unpin
question: "`items.next().await` fails with `cannot be unpinned` on a stream built from `unfold`. What's the fix?"
options:
  - text: "Pin it: `let mut items = pin!(...)`"
    correct: true
  - text: "Call `next()` without the `.await`"
    why: "Then `items.next()` is a future, not an `Option`, and `Some(item)` can't match it. The `= note` gave the fix: the `pin!` macro."
  - text: "Use `collect` instead of `next` whenever you read a stream"
    why: "`collect` works, but it reads the whole stream; `while let` with `next` handles items one by one, after `pin!`."
explain: "`next` borrows the stream, and its type must be `Unpin` to be polled through a plain `&mut`."
```

```quiz
id: poll-next-none
question: "What does `poll_next` returning `Poll::Ready(None)` mean?"
options:
  - text: "The stream has ended, and shouldn't be polled again"
    correct: true
  - text: "The next item isn't ready yet"
    why: "That's `Poll::Pending`."
  - text: "The item is `None`"
    why: "A stream's items are what's inside `Some`. `None` ends it, as with `Iterator::next`."
explain: "`Pending` is not ready yet, `Ready(Some(item))` is an item, `Ready(None)` is the end."
```

```command
id: grep-errors
question: "Build the package quietly with Cargo, and show only the lines of its output that start with `error`."
accept: ["cargo build -q 2>&1 | grep '^error'"]
pattern: '^cargo build (-q|--quiet) 2>&1 \| grep (-E )?(''\^error''|"\^error")$'
placeholder: cargo build …
```

```command
id: add-tokio-sync
question: "Add tokio to the package with Cargo, with the features `rt-multi-thread`, `time` and `sync`."
accept: ["cargo add tokio -F rt-multi-thread,time,sync", "cargo add tokio --features rt-multi-thread,time,sync"]
pattern: '^cargo add tokio (-F|--features) (rt-multi-thread,time,sync|rt-multi-thread,sync,time|time,rt-multi-thread,sync|time,sync,rt-multi-thread|sync,rt-multi-thread,time|sync,time,rt-multi-thread)$'
placeholder: cargo add tokio …
```

## Practice

```task
id: first-errors
title: The first errors in a log that never ends
goal: |
  `~/lab/logs` follows a log that's still being written: `follow`, in `src/main.rs`, gives five lines and then waits for more, forever. Write `first_errors` in `src/lib.rs`:

  ```rust
  pub async fn first_errors(lines: impl Stream<Item = String>, n: usize) -> Vec<String>
  ```

  It returns the first `n` lines that start with `ERROR`, in order, and reads no more lines than it needs to find them: with `n` of 0, none at all. If the stream ends first, it returns the ones it found. `cargo run` prints:

  ```
  ERROR disk is full
  ERROR disk is still full
  ```

  and exits.
hints:
  - "`filter` takes a closure that returns a future: `future::ready(line.starts_with(\"ERROR\"))`."
  - "`take(n)` ends the stream after `n` items, without reading any more of it."
folder: /home/learner/lab/logs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/logs/Cargo.toml ]; then
    pkg /home/learner/lab/logs
    cat > /home/learner/lab/logs/src/lib.rs <<'RS'
  use futures::stream::Stream;

  /// The first `n` lines that start with "ERROR", reading no more of `lines` than it needs.
  pub async fn first_errors(lines: impl Stream<Item = String>, n: usize) -> Vec<String> {
      todo!()
  }
  RS
    cat > /home/learner/lab/logs/src/main.rs <<'RS'
  use futures::stream::{self, Stream, StreamExt};

  // a log that's still being written: these lines, and then it waits for more, forever
  fn follow() -> impl Stream<Item = String> {
      let lines = [
          "INFO starting",
          "ERROR disk is full",
          "INFO retrying",
          "ERROR disk is still full",
          "ERROR giving up",
      ];
      stream::iter(lines.map(String::from)).chain(stream::pending())
  }

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      for line in runtime.block_on(logs::first_errors(follow(), 2)) {
          println!("{line}");
      }
  }
  RS
  fi
checks:
  - name: The program prints the first two errors and exits
    run: |
      cd /home/learner/lab/logs || exit 1
      cargo build -q 2>/var/cache/sy-grade/logs.err || { grep -m 1 -E '^error' /var/cache/sy-grade/logs.err; exit 0; }
      timeout 10 ./target/debug/logs 2>/var/cache/sy-grade/logs.run
      echo "exit status: $?"
    expect: |
      ERROR disk is full
      ERROR disk is still full
      exit status: 0
    timeout: 300
  - name: first_errors reads only the lines it needs
    run: |
      # a test of the learner's library: the lines read are counted, for n of 2, 0 and more errors than there are
      d=/var/cache/sy-grade/logs
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/logs/src /home/learner/lab/logs/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/reads.rs <<'RS'
      use futures::stream::{self, StreamExt};
      use std::sync::atomic::{AtomicUsize, Ordering};

      #[test]
      fn reads_only_what_it_needs() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let lines = ["INFO a", "ERROR b", "INFO c", "ERROR d", "ERROR e", "INFO f"];
          for (n, want, reads) in [(2, vec!["ERROR b", "ERROR d"], 4), (0, vec![], 0), (5, vec!["ERROR b", "ERROR d", "ERROR e"], 6)] {
              let read = AtomicUsize::new(0);
              let counted = stream::iter(lines.map(String::from)).inspect(|_| {
                  read.fetch_add(1, Ordering::SeqCst);
              });
              let got = runtime.block_on(logs::first_errors(counted, n));
              assert_eq!(got, want, "n = {n}");
              assert_eq!(read.load(Ordering::SeqCst), reads, "lines read for n = {n}");
          }
      }
      RS
      if timeout 100 cargo test -q --test reads >/dev/null 2>&1; then echo "only the lines it needs"; else echo "the test fails"; fi
    expect: "only the lines it needs"
    timeout: 300
solution: |
  cd /home/learner/lab/logs
  cat > src/lib.rs <<'RS'
  use futures::future;
  use futures::stream::{Stream, StreamExt};

  /// The first `n` lines that start with "ERROR", reading no more of `lines` than it needs.
  pub async fn first_errors(lines: impl Stream<Item = String>, n: usize) -> Vec<String> {
      lines
          .filter(|line| future::ready(line.starts_with("ERROR")))
          .take(n)
          .collect()
          .await
  }
  RS
  cargo run
```

```task
id: three-at-a-time
title: Three at a time
goal: |
  `~/lab/thumbs` makes thumbnails of eight images, pretend ones, one after the other. `thumbnail`, in `src/lib.rs`, takes 30ms per character of the name, and keeps count of how many run at the same time. Don't change `lib.rs`.

  Change `main` so that three thumbnails are made at a time, never more, and the results stay in the images' order. `cargo run` prints the eight thumbnail names, `thumb-sunset.png` first and `thumb-city-at-night.png` last, and on stderr, `most at once: 3`.
hints:
  - "`stream::iter(names).map(|name| thumbs::thumbnail(name))` is a stream of futures, none of them started."
  - "Of `buffered(n)` and `buffer_unordered(n)`, one keeps the order."
folder: /home/learner/lab/thumbs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/thumbs/Cargo.toml ]; then
    pkg /home/learner/lab/thumbs
    cat > /home/learner/lab/thumbs/src/lib.rs <<'RS'
  use std::sync::atomic::{AtomicUsize, Ordering};
  use std::time::Duration;

  static RUNNING: AtomicUsize = AtomicUsize::new(0);
  static MOST: AtomicUsize = AtomicUsize::new(0);

  /// Pretends to make a thumbnail of `name`, 30ms per character, and returns its name.
  pub async fn thumbnail(name: &str) -> String {
      let now = RUNNING.fetch_add(1, Ordering::SeqCst) + 1;
      MOST.fetch_max(now, Ordering::SeqCst);
      tokio::time::sleep(Duration::from_millis(30 * name.len() as u64)).await;
      RUNNING.fetch_sub(1, Ordering::SeqCst);
      format!("thumb-{name}")
  }

  /// The most thumbnails that have been made at the same time.
  pub fn most_at_once() -> usize {
      MOST.load(Ordering::SeqCst)
  }
  RS
    cat > /home/learner/lab/thumbs/src/main.rs <<'RS'
  fn main() {
      let names = [
          "sunset.png",
          "cat.jpg",
          "mountain-view.png",
          "dog.jpg",
          "beach.png",
          "x.png",
          "forest.jpg",
          "city-at-night.png",
      ];
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let thumbs = runtime.block_on(async {
          let mut thumbs = Vec::new();
          for name in names {
              thumbs.push(thumbs::thumbnail(name).await);
          }
          thumbs
      });
      for thumb in &thumbs {
          println!("{thumb}");
      }
      eprintln!("most at once: {}", thumbs::most_at_once());
  }
  RS
  fi
checks:
  - name: cargo run prints the thumbnails in the images' order
    run: |
      cd /home/learner/lab/thumbs || exit 1
      cargo run -q 2>/var/cache/sy-grade/thumbs.err || grep -m 1 -E '^error' /var/cache/sy-grade/thumbs.err
    expect: |
      thumb-sunset.png
      thumb-cat.jpg
      thumb-mountain-view.png
      thumb-dog.jpg
      thumb-beach.png
      thumb-x.png
      thumb-forest.jpg
      thumb-city-at-night.png
    timeout: 300
  - name: Three run at a time, never more
    run: |
      cd /home/learner/lab/thumbs || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ./target/debug/thumbs 2>&1 >/dev/null | grep '^most at once'
    expect: "most at once: 3"
    timeout: 300
  - name: lib.rs is as it was
    run: |
      grep -c -F -e 'let now = RUNNING.fetch_add(1, Ordering::SeqCst) + 1;' -e 'MOST.fetch_max(now, Ordering::SeqCst);' -e 'tokio::time::sleep(Duration::from_millis(30 * name.len() as u64)).await;' -e 'RUNNING.fetch_sub(1, Ordering::SeqCst);' -e 'MOST.load(Ordering::SeqCst)' /home/learner/lab/thumbs/src/lib.rs
    expect: "5"
    timeout: 30
solution: |
  cd /home/learner/lab/thumbs
  cat > src/main.rs <<'RS'
  use futures::stream::{self, StreamExt};

  fn main() {
      let names = [
          "sunset.png",
          "cat.jpg",
          "mountain-view.png",
          "dog.jpg",
          "beach.png",
          "x.png",
          "forest.jpg",
          "city-at-night.png",
      ];
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let thumbs: Vec<String> = runtime.block_on(
          stream::iter(names)
              .map(|name| thumbs::thumbnail(name))
              .buffered(3)
              .collect(),
      );
      for thumb in &thumbs {
          println!("{thumb}");
      }
      eprintln!("most at once: {}", thumbs::most_at_once());
  }
  RS
  cargo run
```

```task
id: lazy-pages
title: Pages on demand
goal: |
  `~/lab/pages` reads a server's results a page at a time. `fetch_page`, in `src/api.rs`, fetches one page: pages 1 to 3 have three items each, and after them it returns `None`. It counts its calls. Don't change `api.rs`.

  Write `all_items` in `src/lib.rs`: a stream of every item on every page, in order, that fetches a page only when its reader wants one of its items. `main` reads the first four items, so `cargo run` prints

  ```
  ["item 1.1", "item 1.2", "item 1.3", "item 2.1"]
  ```

  and on stderr, `pages fetched: 2`. Read to its end, the stream gives all nine items.
hints:
  - "`stream::unfold(1, |page| async move { ... })` keeps the page number as its state; the async block returns `Some((item, page + 1))`, or `None` to end."
  - "Each page is a `Vec`: make the unfold's items streams with `stream::iter(items)`, and `flatten()` the stream of streams."
folder: /home/learner/lab/pages
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/pages/Cargo.toml ]; then
    pkg /home/learner/lab/pages
    cat > /home/learner/lab/pages/src/api.rs <<'RS'
  use std::sync::atomic::{AtomicUsize, Ordering};
  use std::time::Duration;

  static FETCHES: AtomicUsize = AtomicUsize::new(0);

  /// Pretends to fetch one page of results from a server: pages 1 to 3 have three items each,
  /// and there's no page after them.
  pub async fn fetch_page(page: u32) -> Option<Vec<String>> {
      FETCHES.fetch_add(1, Ordering::SeqCst);
      tokio::time::sleep(Duration::from_millis(50)).await;
      if page == 0 || page > 3 {
          return None;
      }
      Some((1..=3).map(|i| format!("item {page}.{i}")).collect())
  }

  /// How many pages have been fetched.
  pub fn fetches() -> usize {
      FETCHES.load(Ordering::SeqCst)
  }
  RS
    cat > /home/learner/lab/pages/src/lib.rs <<'RS'
  pub mod api;

  use futures::stream::{self, Stream};

  /// Every item on every page, in order, fetching each page only when one of its items is needed.
  pub fn all_items() -> impl Stream<Item = String> {
      stream::empty()
  }
  RS
    cat > /home/learner/lab/pages/src/main.rs <<'RS'
  use futures::stream::StreamExt;

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let first: Vec<String> = runtime.block_on(pages::all_items().take(4).collect());
      println!("{first:?}");
      eprintln!("pages fetched: {}", pages::api::fetches());
  }
  RS
  fi
checks:
  - name: cargo run prints the first four items
    run: |
      cd /home/learner/lab/pages || exit 1
      cargo run -q 2>/var/cache/sy-grade/pages.err || grep -m 1 -E '^error' /var/cache/sy-grade/pages.err
    expect: '["item 1.1", "item 1.2", "item 1.3", "item 2.1"]'
    timeout: 300
  - name: Four items fetch two pages
    run: |
      cd /home/learner/lab/pages || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ./target/debug/pages 2>&1 >/dev/null | grep '^pages fetched'
    expect: "pages fetched: 2"
    timeout: 300
  - name: Read to its end, the stream gives all nine items
    run: |
      # a test of the learner's library: the whole stream, in order
      d=/var/cache/sy-grade/pages
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/pages/src /home/learner/lab/pages/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/all.rs <<'RS'
      use futures::stream::StreamExt;

      #[test]
      fn every_item_in_order() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let all: Vec<String> = runtime.block_on(pages::all_items().collect());
          let want: Vec<String> = (1..=3).flat_map(|p| (1..=3).map(move |i| format!("item {p}.{i}"))).collect();
          assert_eq!(all, want);
      }
      RS
      if timeout 100 cargo test -q --test all >/dev/null 2>&1; then echo "all nine, in order"; else echo "the test fails"; fi
    expect: "all nine, in order"
    timeout: 300
  - name: api.rs is as it was
    run: |
      grep -c -F -e 'FETCHES.fetch_add(1, Ordering::SeqCst);' -e 'if page == 0 || page > 3 {' -e 'Some((1..=3).map(|i| format!("item {page}.{i}")).collect())' -e 'FETCHES.load(Ordering::SeqCst)' /home/learner/lab/pages/src/api.rs
    expect: "4"
    timeout: 30
solution: |
  cd /home/learner/lab/pages
  cat > src/lib.rs <<'RS'
  pub mod api;

  use futures::stream::{self, Stream, StreamExt};

  /// Every item on every page, in order, fetching each page only when one of its items is needed.
  pub fn all_items() -> impl Stream<Item = String> {
      stream::unfold(1, |page| async move {
          let items = api::fetch_page(page).await?;
          Some((stream::iter(items), page + 1))
      })
      .flatten()
  }
  RS
  cargo run
```
