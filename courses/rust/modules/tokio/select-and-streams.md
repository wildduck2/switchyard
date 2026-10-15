---
id: select-and-streams
title: "select! and streams"
summary: "Wait on several operations at once with `tokio::select!`: the first to finish wins, and the others are dropped, which is how async Rust cancels. Patterns, `else`, `biased;`, deadlines with `timeout`, tests that wait in paused time, and one operation resumed across many `select!`s. Then streams: `tokio-stream`'s `next`, adapters, two channels merged into one stream, and mini-redis's pub/sub as a stream you pin."
minutes: 60
objectives:
  - "Wait on several operations at once with `select!`, and know what happens to the branches that lose"
  - "Use patterns, `else`, `biased;` and preconditions in a `select!` loop"
  - "Put a deadline on an operation with `timeout` or a `sleep` branch, and test it in paused time"
  - "Resume one pinned operation across many `select!`s, and tell which operations are cancellation safe"
  - "Iterate, adapt and merge streams with `tokio-stream`, and pin a stream that isn't `Unpin`"
sources:
  - title: "Tokio tutorial, Select"
    url: https://tokio.rs/tokio/tutorial/select
  - title: "Tokio tutorial, Streams"
    url: https://tokio.rs/tokio/tutorial/streams
  - title: "tokio, Macro tokio::select"
    url: https://docs.rs/tokio/latest/tokio/macro.select.html
  - title: "tokio, Function tokio::time::timeout"
    url: https://docs.rs/tokio/latest/tokio/time/fn.timeout.html
  - title: "tokio, Function tokio::time::pause"
    url: https://docs.rs/tokio/latest/tokio/time/fn.pause.html
  - title: "tokio, Struct tokio::time::Interval"
    url: https://docs.rs/tokio/latest/tokio/time/struct.Interval.html
  - title: "tokio-stream, Trait tokio_stream::StreamExt"
    url: https://docs.rs/tokio-stream/latest/tokio_stream/trait.StreamExt.html
  - title: "tokio-stream, Struct tokio_stream::wrappers::ReceiverStream"
    url: https://docs.rs/tokio-stream/latest/tokio_stream/wrappers/struct.ReceiverStream.html
resources:
  - title: "Module std::pin"
    url: https://doc.rust-lang.org/std/pin/index.html
    kind: reference
    note: "What pinning is, and why a future that borrows from itself can't move."
  - title: "Tokio, Unit Testing"
    url: https://tokio.rs/tokio/topics/testing
    kind: guide
    note: "Paused time in tests, and `tokio_test::io::Builder` for faking a socket."
---

## select!

So far each lesson ran one operation at a time in a task, or spawned more tasks. From the `tokio::select!` docs: "Waits on multiple concurrent branches, returning when the first branch completes, cancelling the remaining branches."

The tutorial's first example, in `~/lab/tasks`: two oneshot channels, each sent on from its own task, and a `select!` on the two receivers:

```console runnable
$ cat src/main.rs
use tokio::sync::oneshot;

#[tokio::main]
async fn main() {
    let (tx1, rx1) = oneshot::channel();
    let (tx2, rx2) = oneshot::channel();

    tokio::spawn(async {
        let _ = tx1.send("one");
    });

    tokio::spawn(async {
        let _ = tx2.send("two");
    });

    tokio::select! {
        val = rx1 => {
            println!("rx1 completed first with {:?}", val);
        }
        val = rx2 => {
            println!("rx2 completed first with {:?}", val);
        }
    }
}
$ cargo run -q
rx1 completed first with Ok("one")
```

- Each branch is `val = rx1 => { ... }`: a pattern, `val`; a future, `rx1`; and the code to run with what it gave.
- `select!` awaited both receivers at once. `rx1` completed first this run, so its branch ran, with `Ok("one")`. Another run can print `rx2`: the two tasks race.
- The branch that didn't complete is dropped: here, the receiver `rx2`, with the value it never took.

## Cancellation

"With asynchronous Rust, cancellation is performed by dropping a future." A future only makes progress when it's polled; dropped, it never is again, and its state goes with it.

A dropped future can tell someone. "Tokio's `oneshot::Receiver` implements `Drop` by sending a closed notification to the `Sender` half." The sender can wait for that notification with `closed()`, and stop the work whose result nobody wants. Here, `some_operation` takes a second, and the task that runs it also selects on `tx1.closed()`:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::sync::oneshot;
use tokio::time::sleep;

async fn some_operation() -> String {
    // a second's work
    sleep(Duration::from_secs(1)).await;
    "the result".to_string()
}

#[tokio::main]
async fn main() {
    let (mut tx1, rx1) = oneshot::channel();
    let (tx2, rx2) = oneshot::channel();

    tokio::spawn(async move {
        // Select on the operation and the oneshot's
        // `closed()` notification.
        tokio::select! {
            val = some_operation() => {
                let _ = tx1.send(val);
            }
            _ = tx1.closed() => {
                // `some_operation()` is canceled, the
                // task completes and `tx1` is dropped.
                println!("rx1 is gone: some_operation() canceled");
            }
        }
    });

    tokio::spawn(async move {
        let _ = tx2.send("two");
    });

    tokio::select! {
        val = rx1 => {
            println!("rx1 completed first with {:?}", val);
        }
        val = rx2 => {
            println!("rx2 completed first with {:?}", val);
        }
    }

    // a moment for the other task to print, before main returns
    sleep(Duration::from_millis(100)).await;
}
$ cargo run -q
rx2 completed first with Ok("two")
rx1 is gone: some_operation() canceled
```

- `rx2` had its value at once; `rx1`'s would take a second. So main's `select!` ran the `rx2` branch, and dropped `rx1`.
- Dropping `rx1` completed `tx1.closed()` in the other task, whose own `select!` then dropped `some_operation()` in the middle of its sleep: its second of work never finished. That task printed `rx1 is gone`.
- The 100ms `sleep` at the end of main: when main returns, the runtime shuts down, and the other task could be dropped before it prints.

## Which branch goes first

When several branches are ready at once, only one runs. Which? Here both values are sent before the `select!` starts, and the program runs 20 times. `sort | uniq -c` counts each distinct line:

```console runnable
$ cat src/main.rs
use tokio::sync::oneshot;

#[tokio::main]
async fn main() {
    let (tx1, rx1) = oneshot::channel();
    let (tx2, rx2) = oneshot::channel();

    // both values are there before the select! starts
    tx1.send("one").unwrap();
    tx2.send("two").unwrap();

    tokio::select! {
        val = rx1 => println!("rx1 first with {val:?}"),
        val = rx2 => println!("rx2 first with {val:?}"),
    }
}
$ cargo run -q
rx2 first with Ok("two")
$ for i in $(seq 20); do ./target/debug/tasks; done | sort | uniq -c
     12 rx1 first with Ok("one")
      8 rx2 first with Ok("two")
```

- 12 runs took `rx1` and 8 took `rx2`, though `rx1` is written first and both were ready. "By default, select! randomly picks a branch to check first." The counts change from run to run.
- The reason: in a loop, a branch that's always ready would otherwise always win, and the branches after it would never be checked.

`biased;` at the top of the `select!` turns the random choice off:

```console runnable
$ sed -n '/select!/,/^    }/p' src/main.rs
    // both values are there before the select! starts
    tx1.send("one").unwrap();
    tx2.send("two").unwrap();

    tokio::select! {
        biased;

        val = rx1 => println!("rx1 first with {val:?}"),
        val = rx2 => println!("rx2 first with {val:?}"),
    }
$ for i in $(seq 20); do ./target/debug/tasks; done | sort | uniq -c
     20 rx1 first with Ok("one")
```

- 20 runs out of 20 took `rx1`. "This will cause select to poll the futures in the order they appear from top to bottom."
- The price: "It becomes your responsibility to ensure that the polling order of your futures is fair." A busy first branch starves the ones after it.

## Patterns, and else

Each branch has the form:

```text
<pattern> = <async expression> => <handler>,
```

The pattern can be any Rust pattern, not only a name. A loop over two mpsc channels, taking `Some(msg)` from each:

```console runnable
$ cat src/main.rs
use tokio::sync::mpsc;

#[tokio::main]
async fn main() {
    let (tx1, mut rx1) = mpsc::channel(128);
    let (tx2, mut rx2) = mpsc::channel(128);

    tokio::spawn(async move {
        tx1.send("one").await.unwrap();
        tx2.send("two").await.unwrap();
        tx1.send("three").await.unwrap();
        // the task ends, and drops tx1 and tx2: both channels close
    });

    loop {
        let msg = tokio::select! {
            Some(msg) = rx1.recv() => msg,
            Some(msg) = rx2.recv() => msg,
        };

        println!("Got {:?}", msg);
    }
}
$ cargo run -q
Got "two"
Got "one"
Got "three"

thread 'main' (354232) panicked at src/main.rs:16:19:
all branches are disabled and there is no else branch
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `Got "two"` came first: both channels had a message waiting, and the random choice took `rx2`'s.
- After `three`, the task ended and dropped both senders: both channels closed, and `recv()` returned `None` on each.
- `None` doesn't match `Some(msg)`, so the branch is disabled for that call of `select!`. With both branches disabled, `select!` had nothing left to wait for: "The select! macro panics if all branches are disabled and there is no provided else branch."
- `src/main.rs:16:19` is the `tokio::select!` line; `(354232)` is the thread's id.

An `else` branch runs when every branch is disabled:

```console runnable
$ sed -n '/loop {/,$p' src/main.rs
    loop {
        let msg = tokio::select! {
            Some(msg) = rx1.recv() => msg,
            Some(msg) = rx2.recv() => msg,
            else => break,
        };

        println!("Got {:?}", msg);
    }

    println!("All channels have been closed.");
}
$ cargo run -q
Got "two"
Got "one"
Got "three"
All channels have been closed.
```

- `else => break` left the loop once both channels had closed, and main went on to its last line.

## What select! returns

A `select!` is an expression: "The `tokio::select!` macro returns the result of the evaluated `<handler>` expression." In the loop above, `let msg = tokio::select! { ... }` took `msg` from whichever branch ran; `else => break` leaves the loop instead, so it needs no value. Every handler has to give the same type, `&str` here.

`?` works in both halves of a branch, with different reach. The tutorial's accept loop:

```rust
tokio::select! {
    res = async {
        loop {
            let (socket, _) = listener.accept().await?;
            tokio::spawn(async move { process(socket) });
        }

        // Help the rust type inferencer out
        Ok::<_, io::Error>(())
    } => {
        res?;
    }
    _ = rx => {
        println!("terminating accept loop");
    }
}
```

- The `?` on `accept()` is inside the async expression: an error ends that expression, and `res` is the `Err`.
- The `res?` is in the handler: it returns the error from the function the `select!` is in.

## Deadlines

From the docs of `tokio::time::timeout`: "Requires a Future to complete before the specified duration has elapsed." "If the future completes before the duration has elapsed, then the completed value is returned. Otherwise, an error is returned and the future is canceled." A `select!` with a `sleep` branch does the same. `slow_answer()` takes two seconds:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::time::{Instant, sleep, timeout};

async fn slow_answer() -> &'static str {
    sleep(Duration::from_secs(2)).await;
    "the answer"
}

#[tokio::main]
async fn main() {
    let start = Instant::now();
    match timeout(Duration::from_secs(1), slow_answer()).await {
        Ok(answer) => println!("timeout: {answer}"),
        Err(e) => println!(
            "timeout: {e} ({e:?}), after {:.1}s",
            start.elapsed().as_secs_f64()
        ),
    }

    let start = Instant::now();
    match timeout(Duration::from_secs(3), slow_answer()).await {
        Ok(answer) => println!(
            "timeout: {answer:?}, after {:.1}s",
            start.elapsed().as_secs_f64()
        ),
        Err(e) => println!("timeout: {e}"),
    }

    let start = Instant::now();
    tokio::select! {
        answer = slow_answer() => println!("select!: {answer}"),
        _ = sleep(Duration::from_secs(1)) => {
            println!("select!: no answer within 1s, after {:.1}s", start.elapsed().as_secs_f64());
        }
    }
}
$ cargo run -q
timeout: deadline has elapsed (Elapsed(())), after 1.0s
timeout: "the answer", after 2.0s
select!: no answer within 1s, after 1.0s
```

- With a 1s limit, `timeout` gave up after 1.0s, with `Err(Elapsed(()))`; its message is `deadline has elapsed`. The `slow_answer()` future was dropped mid-sleep.
- With a 3s limit, the answer came in 2.0s, as `Ok("the answer")`: `timeout` doesn't wait out its limit.
- The `select!` gave up after 1.0s too: the `sleep` branch completed first, and the other branch was dropped. A `select!` can wait on several things and a deadline at once, where `timeout` wraps one future.

## Paused time

A test for code like this waits for real: seconds per test. Tokio can pause its clock instead. `#[tokio::test(start_paused = true)]` starts a test with time paused, and "If time is paused and the runtime has no work to do, the clock is auto-advanced to the next pending timer." Two tests below `slow_answer` in `src/main.rs`, which check how long each call took on tokio's clock:

```console runnable
$ sed -n '/cfg(test)/,$p' src/main.rs
#[cfg(test)]
mod tests {
    use super::*;
    use tokio::time::Instant;

    #[tokio::test(start_paused = true)]
    async fn gives_up_after_a_second() {
        let start = Instant::now();
        let got = timeout(Duration::from_secs(1), slow_answer()).await;
        assert!(got.is_err());
        assert_eq!(start.elapsed(), Duration::from_secs(1));
    }

    #[tokio::test(start_paused = true)]
    async fn answers_within_three() {
        let start = Instant::now();
        let got = timeout(Duration::from_secs(3), slow_answer()).await;
        assert_eq!(got.unwrap(), "the answer");
        assert_eq!(start.elapsed(), Duration::from_secs(2));
    }
}
$ cargo test -q
error[E0599]: no method named `start_paused` found for struct `tokio::runtime::Builder` in the current scope
  --> src/main.rs:24:9
   |
24 |         assert_eq!(start.elapsed(), Duration::from_secs(1));
   |         ^^^^^^^^^ private field, not a method

error[E0599]: no method named `start_paused` found for struct `tokio::runtime::Builder` in the current scope
  --> src/main.rs:32:9
   |
32 |         assert_eq!(start.elapsed(), Duration::from_secs(2));
   |         ^^^^^^^^^ private field, not a method
```

- The tests didn't compile. `start_paused = true` makes the macro call `Builder::start_paused`, a method tokio has only with its `test-util` feature, which this package's `tokio` doesn't turn on.
- The spans are the macro's, not your code's: they point at the `assert_eq!` lines. `private field, not a method`: `Builder` has a field named `start_paused`, private to tokio.

The feature, for the tests only: a dev-dependency, which `cargo add --dev` adds:

```console runnable
$ cargo add --dev tokio@1.53.3 -F test-util
    Updating crates.io index
      Adding tokio v1.53.3 to dev-dependencies
             Features:
             + rt
             + sync
             + test-util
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
             - rt-multi-thread
             - schedule-latency
             - signal
             - signal-hook-registry
             - socket2
             - taskdump
             - tokio-macros
             - tracing
             - windows-sys
$ sed -n '/dev-dependencies/,$p' Cargo.toml
[dev-dependencies]
tokio = { version = "1.53.3", features = ["test-util"] }
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `[dev-dependencies]` are built for tests, examples and benchmarks, not for the program. The `+` features are on for this entry: `test-util` and the three it needs, `rt`, `sync` and `time`.
- The tests are built with one `tokio`, with the features of both entries: `full`, from `[dependencies]`, and `test-util`.
- The two tests waited 1 and 2 seconds on tokio's clock, and passed in `0.00s` of real time: each time nothing else could run, the clock jumped to the next timer. "Pausing time requires the current_thread Tokio runtime. This is the default runtime used by #[tokio::test]."
- `tokio::time::Instant` reads tokio's clock. `std::time::Instant` would still read the real one.

## Resuming an operation

A `select!` in a loop creates its futures each time round. To keep one operation going across many `select!`s, create it once, outside the loop, and select on a reference to it. The tutorial's example, with a sender that sends 1, 3, 2 and 4, 300ms apart; `action` takes a second:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::sleep;

async fn action(input: Option<i32>) -> Option<String> {
    // If the input is `None`, return `None`.
    let i = input?;
    // a second's work on i
    sleep(Duration::from_secs(1)).await;
    Some(format!("action({i}) finished"))
}

#[tokio::main]
async fn main() {
    let (tx, mut rx) = mpsc::channel(128);

    let mut done = false;
    let operation = action(None);
    tokio::pin!(operation);

    tokio::spawn(async move {
        for v in [1, 3, 2, 4] {
            tx.send(v).await.unwrap();
            sleep(Duration::from_millis(300)).await;
        }
    });

    loop {
        tokio::select! {
            res = &mut operation, if !done => {
                done = true;

                if let Some(v) = res {
                    println!("GOT = {}", v);
                    return;
                }
            }
            Some(v) = rx.recv() => {
                println!("received {v}");
                if v % 2 == 0 {
                    // `.set` is a method on `Pin`.
                    operation.set(action(Some(v)));
                    done = false;
                }
            }
        }
    }
}
$ cargo run -q
received 1
received 3
received 2
received 4
GOT = action(4) finished
```

- `action(None)` is called once, before the loop, without `.await`: that only creates the future. `tokio::pin!(operation)` pins it where it is, and `&mut operation` lets every `select!` poll the same future, instead of taking it.
- On the first loop, `action(None)` completed at once, with `None` (`input?`). `done` became `true`, and nothing was printed.
- `, if !done` is a precondition: false, and the branch is disabled for that call. "The provided <async expression> is still evaluated but the resulting future is never polled."
- 1 and 3 are odd: nothing to do. 2 is even: `operation.set(action(Some(2)))` replaced the finished future with a new one, and `done = false` enabled its branch.
- 4 came 300ms later, while `action(2)` slept: `set` dropped `action(2)`, canceling it, and started `action(4)`. A second after that, `GOT = action(4) finished`.
- Both handlers assign `done`. Two branches can't both mutably borrow it in their futures, but handlers can: "`select!` guarantees that only a single `<handler>` runs."

### Without the precondition

With `, if !done` taken out:

```console runnable
$ grep -n 'res = ' src/main.rs
30:            res = &mut operation => {
$ cargo run -q
warning: variable `done` is assigned to, but never used
  --> src/main.rs:17:9
   |
17 |     let mut done = false;
   |         ^^^^^^^^
   |
   = note: consider using `_done` instead
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `done` is never read
  --> src/main.rs:31:17
   |
31 |                 done = true;
   |                 ^^^^^^^^^^^ this value is reassigned later and never used
...
43 |                     done = false;
   |                     ------------ `done` is overwritten here before the previous value is read
   |
   = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `done` is never read
  --> src/main.rs:43:21
   |
43 |                     done = false;
   |                     ^^^^^^^^^^^^
   |
   = help: maybe it is overwritten before being read?


thread 'main' (354708) panicked at src/main.rs:5:55:
`async fn` resumed after completion
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `done` is now assigned, never read, and the compiler warns three times.
- On the second loop, the `select!` polled `operation` again, though `action(None)` had completed on the first. `5:55` is the `{` that opens `action`'s body. An `async fn`'s future can't be polled after it completes; `.await` takes the future, so that never comes up. A reference keeps it around.

### Without pin!

With `tokio::pin!(operation)` commented out, and `operation` made `mut`:

```console runnable
$ sed -n '/let mut done/,/pin!/p' src/main.rs
    let mut done = false;
    let mut operation = action(None);
    // tokio::pin!(operation);
$ cargo build -q
error[E0277]: `{async fn body of action()}` cannot be unpinned
  --> src/main.rs:29:9
   |
 5 |   async fn action(input: Option<i32>) -> Option<String> {
   |                                          -------------- within this `impl Future<Output = Option<String>>`
...
29 | /         tokio::select! {
30 | |             res = &mut operation, if !done => {
31 | |                 done = true;
...  |
46 | |         }
   | |         ^
   | |         |
   | |_________within `impl Future<Output = Option<String>>`, the trait `Unpin` is not implemented for `{async fn body of action()}`
   |           required by a bound introduced by this call
   |
   = note: consider using the `pin!` macro
           consider using `Box::pin` if you need to access the pinned value outside of the current scope
note: required because it appears within the type `impl Future<Output = Option<String>>`
  --> src/main.rs:5:40
   |
 5 | async fn action(input: Option<i32>) -> Option<String> {
   |                                        ^^^^^^^^^^^^^^
   = note: required for `&mut impl Future<Output = Option<String>>` to implement `Future`
   = note: required for `&mut impl Future<Output = Option<String>>` to implement `IntoFuture`
   = note: this error originates in the macro `$crate::select` which comes from the expansion of the macro `tokio::select` (in Nightly builds, run with -Z macro-backtrace for more info)

error[E0599]: no method named `set` found for opaque type `impl Future<Output = Option<String>>` in the current scope
  --> src/main.rs:42:31
   |
42 |                     operation.set(action(Some(v)));
   |                               ^^^ method not found in `impl Future<Output = Option<String>>`
```

- `&mut operation` is a future only if `operation`'s type is `Unpin`: free to move in memory between polls. An `async fn`'s future isn't: it can hold references into itself. Hence the tutorial's rule: "to `.await` a reference, the value being referenced must be pinned or implement `Unpin`."
- `pin!` pins the future in place and makes `operation` a `Pin<&mut ...>`, which is `Unpin`. `set` is a method of `Pin`: unpinned, there's no `set`.

## Cancellation safety

A `select!` in a loop drops the losing branches' futures each time round, and creates them again the next. That's harmless for `rx.recv()`: dropped before a message arrives, it took nothing. But a future that had done part of its work loses that part. "Cancellation safety can be defined in the following way: If you have a future that has not yet completed, then it must be a no-op to drop that future and recreate it."

The `select!` docs list:

- Cancellation safe: `mpsc::Receiver::recv`, `broadcast::Receiver::recv`, `watch::Receiver::changed`, `TcpListener::accept`, `AsyncReadExt::read` and `read_buf`, `AsyncWriteExt::write` and `write_buf`, `StreamExt::next`.
- Not safe, and can lose data: `read_exact`, `read_to_end`, `read_to_string` and `write_all`. A `read_exact` that read half its bytes before it was dropped has taken them from the socket, and nobody has them.
- Not safe because they wait in a queue: `Mutex::lock`, `RwLock::read` and `write`, `Semaphore::acquire`, `Notify::notified`. Dropped, the waiter loses its place.
- `Interval::tick`: "This method is cancel safe. If tick is used as a branch in tokio::select! and another branch completes first, then no tick has been consumed."

For an operation that isn't safe, resume it instead: create it once, pin it, and select on `&mut` it. "Be aware that cancelling something that is not cancellation safe is not necessarily wrong." Dropping a half-done read is fine when the program is shutting down.

## Per-task concurrency

`select!` and `tokio::spawn` both run operations concurrently, in different ways. A spawned task is scheduled on its own, maybe on another thread, so it has to own its data. A `select!`'s branches all run in the task that runs the `select!`: "By running all async expressions on the current task, the expressions are able to run concurrently but not in parallel." So they can borrow, as `&mut operation` did: "Each branch's async expression may borrow data and operate concurrently." But a branch that blocks the thread blocks them all.

## Streams

"A stream is an asynchronous series of values." It's the async `Iterator`: the `Stream` trait. Tokio's helpers for streams are in a crate of their own, `tokio-stream`. In `~/lab/tasks`:

```console runnable
$ cargo add tokio-stream@0.1.19
    Updating crates.io index
      Adding tokio-stream v0.1.19 to dependencies
             Features:
             + time
             - fs
             - full
             - io-util
             - net
             - rt
             - signal
             - sync
             - tokio-util
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
      Adding futures-core v0.3.34
      Adding tokio-stream v0.1.19
```

- `tokio-stream`'s one default feature is `time`; the others add wrappers for more of tokio's types.
- It brought `futures-core`, where the `Stream` trait itself is: `tokio-stream` re-exports it.

"Currently, the Rust programming language does not support async `for` loops." A `while let` on `next()` does it instead:

```console runnable
$ cat src/main.rs
use tokio_stream::StreamExt;

#[tokio::main]
async fn main() {
    let mut stream = tokio_stream::iter(&[1, 2, 3]);

    while let Some(v) = stream.next().await {
        println!("GOT = {:?}", v);
    }
}
$ cargo run -q
GOT = 1
GOT = 2
GOT = 3
```

- `tokio_stream::iter` turns an iterator into a stream that always has its next value ready.
- `next()` comes from the `StreamExt` trait, which the `use` brings in. "Like iterators, the `next()` method returns `Option<T>` where `T` is the stream's value type. Receiving `None` indicates that stream iteration is terminated."

## Adapters

`StreamExt` has adapters like `Iterator`'s: `filter`, `map`, `take`, and more. Each takes a stream and returns another. `collect` gathers what's left into a `Vec`. The same three, in two orders, on the numbers 1 to 10:

```console runnable
$ cat src/main.rs
use tokio_stream::StreamExt;

#[tokio::main]
async fn main() {
    let first: Vec<i32> = tokio_stream::iter(1..=10)
        .filter(|n| n % 2 == 0)
        .map(|n| n * 10)
        .take(3)
        .collect()
        .await;
    println!("filter, map, take: {first:?}");

    let second: Vec<i32> = tokio_stream::iter(1..=10)
        .take(3)
        .filter(|n| n % 2 == 0)
        .map(|n| n * 10)
        .collect()
        .await;
    println!("take, filter, map: {second:?}");
}
$ cargo run -q
filter, map, take: [20, 40, 60]
take, filter, map: [20]
```

- `filter`, `map`, `take`: the even numbers, times 10, and the first three of those: `[20, 40, 60]`.
- `take`, `filter`, `map`: the first three numbers, 1, 2 and 3, and the even one among them: `[20]`.
- "Note that the order in which adapters are applied matters. Calling `filter` first then `take` is different than calling `take` then `filter`."

## Two channels, one stream

`ReceiverStream` is "A wrapper around tokio::sync::mpsc::Receiver that implements Stream." `merge` will "Combine two streams into one by interleaving the output of both as it is produced." The two-channel loop from `select!`, as a stream:

```console runnable
$ cat src/main.rs
use tokio::sync::mpsc;
use tokio_stream::StreamExt;
use tokio_stream::wrappers::ReceiverStream;

#[tokio::main]
async fn main() {
    let (tx1, rx1) = mpsc::channel(128);
    let (tx2, rx2) = mpsc::channel(128);

    tokio::spawn(async move {
        tx1.send("one").await.unwrap();
        tx2.send("two").await.unwrap();
        tx1.send("three").await.unwrap();
    });

    // one stream of both channels' messages, which ends when both have closed
    let mut messages = ReceiverStream::new(rx1).merge(ReceiverStream::new(rx2));

    while let Some(msg) = messages.next().await {
        println!("Got {:?}", msg);
    }

    println!("All channels have been closed.");
}
$ cargo run -q
Got "two"
Got "one"
Got "three"
All channels have been closed.
```

- The same messages as the `select!` loop, with no `else`: "The merged stream completes once both source streams complete." `next()` returned `None` then, and the loop ended.
- `Got "two"` came first this run. The order depends on when each message arrived, and "If both source streams provide values simultaneously, the merge stream alternates between them."

## Pub/sub as a stream

mini-redis has pub/sub: a client subscribes to a channel, and gets each message published on it. Its `Subscriber` has `into_stream()`: "This consumes the `Subscriber`, returning a stream that yields messages as they arrive."

In `~/lab/my-redis`, with `mini-redis-server` running in another terminal, on its default port, 6379. `examples/numbers.rs` subscribes to `numbers`, then spawns a task that publishes six messages to it:

```console runnable
$ cargo add tokio-stream@0.1.19
    Updating crates.io index
      Adding tokio-stream v0.1.19 to dependencies
             Features:
             + time
             - fs
             - full
             - io-util
             - net
             - rt
             - signal
             - sync
             - tokio-util
$ cat examples/numbers.rs
use mini_redis::client;
use tokio_stream::StreamExt;

async fn publish() -> mini_redis::Result<()> {
    let mut client = client::connect("127.0.0.1:6379").await?;

    // Publish some data
    client.publish("numbers", "1".into()).await?;
    client.publish("numbers", "two".into()).await?;
    client.publish("numbers", "3".into()).await?;
    client.publish("numbers", "four".into()).await?;
    client.publish("numbers", "five".into()).await?;
    client.publish("numbers", "6".into()).await?;
    Ok(())
}

#[tokio::main]
async fn main() -> mini_redis::Result<()> {
    let client = client::connect("127.0.0.1:6379").await?;
    let subscriber = client.subscribe(vec!["numbers".to_string()]).await?;

    // subscribed first, then published: no message goes out before the subscription
    tokio::spawn(async { publish().await });

    let messages = subscriber.into_stream();

    tokio::pin!(messages);

    while let Some(msg) = messages.next().await {
        println!("got = {:?}", msg);
    }

    println!("DONE");

    Ok(())
}
$ timeout 5 cargo run -q --example numbers; echo "exit status: $?"
got = Ok(Message { channel: "numbers", content: b"1" })
got = Ok(Message { channel: "numbers", content: b"two" })
got = Ok(Message { channel: "numbers", content: b"3" })
got = Ok(Message { channel: "numbers", content: b"four" })
got = Ok(Message { channel: "numbers", content: b"five" })
got = Ok(Message { channel: "numbers", content: b"6" })
exit status: 124
```

- It subscribes before it spawns the publisher. The tutorial spawns first, and a message published before the subscription goes to nobody.
- Each item is a `Result<Message>`: the channel's name, and the message's `content`, as bytes.
- `timeout` stopped it: exit status 124. "A subscription to a Mini-Redis channel stays active as long as the server is active." The stream doesn't end, and neither does the loop.

`take(3)` ends the stream after three messages:

```console runnable
$ sed -n '/let messages/,/;/p' examples/numbers.rs
    let messages = subscriber
        .into_stream()
        .take(3);
$ timeout 5 cargo run -q --example numbers
got = Ok(Message { channel: "numbers", content: b"1" })
got = Ok(Message { channel: "numbers", content: b"two" })
got = Ok(Message { channel: "numbers", content: b"3" })
DONE
```

- Three messages, then `next()` returned `None`, and the program printed `DONE` and ended.

`filter` keeps the one-digit numbers, and `map` takes the `content` out of each: `filter` let only `Ok`s through, so the `unwrap()` can't fail:

```console runnable
$ sed -n '/let messages/,/;/p' examples/numbers.rs
    let messages = subscriber
        .into_stream()
        .filter(|msg| match msg {
            Ok(msg) if msg.content.len() == 1 => true,
            _ => false,
        })
        .map(|msg| msg.unwrap().content)
        .take(3);
$ timeout 5 cargo run -q --example numbers
got = b"1"
got = b"3"
got = b"6"
DONE
```

- `two`, `four` and `five` were filtered out, and `take(3)` stopped after `6`. `filter_map` could do both steps in one.

## Pinning a stream

`next()` needs the stream to be `Unpin`, as `&mut operation` did. `tokio::pin!(messages)` is what makes it so. Commented out:

```console runnable
$ grep -n -E 'let mut messages|pin!' examples/numbers.rs
25:    let mut messages = subscriber
34:    // tokio::pin!(messages);
$ cargo build -q --example numbers
error[E0277]: `{async block@Subscriber::into_stream::{closure#0}}` cannot be unpinned
    --> examples/numbers.rs:36:36
     |
  36 |     while let Some(msg) = messages.next().await {
     |                                    ^^^^ unsatisfied trait bound
     |
     = help: within `__Origin<'_, Result<Message, Box<dyn Error + Send + Sync>>, _>`, the trait `Unpin` is not implemented for `{async block@Subscriber::into_stream::{closure#0}}`
     = note: consider using the `pin!` macro
             consider using `Box::pin` if you need to access the pinned value outside of the current scope
…
note: required by a bound in `tokio_stream::StreamExt::next`
    --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-stream-0.1.19/src/stream_ext.rs:146:15
     |
 144 |     fn next(&mut self) -> Next<'_, Self>
     |        ---- required by a bound in this associated function
 145 |     where
 146 |         Self: Unpin,
     |               ^^^^^ required by this bound in `StreamExt::next`
…

error[E0277]: `{async block@Subscriber::into_stream::{closure#0}}` cannot be unpinned
    --> examples/numbers.rs:36:43
     |
…
```

- `into_stream()` builds its stream from an `async` block, which isn't `Unpin`; `Filter`, `Map` and `Take` are `Unpin` only if what they wrap is. The `…` lines stand for the notes cut here, which walk that chain one wrapper at a time.
- The bound is on `next` itself: `Self: Unpin`. The second error is the same, for the `.await`.
- The `iter` and `ReceiverStream` streams needed no `pin!`: they are `Unpin`. "If you hit an error message like this, try pinning the value!"

## The Stream trait

`Stream` is much like `Future`:

```rust
use std::pin::Pin;
use std::task::{Context, Poll};

pub trait Stream {
    type Item;

    fn poll_next(
        self: Pin<&mut Self>,
        cx: &mut Context<'_>
    ) -> Poll<Option<Self::Item>>;

    fn size_hint(&self) -> (usize, Option<usize>) {
        (0, None)
    }
}
```

"The `Stream::poll_next()` function is much like `Future::poll`, except it can be called repeatedly to receive many values from the stream." `Pending` means no value yet, and the waker is called when there is one; `Ready(Some(v))` is a value; `Ready(None)` is the end.

## Check yourself

```quiz
id: losing-branch
question: "A `select!` waits on `rx1` and `rx2`, two oneshot receivers, and `rx2` completes first. What happens to `rx1`?"
options:
  - text: "It's dropped, and its sender's `closed()` completes"
    correct: true
  - text: "It keeps waiting, and the next `select!` gets its value"
    why: "The losing branches are dropped. The other task printed `rx1 is gone`."
  - text: "Its branch runs too, after `rx2`'s"
    why: "Only one branch runs: the first to complete with a value that matches its pattern."
explain: "\"With asynchronous Rust, cancellation is performed by dropping a future.\""
```

```quiz
id: both-ready
question: "Both receivers already hold a value when `select!` starts, without `biased;`. Which branch runs?"
options:
  - text: "Either one: `select!` picks a branch to check first at random"
    correct: true
  - text: "The first one written"
    why: "That's `biased;`. Without it, 20 runs took `rx1` 12 times and `rx2` 8 times."
  - text: "Both, one after the other"
    why: "One branch runs. The other's value stays in its channel."
explain: "\"By default, select! randomly picks a branch to check first.\""
```

```quiz
id: no-else
question: "A `select!` loop takes `Some(msg) = rx1.recv()` and `Some(msg) = rx2.recv()`, with no `else`. Both channels close. What happens?"
options:
  - text: "It panics: every branch is disabled, and there's no `else`"
    correct: true
  - text: "The loop ends"
    why: "Nothing ends it: that's what `else => break` is for."
  - text: "It waits forever"
    why: "A closed channel's `recv()` returns `None` at once. `None` doesn't match, and the branch is disabled."
explain: "`all branches are disabled and there is no else branch`, at the `select!` line."
```

```quiz
id: timeout-drop
question: "`timeout(Duration::from_secs(1), slow_answer())`, where `slow_answer` takes 2 seconds. What happens?"
options:
  - text: "After 1 second it returns `Err(Elapsed)`, and `slow_answer`'s future is dropped"
    correct: true
  - text: "After 2 seconds it returns `Err(Elapsed)`"
    why: "It doesn't wait for the future: `after 1.0s`."
  - text: "After 1 second it returns `Err`, and `slow_answer` finishes in the background"
    why: "\"Otherwise, an error is returned and the future is canceled.\""
explain: "With a 3s limit, the same call returned `Ok(\"the answer\")` after 2.0s."
```

```quiz
id: paused-clock
question: "The two paused tests wait 1 and 2 seconds. Why did they finish in `0.00s`?"
options:
  - text: "With time paused, the clock jumps to the next timer whenever the runtime has nothing else to do"
    correct: true
  - text: "Paused time skips every `sleep`"
    why: "The sleeps still happen, on tokio's clock: the tests checked `elapsed()` was 1s and 2s."
  - text: "`cargo test` runs tests in parallel"
    why: "That would take 2 seconds, not 0.00."
explain: "\"If time is paused and the runtime has no work to do, the clock is auto-advanced to the next pending timer.\""
```

```quiz
id: precondition
question: "In the resume example, why does the `&mut operation` branch need `, if !done`?"
options:
  - text: "Once `operation` completes, polling it again panics: `async fn` resumed after completion"
    correct: true
  - text: "Without it, `operation` would run twice"
    why: "It can't run again: the second poll panicked."
  - text: "`select!` requires a precondition on a reference"
    why: "It compiled without it, and panicked when it ran."
explain: "A reference keeps the completed future around, so the loop has to stop polling it."
```

```quiz
id: cancel-safe
question: "Which can lose data as a branch of a `select!` in a loop?"
options:
  - text: "`read_exact`: dropped halfway, the bytes it read are gone"
    correct: true
  - text: "`mpsc::Receiver::recv`"
    why: "It's cancellation safe: dropped before a message arrives, it took nothing."
  - text: "`Interval::tick`"
    why: "\"This method is cancel safe.\""
explain: "\"If you have a future that has not yet completed, then it must be a no-op to drop that future and recreate it.\""
```

```quiz
id: adapter-order
question: "`iter(1..=10).take(3).filter(|n| n % 2 == 0).map(|n| n * 10)`, collected. What do you get?"
options:
  - text: "`[20]`"
    correct: true
  - text: "`[20, 40, 60]`"
    why: "That's `filter` and `map` before `take`."
  - text: "`[10, 20, 30]`"
    why: "`filter` dropped the odd ones of the three."
explain: "`take(3)` keeps 1, 2 and 3; of those, only 2 is even."
```

```quiz
id: pin-stream
question: "Why does `examples/numbers.rs` need `tokio::pin!(messages)`?"
options:
  - text: "`next()` needs an `Unpin` stream, and `into_stream()`'s isn't: it's built from an `async` block"
    correct: true
  - text: "Every stream must be pinned before `next()`"
    why: "`iter` and `ReceiverStream` worked without `pin!`: they're `Unpin`."
  - text: "So the subscription stays open"
    why: "Without it, the program didn't compile."
explain: "`required by a bound in tokio_stream::StreamExt::next`: `Self: Unpin`."
```

```command
id: add-tokio-stream
question: "Add `tokio-stream`, version 0.1.19, to the package's dependencies."
accept: ["cargo add tokio-stream@0.1.19"]
pattern: '^cargo add tokio-stream@0\.1\.19$'
placeholder: cargo add …
```

```command
id: add-test-util
question: "Add `tokio` 1.53.3, with its `test-util` feature, as a dev-dependency."
accept: ["cargo add --dev tokio@1.53.3 -F test-util"]
pattern: '^cargo add (--dev tokio@1\.53\.3 (-F|--features)[ =]test-util|tokio@1\.53\.3 --dev (-F|--features)[ =]test-util|tokio@1\.53\.3 (-F|--features)[ =]test-util --dev)$'
placeholder: cargo add --dev …
```

## Practice

```task
id: deadline
title: A lookup with a deadline
goal: |
  `~/lab/deadline` has a slow `lookup`, in `src/lib.rs`: `fast` answers in 1 second, `slow` in 5, any other key in 2. `lookup_within(key, limit)` should give the value, or `None` if the lookup takes longer than `limit`. It waits for the lookup however long it takes, and `cargo run` prints:

  ```
  fast: Some("value of fast"), after 1s
  slow: Some("value of slow"), after 5s
  ```

  Make it give up at the limit, dropping the lookup. `cargo run` then prints:

  ```
  fast: Some("value of fast"), after 1s
  slow: None, after 2s
  ```

  A test also checks each call's time, in paused time.
hints:
  - "`tokio::time::timeout(limit, lookup(key))` gives `Ok(value)` or `Err(Elapsed)`."
  - "`Result::ok()` turns `Ok(v)` into `Some(v)` and an `Err` into `None`."
folder: /home/learner/lab/deadline
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/deadline/Cargo.toml ]; then
    pkg /home/learner/lab/deadline
    cat > /home/learner/lab/deadline/src/lib.rs <<'RS'
  use std::time::Duration;
  use tokio::time::sleep;

  /// A slow lookup: each key takes its own time to answer.
  pub async fn lookup(key: &str) -> String {
      let secs = match key {
          "fast" => 1,
          "slow" => 5,
          _ => 2,
      };
      sleep(Duration::from_secs(secs)).await;
      format!("value of {key}")
  }

  /// The value of `key`, or None if the lookup takes longer than `limit`.
  pub async fn lookup_within(key: &str, limit: Duration) -> Option<String> {
      // waits for the lookup, however long it takes
      let _ = limit;
      Some(lookup(key).await)
  }
  RS
    cat > /home/learner/lab/deadline/src/main.rs <<'RS'
  use deadline::lookup_within;
  use std::time::Duration;
  use tokio::time::Instant;

  #[tokio::main]
  async fn main() {
      for key in ["fast", "slow"] {
          let start = Instant::now();
          let value = lookup_within(key, Duration::from_secs(2)).await;
          println!("{key}: {value:?}, after {}s", start.elapsed().as_secs());
      }
  }
  RS
  fi
checks:
  - name: cargo run gives up on slow at 2s
    run: |
      cd /home/learner/lab/deadline || exit 1
      cargo build -q 2>/var/cache/sy-grade/deadline.err || { grep -m 1 -E '^error' /var/cache/sy-grade/deadline.err; exit 0; }
      timeout 20 ./target/debug/deadline 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 20s"
    expect: |
      fast: Some("value of fast"), after 1s
      slow: None, after 2s
    timeout: 300
  - name: each call's value and time, in paused time
    run: |
      d=/var/cache/sy-grade/deadline
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/deadline/src /home/learner/lab/deadline/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/deadline.rs <<'RS'
      use deadline::lookup_within;
      use std::time::Duration;
      use tokio::time::Instant;

      async fn timed(key: &str, limit: u64) -> (Option<String>, Duration) {
          let start = Instant::now();
          let value = lookup_within(key, Duration::from_secs(limit)).await;
          (value, start.elapsed())
      }

      #[tokio::test(start_paused = true)]
      async fn answers_in_time_and_gives_up_at_the_limit() {
          let secs = Duration::from_secs;
          assert_eq!(timed("fast", 2).await, (Some("value of fast".to_string()), secs(1)));
          assert_eq!(timed("other", 3).await, (Some("value of other".to_string()), secs(2)));
          assert_eq!(timed("slow", 2).await, (None, secs(2)));
          assert_eq!(timed("slow", 4).await, (None, secs(4)));
      }
      RS
      if timeout 100 cargo test -q --test deadline >/dev/null 2>&1; then echo "on time, and given up at the limit"; else echo "the test fails"; fi
    expect: "on time, and given up at the limit"
    timeout: 300
solution: |
  cd /home/learner/lab/deadline
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    // waits for the lookup, however long it takes
      let _ = limit;
      Some(lookup(key).await)""", """    // the lookup, dropped if it hasn't answered by the limit
      tokio::time::timeout(limit, lookup(key)).await.ok()""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: stop-ticker
title: Stop between ticks
goal: |
  `~/lab/stop-ticker` has `count_ticks`, in `src/lib.rs`: it counts the ticks of an `interval` until a oneshot `stop` gets its value, and returns the count. But it looks at `stop` only after each tick. `cargo run` ticks every second and sends the stop at 3.5s, and `count_ticks` returns at the next tick:

  ```
  4 ticks, stopped after 4.0s
  ```

  Make it return as soon as the stop comes, between ticks. `cargo run` then prints:

  ```
  4 ticks, stopped after 3.5s
  ```

  A test also stops it at other times, in paused time.
hints:
  - "A `select!` in the loop, with a branch for the tick and one for the stop."
  - "`stop` is used in every loop: select on `&mut stop`, not `stop`. A `oneshot::Receiver` is `Unpin`, so `&mut stop` is a future."
  - "`Interval::tick` is cancel safe: a tick branch that loses consumes no tick."
folder: /home/learner/lab/stop-ticker
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/stop-ticker/Cargo.toml ]; then
    pkg /home/learner/lab/stop-ticker
    cat > /home/learner/lab/stop-ticker/src/lib.rs <<'RS'
  use std::time::Duration;
  use tokio::sync::oneshot;
  use tokio::time::interval;

  /// Counts the ticks of an interval of `period` until `stop` gets its value, and returns the count.
  pub async fn count_ticks(period: Duration, mut stop: oneshot::Receiver<()>) -> u32 {
      let mut ticks = interval(period);
      let mut count = 0;
      loop {
          ticks.tick().await;
          // the stop, looked at once a tick
          if stop.try_recv().is_ok() {
              return count;
          }
          count += 1;
      }
  }
  RS
    cat > /home/learner/lab/stop-ticker/src/main.rs <<'RS'
  use std::time::Duration;
  use stop_ticker::count_ticks;
  use tokio::sync::oneshot;
  use tokio::time::{Instant, sleep};

  #[tokio::main]
  async fn main() {
      let (stop, stopped) = oneshot::channel();
      tokio::spawn(async move {
          sleep(Duration::from_millis(3500)).await;
          let _ = stop.send(());
      });

      let start = Instant::now();
      let count = count_ticks(Duration::from_secs(1), stopped).await;
      println!("{count} ticks, stopped after {:.1}s", start.elapsed().as_secs_f64());
  }
  RS
  fi
checks:
  - name: cargo run stops at 3.5s
    run: |
      # the time is real, so anything up to 3.8s counts as 3.5
      cd /home/learner/lab/stop-ticker || exit 1
      cargo build -q 2>/var/cache/sy-grade/stop-ticker.err || { grep -m 1 -E '^error' /var/cache/sy-grade/stop-ticker.err; exit 0; }
      out=$(timeout 10 ./target/debug/stop-ticker 2>&1)
      s=$?
      printf '%s\n' "$out" | sed -E 's/after 3\.[5-8]s$/after 3.5s/'
      [ $s -ne 124 ] || echo "it didn't finish within 10s"
    expect: "4 ticks, stopped after 3.5s"
    timeout: 300
  - name: stops at the stop, in paused time
    run: |
      d=/var/cache/sy-grade/stop-ticker
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/stop-ticker/src /home/learner/lab/stop-ticker/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/stop.rs <<'RS'
      use std::time::Duration;
      use stop_ticker::count_ticks;
      use tokio::sync::oneshot;
      use tokio::time::{Instant, sleep, timeout};

      // ticks every period_ms, with the stop sent at stop_ms: the count, and when it returned
      async fn stop_at(period_ms: u64, stop_ms: u64) -> (u32, Duration) {
          let (stop, stopped) = oneshot::channel();
          tokio::spawn(async move {
              sleep(Duration::from_millis(stop_ms)).await;
              let _ = stop.send(());
          });
          let start = Instant::now();
          let ticks = count_ticks(Duration::from_millis(period_ms), stopped);
          let count = timeout(Duration::from_secs(600), ticks).await.expect("count_ticks never returned");
          (count, start.elapsed())
      }

      #[tokio::test(start_paused = true)]
      async fn stops_at_the_stop() {
          let ms = Duration::from_millis;
          assert_eq!(stop_at(1000, 3500).await, (4, ms(3500)));
          assert_eq!(stop_at(1000, 500).await, (1, ms(500)));
          assert_eq!(stop_at(5000, 12000).await, (3, ms(12000)));
      }
      RS
      if timeout 100 cargo test -q --test stop >/dev/null 2>&1; then echo "stopped at the stop"; else echo "the test fails"; fi
    expect: "stopped at the stop"
    timeout: 300
solution: |
  cd /home/learner/lab/stop-ticker
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        ticks.tick().await;
          // the stop, looked at once a tick
          if stop.try_recv().is_ok() {
              return count;
          }
          count += 1;""", """        tokio::select! {
              _ = ticks.tick() => count += 1,
              // the stop, as soon as it comes
              _ = &mut stop => return count,
          }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: first-errors
title: The first errors in a stream
goal: |
  `~/lab/first-errors` has `first_errors`, in `src/lib.rs`: from a stream of log lines, it should collect the first `n` lines that start with `ERROR `, without that prefix. But it takes `n` lines first, and keeps the errors among them. `cargo run` asks for 3 from a log of 8 lines, and gets one:

  ```
  disk full
  ```

  Make it give the first `n` errors, and return as soon as it has them. `cargo run` then prints:

  ```
  disk full
  disk still full
  shutting down
  ```

  A test also gives it a stream that never ends.
hints:
  - "Adapters apply in order: keep the errors first, then take `n` of them."
  - "Don't collect the whole stream first: a stream that never ends never gets collected."
folder: /home/learner/lab/first-errors
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/first-errors/Cargo.toml ]; then
    pkg /home/learner/lab/first-errors 'tokio-stream = "0.1.19"'
    cat > /home/learner/lab/first-errors/src/lib.rs <<'RS'
  use tokio_stream::{Stream, StreamExt};

  /// The first `n` lines that start with "ERROR ", without that prefix, in order.
  pub async fn first_errors<S>(lines: S, n: usize) -> Vec<String>
  where
      S: Stream<Item = String>,
  {
      lines
          .take(n)
          .filter(|line| line.starts_with("ERROR "))
          .map(|line| line["ERROR ".len()..].to_string())
          .collect()
          .await
  }
  RS
    cat > /home/learner/lab/first-errors/src/main.rs <<'RS'
  use first_errors::first_errors;

  #[tokio::main]
  async fn main() {
      let log = [
          "INFO starting",
          "ERROR disk full",
          "INFO retrying",
          "WARN disk slow",
          "ERROR disk still full",
          "INFO giving up",
          "ERROR shutting down",
          "ERROR one too many",
      ];
      let lines = tokio_stream::iter(log.map(String::from));

      for error in first_errors(lines, 3).await {
          println!("{error}");
      }
  }
  RS
  fi
checks:
  - name: cargo run prints the first three errors
    run: |
      cd /home/learner/lab/first-errors || exit 1
      cargo build -q 2>/var/cache/sy-grade/first-errors.err || { grep -m 1 -E '^error' /var/cache/sy-grade/first-errors.err; exit 0; }
      timeout 10 ./target/debug/first-errors 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 10s"
    expect: |
      disk full
      disk still full
      shutting down
    timeout: 300
  - name: fewer errors than asked for, and a stream that never ends
    run: |
      # paused time: a first_errors that waits for lines that never come fails the timeout at once
      d=/var/cache/sy-grade/first-errors
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/first-errors/src /home/learner/lab/first-errors/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/errors.rs <<'RS'
      use first_errors::first_errors;
      use std::time::Duration;
      use tokio::time::timeout;
      use tokio_stream::{Stream, StreamExt};

      fn lines(log: &[&str]) -> impl Stream<Item = String> + use<> {
          tokio_stream::iter(log.iter().map(|line| line.to_string()).collect::<Vec<_>>())
      }

      #[tokio::test(start_paused = true)]
      async fn first_n_errors() {
          // fewer errors than asked for: all of them
          let got = first_errors(lines(&["ERROR a", "INFO b", "ERRORS c", "ERROR d"]), 5).await;
          assert_eq!(got, ["a", "d"]);

          // a stream that never ends: done as soon as it has n
          let endless = lines(&["INFO x", "ERROR one", "INFO y", "ERROR two"]).chain(tokio_stream::pending());
          let got = timeout(Duration::from_secs(60), first_errors(endless, 2)).await;
          assert_eq!(got.expect("first_errors waited for more lines after the second error"), ["one", "two"]);
      }
      RS
      if timeout 100 cargo test -q --test errors >/dev/null 2>&1; then echo "the first n errors, as soon as it has them"; else echo "the test fails"; fi
    expect: "the first n errors, as soon as it has them"
    timeout: 300
solution: |
  cd /home/learner/lab/first-errors
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        .take(n)
          .filter(|line| line.starts_with("ERROR "))
          .map(|line| line["ERROR ".len()..].to_string())""", """        .filter(|line| line.starts_with("ERROR "))
          .map(|line| line["ERROR ".len()..].to_string())
          .take(n)""")
  open(p, "w").write(t)
  PY
  cargo run
```
