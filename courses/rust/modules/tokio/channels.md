---
id: channels
title: "Channels"
summary: "The tutorial turns to the client, and to a resource two tasks can't share: one mini-redis connection. This lesson moves the server to `src/bin`, sees why two tasks can't both use one `Client`, and gives the connection to a task of its own that others talk to over channels: `mpsc` for the commands, `oneshot` for each answer. Then the channels themselves: when an `mpsc` channel closes, what a bounded channel does when it's full, why Tokio avoids hidden queues, and the two other kinds, `broadcast` and `watch`."
minutes: 55
objectives:
  - "Run more than one program from a package with `src/bin` and `cargo run --bin`"
  - "Give a resource to a manager task, and send it commands over an `mpsc` channel, with a `oneshot` channel for each answer"
  - "Explain when `recv` returns `None`, and fix a receive loop that never ends because a `Sender` is still alive"
  - "Explain backpressure: what `send(...).await` does on a full bounded channel, and what `try_send` does instead"
  - "Choose between `mpsc`, `oneshot`, `broadcast` and `watch`, and handle `RecvError::Lagged`"
sources:
  - title: "Tokio tutorial, Channels"
    url: https://tokio.rs/tokio/tutorial/channels
  - title: "tokio, Module tokio::sync"
    url: https://docs.rs/tokio/latest/tokio/sync/index.html
  - title: "tokio, Function tokio::sync::mpsc::channel"
    url: https://docs.rs/tokio/latest/tokio/sync/mpsc/fn.channel.html
  - title: "tokio, Module tokio::sync::oneshot"
    url: https://docs.rs/tokio/latest/tokio/sync/oneshot/index.html
  - title: "tokio, Module tokio::sync::broadcast"
    url: https://docs.rs/tokio/latest/tokio/sync/broadcast/index.html
  - title: "tokio, Module tokio::sync::watch"
    url: https://docs.rs/tokio/latest/tokio/sync/watch/index.html
resources:
  - title: "Actors with Tokio"
    url: https://ryhl.io/blog/actors-with-tokio/
    kind: article
    note: "The manager task grown into a pattern: an actor that owns its state, and a cloneable handle that sends it messages."
  - title: "Tokio tutorial, the channels code"
    url: https://github.com/tokio-rs/website/blob/master/tutorial-code/channels/src/main.rs
    kind: reference
    note: "The full client with the manager task, as the tutorial has it."
  - title: "The Cargo Book, Cargo Targets"
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
    kind: reference
    note: "Binaries in `src/bin`, `examples`, and the `default-run` key."
---

## Two programs in one package

"Now that we have learned a bit about concurrency with Tokio, let's apply this on the client side." The server and the client become two programs of `~/lab/my-redis`, each a file in `src/bin`:

```console runnable
$ mkdir src/bin
$ mv src/main.rs src/bin/server.rs
$ touch src/bin/client.rs
$ ls src/bin
client.rs
server.rs
```

- Cargo builds each `.rs` file in `src/bin` as a program named after the file: `server` and `client`.
- The server is the last lesson's, on port 8080, unchanged.

With two programs, `cargo run` has to be told which:

```console runnable
$ cargo run -q
error: `cargo run` could not determine which binary to run. Use the `--bin` option to specify a binary, or the `default-run` manifest key.
available binaries: client, server
```

- `cargo run --bin server` in one terminal, `cargo run --bin client` in another. The `default-run` key in `Cargo.toml` would name one to run by default.

## One client, two tasks

"Say we want to run two concurrent Redis commands. We can spawn one task per command." The first try, in `src/bin/client.rs`:

```console runnable
$ cat src/bin/client.rs
use mini_redis::client;

#[tokio::main]
async fn main() {
    // Establish a connection to the server
    let mut client = client::connect("127.0.0.1:8080").await.unwrap();

    // Spawn two tasks, one gets a key, the other sets a key
    let t1 = tokio::spawn(async {
        let res = client.get("foo").await;
    });

    let t2 = tokio::spawn(async {
        client.set("foo", "bar".into()).await;
    });

    t1.await.unwrap();
    t2.await.unwrap();
}
$ cargo build -q --bin client
error[E0373]: async block may outlive the current function, but it borrows `client`, which is owned by the current function
  --> src/bin/client.rs:9:27
   |
 9 |     let t1 = tokio::spawn(async {
   |                           ^^^^^ may outlive borrowed value `client`
10 |         let res = client.get("foo").await;
   |                   ------ `client` is borrowed here
   |
   = note: async blocks are not executed immediately and must either take a reference or ownership of outside variables they use
help: to force the async block to take ownership of `client` (and any other referenced variables), use the `move` keyword
   |
 9 |     let t1 = tokio::spawn(async move {
   |                                 ++++

error[E0499]: cannot borrow `client` as mutable more than once at a time
   --> src/bin/client.rs:13:27
    |
  9 |       let t1 = tokio::spawn(async {
    |                -            ----- first mutable borrow occurs here
    |  ______________|
    | |
 10 | |         let res = client.get("foo").await;
    | |                   ------ first borrow occurs due to use of `client` in coroutine
 11 | |     });
    | |______- argument requires that `client` is borrowed for `'static`
 12 |
 13 |       let t2 = tokio::spawn(async {
    |                             ^^^^^ second mutable borrow occurs here
 14 |           client.set("foo", "bar".into()).await;
    |           ------ second borrow occurs due to use of `client` in coroutine
    |
note: requirement that the value outlives `'static` introduced here
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:28
    |
176 |         F: Future + Send + 'static,
    |                            ^^^^^^^

warning: unused variable: `res`
  --> src/bin/client.rs:10:13
   |
10 |         let res = client.get("foo").await;
   |             ^^^ help: if this is intentional, prefix it with an underscore: `_res`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

Some errors have detailed explanations: E0373, E0499.
```

- E0373: each spawned block borrows `client`, and a spawned task can't hold a borrow of `main`'s variable. That's lesson 2's `'static` bound.
- E0499: `get` and `set` take `&mut self`, so each block wants `client` mutably, and two at once is one too many.
- `async move` doesn't help: the first block would take `client`, and the second has nothing left.

The tutorial goes through the ways out. A connection per task works, "but that is not ideal." A std `Mutex` can't be held across the `.await` of `get`. A Tokio `Mutex` can, "but that would only allow a single in-flight request."

## Message passing

"The answer is to use message passing." One task owns the `Client`. Other tasks send it commands over a channel; it runs them, one at a time, and sends each answer back. "Using this strategy, a single connection is established."

Tokio's channels, in `tokio::sync`:

- `mpsc`: "multi-producer, single-consumer channel. Many values can be sent."
- `oneshot`: "single-producer, single consumer channel. A single value can be sent."
- `broadcast`: "multi-producer, multi-consumer. Many values can be sent. Each receiver sees every value."
- `watch`: "Many values can be sent, but no history is kept. Receivers only see the most recent value."

The client's commands go over an `mpsc` channel, and each answer over a `oneshot`. std's `std::sync::mpsc` and crossbeam's channels are for threads: "These channels wait for messages by blocking the thread, which is not allowed in asynchronous code."

## mpsc

`mpsc::channel(32)` returns a `Sender` and a `Receiver`. "Sending from multiple tasks is done by **cloning** the `Sender`." In `~/lab/tasks`:

```console runnable
$ cat src/main.rs
use tokio::sync::mpsc;

#[tokio::main]
async fn main() {
    let (tx, mut rx) = mpsc::channel(32);
    let tx2 = tx.clone();

    tokio::spawn(async move {
        tx.send("sending from first handle").await.unwrap();
    });

    tokio::spawn(async move {
        tx2.send("sending from second handle").await.unwrap();
    });

    while let Some(message) = rx.recv().await {
        println!("GOT = {}", message);
    }
    println!("every Sender is gone");
}
$ cargo run -q
GOT = sending from first handle
GOT = sending from second handle
every Sender is gone
```

- Both tasks' messages arrived at the one `Receiver`. Which comes first depends on which task the runtime runs first.
- `rx.recv().await` waits for the next message. It returns `None` once every `Sender` is gone and the channel is empty: the tasks dropped `tx` and `tx2` when they ended, and the loop ended.
- The receiver can't be cloned: "It is not possible to clone the receiver of an `mpsc` channel."

A loop that hands each task a clone, and keeps the original:

```console runnable
$ cat src/main.rs
use tokio::sync::mpsc;

#[tokio::main]
async fn main() {
    let (tx, mut rx) = mpsc::channel(32);

    for id in 1..=2 {
        let tx = tx.clone();
        tokio::spawn(async move {
            tx.send(format!("sending from task {id}")).await.unwrap();
        });
    }

    while let Some(message) = rx.recv().await {
        println!("GOT = {}", message);
    }
    println!("every Sender is gone");
}
$ timeout 5 cargo run -q; echo "exit status: $?"
GOT = sending from task 1
GOT = sending from task 2
exit status: 124
```

- Both messages arrived, and then nothing: `main` still holds `tx`, so a `Sender` is alive, and `recv` waits for a message that never comes. `timeout 5` stopped it.

`main` drops its own once it's done handing out clones:

```console runnable
$ sed -n '14,20p' src/main.rs
    // main is done sending
    drop(tx);

    while let Some(message) = rx.recv().await {
        println!("GOT = {}", message);
    }
    println!("every Sender is gone");
$ cargo run -q
GOT = sending from task 1
GOT = sending from task 2
every Sender is gone
```

- With the last clone gone at the end of each task, `recv` returned `None`, and the program finished.
- The manager task relies on this: "it knows that it can close the Redis connection once the channel is closed, as the connection will not be used again."

## oneshot

A `oneshot` channel carries a single value. "Unlike `mpsc`, no capacity is specified as the capacity is always one. Additionally, neither handle can be cloned."

```console runnable
$ cat src/main.rs
use tokio::sync::oneshot;

#[tokio::main]
async fn main() {
    // send takes no .await: it succeeds or fails at once
    let (tx, rx) = oneshot::channel();
    println!("send: {:?}", tx.send("pong"));
    println!("received: {:?}", rx.await);

    // the receiver is gone: send fails, and gives the value back
    let (tx, rx) = oneshot::channel();
    drop(rx);
    println!("send: {:?}", tx.send("pong"));

    // the sender is gone, without sending
    let (tx, rx) = oneshot::channel::<&str>();
    drop(tx);
    println!("received: {:?}", rx.await);
}
$ cargo run -q
send: Ok(())
received: Ok("pong")
send: Err("pong")
received: Err(RecvError(()))
```

- `tx.send("pong")` has no `.await`: "`send` on a `oneshot` channel will always fail or succeed immediately without any form of waiting." It takes `tx` by value, so a `Sender` sends once.
- `rx` is a future: `rx.await` waits for the value, `Ok("pong")`.
- With the receiver dropped, `send` failed with `Err("pong")`, giving the value back.
- With the sender dropped unsent, `rx.await` gave `Err(RecvError(()))`.

## The manager task

The client, rebuilt around a manager. Each command carries a `oneshot::Sender`, the `Responder`, for its answer:

```console runnable
$ cat src/bin/client.rs
use bytes::Bytes;
use mini_redis::client;
use tokio::sync::{mpsc, oneshot};

/// Multiple different commands are multiplexed over a single channel.
#[derive(Debug)]
enum Command {
    Get {
        key: String,
        resp: Responder<Option<Bytes>>,
    },
    Set {
        key: String,
        val: Bytes,
        resp: Responder<()>,
    },
}

/// Provided by the requester and used by the manager task to send the command
/// response back to the requester.
type Responder<T> = oneshot::Sender<mini_redis::Result<T>>;

#[tokio::main]
async fn main() {
    let (tx, mut rx) = mpsc::channel(32);
    // Clone a `tx` handle for the second task
    let tx2 = tx.clone();

    let manager = tokio::spawn(async move {
        // Open a connection to the mini-redis address.
        let mut client = client::connect("127.0.0.1:8080").await.unwrap();

        while let Some(cmd) = rx.recv().await {
            match cmd {
                Command::Get { key, resp } => {
                    let res = client.get(&key).await;
                    // Ignore errors
                    let _ = resp.send(res);
                }
                Command::Set { key, val, resp } => {
                    let res = client.set(&key, val).await;
                    // Ignore errors
                    let _ = resp.send(res);
                }
            }
        }
    });

    // Spawn two tasks, one setting a value and other querying for key that was
    // set.
    let t1 = tokio::spawn(async move {
        let (resp_tx, resp_rx) = oneshot::channel();
        let cmd = Command::Get {
            key: "foo".to_string(),
            resp: resp_tx,
        };

        // Send the GET request
        if tx.send(cmd).await.is_err() {
            eprintln!("connection task shutdown");
            return;
        }

        // Await the response
        let res = resp_rx.await;
        println!("GOT (Get) = {:?}", res);
    });

    let t2 = tokio::spawn(async move {
        let (resp_tx, resp_rx) = oneshot::channel();
        let cmd = Command::Set {
            key: "foo".to_string(),
            val: "bar".into(),
            resp: resp_tx,
        };

        // Send the SET request
        if tx2.send(cmd).await.is_err() {
            eprintln!("connection task shutdown");
            return;
        }

        // Await the response
        let res = resp_rx.await;
        println!("GOT (Set) = {:?}", res);
    });

    t1.await.unwrap();
    t2.await.unwrap();
    manager.await.unwrap();
}
$ cargo run -q --bin client
GOT (Set) = Ok(Ok(()))
GOT (Get) = Ok(Ok(Some(b"bar")))
$ cargo run -q --bin client
GOT (Set) = Ok(Ok(()))
GOT (Get) = Ok(Ok(Some(b"bar")))
```

- `Command` is the message: one variant per command, each with its arguments and `resp`. "Multiple different commands are multiplexed over a single channel."
- The manager task owns `client` and `rx`. It takes commands in order, runs each on the one connection, and sends the result with `resp.send(res)`. The `let _ =` ignores the error a send gets when the asker has stopped waiting.
- Each asking task makes a `oneshot` pair, sends the command with the `Sender` inside, and awaits the `Receiver`.
- `GOT (Set) = Ok(Ok(()))`: the outer `Ok` is the `oneshot`'s, the inner one mini-redis's. Here the `SET` reached the manager first, so the `GET` found `bar`. The two tasks race; on another run the `GET` may go first and get `None`.
- The program ended by itself: `t1` and `t2` dropped `tx` and `tx2`, `recv` returned `None`, and the manager's loop ended.

The server's terminal, after the two runs:

```console runnable
$ cargo run -q --bin server
Listening
Accepted
Accepted
```

- One `Accepted` per run: each run's two commands shared one connection.

With the server stopped:

```console runnable
$ cargo run -q --bin client; echo "exit status: $?"

thread 'tokio-rt-worker' (247213) panicked at src/bin/client.rs:31:66:
called `Result::unwrap()` on an `Err` value: Os { code: 111, kind: ConnectionRefused, message: "Connection refused" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
GOT (Get) = Err(RecvError(()))
GOT (Set) = Err(RecvError(()))

thread 'main' (247207) panicked at src/bin/client.rs:90:19:
called `Result::unwrap()` on an `Err` value: JoinError::Panic(Id(3), "called `Result::unwrap()` on an `Err` value: Os { code: 111, kind: ConnectionRefused, message: \"Connection refused\" }", ...)
exit status: 101
```

- The manager panicked at its `connect(...).unwrap()`. A panic ends its task, and drops what it owns: the `Receiver`, and the commands still in the channel, with their `oneshot` senders.
- The two asking tasks had already sent their commands: the channel took them. Their `resp_rx.await` then got `Err(RecvError(()))`.
- `manager.await.unwrap()` turned the `JoinError` into `main`'s panic: exit status 101.

## Backpressure

"The channel is created with a capacity of 32. If messages are sent faster than they are received, the channel will store them." Once it's full, `send(...).await` waits. A channel of 2, and a receiver that takes half a second per message:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::Instant;

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let start = Instant::now();
    // seconds since the start, to a tenth
    let at = move || format!("{:.1}s", start.elapsed().as_secs_f64());

    let (tx, mut rx) = mpsc::channel(2);
    let producer = tokio::spawn(async move {
        for i in 1..=5 {
            tx.send(i).await.unwrap();
            println!("{} sent {i}", at());
        }
    });

    // a slow receiver: half a second per message
    while let Some(i) = rx.recv().await {
        tokio::time::sleep(Duration::from_millis(500)).await;
        println!("{} received {i}", at());
    }
    producer.await.unwrap();
}
$ cargo run -q
0.0s sent 1
0.0s sent 2
0.0s sent 3
0.5s received 1
0.5s sent 4
1.0s received 2
1.0s sent 5
1.5s received 3
2.0s received 4
2.5s received 5
```

- `sent 1` and `sent 2` filled the channel. `sent 3` was at once too: the receiver had taken `1` off and started its half-second.
- `sent 4` waited until `received 1`, when the receiver took `2` and made room, and `sent 5` until `received 2`. The producer can never get more than 2 messages ahead.
- That wait is backpressure: a fast producer is slowed to the pace of the slow consumer, and the queue stays at its bound.

`try_send` doesn't wait; it fails:

```console runnable
$ cat src/main.rs
use tokio::sync::mpsc;

#[tokio::main]
async fn main() {
    let (tx, rx) = mpsc::channel::<u32>(1);
    println!("try_send(1): {:?}", tx.try_send(1));
    println!("try_send(2): {:?}", tx.try_send(2));

    drop(rx);
    println!("try_send(3): {:?}", tx.try_send(3));
    println!("send(4): {:?}", tx.send(4).await);
}
$ cargo run -q
try_send(1): Ok(())
try_send(2): Err("Full(..)")
try_send(3): Err("Closed(..)")
send(4): Err(SendError { .. })
```

- `Ok(())`, then `Full(..)` with the one slot taken. With the receiver dropped, `Closed(..)`, and `send` gave `SendError`. Each error holds the message, which you get back from it.
- `mpsc::unbounded_channel` has no capacity and never waits. "Unbounded queues will eventually fill up all available memory and cause the system to fail in unpredictable ways."

Tokio leans the same way everywhere: "Tokio takes care to avoid implicit queuing." A future does nothing until awaited, so a loop that calls an `async fn` without `.await` doesn't queue up work:

```console runnable
$ cat src/main.rs
async fn async_op() {
    println!("async_op ran");
}

#[tokio::main]
async fn main() {
    for _ in 0..3 {
        async_op();
    }
    println!("the loop is done");
}
$ cargo run -q
warning: unused implementer of `Future` that must be used
 --> src/main.rs:8:9
  |
8 |         async_op();
  |         ^^^^^^^^^^
  |
  = note: futures do nothing unless you `.await` or poll them
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default

the loop is done
```

- The compiler warns, ``futures do nothing unless you `.await` or poll them``, and `async_op ran` never printed: three futures were made and dropped.
- "Concurrency and queuing must be explicitly introduced." By `tokio::spawn`, `select!`, `join!`, and `mpsc::channel`, and each one needs a bound you choose: "When using `mpsc::channel`, pick a manageable channel capacity."

## broadcast

A `broadcast` channel sends every value to every receiver. More receivers come from `tx.subscribe()`. A channel with room for 2:

```console runnable
$ cat src/main.rs
use tokio::sync::broadcast;

#[tokio::main]
async fn main() {
    // room for 2 values
    let (tx, mut rx1) = broadcast::channel(2);
    let mut rx2 = tx.subscribe();

    println!("send a: {:?}", tx.send("a"));
    println!("send b: {:?}", tx.send("b"));
    println!("rx1: {:?}", rx1.recv().await);
    println!("rx1: {:?}", rx1.recv().await);
    println!("rx2: {:?}", rx2.recv().await);

    // rx2 hasn't read b yet: c and d push it out
    println!("send c: {:?}", tx.send("c"));
    println!("send d: {:?}", tx.send("d"));
    println!("rx2: {:?}", rx2.recv().await);
    println!("rx2: {:?}", rx2.recv().await);
    println!("rx2: {:?}", rx2.recv().await);

    drop(tx);
    println!("rx2: {:?}", rx2.recv().await);
}
$ cargo run -q
send a: Ok(2)
send b: Ok(2)
rx1: Ok("a")
rx1: Ok("b")
rx2: Ok("a")
send c: Ok(2)
send d: Ok(2)
rx2: Err(Lagged(1))
rx2: Ok("c")
rx2: Ok("d")
rx2: Err(Closed)
```

- `send` returns how many receivers there are, `Ok(2)`, and doesn't wait: a full channel drops its oldest value to make room.
- `rx1` read `a` and `b`; `rx2` read `a`. Then `c` and `d` pushed `b` out before `rx2` read it.
- `rx2`'s next `recv` gave `Err(Lagged(1))`: one value missed. "Returning RecvError::Lagged does not close or disconnect the receiver." Its next reads went on from the oldest value kept: `c`, then `d`.
- With every `Sender` dropped and nothing left to read, `recv` gave `Err(Closed)`.
- Values are cloned for each receiver, so `T` must be `Clone`.
- The capacity is rounded up to a power of two: "For example, channel(3) allocates a buffer of length 4, so a receiver only lags once it falls more than 4 messages behind the sender."

## watch

A `watch` channel keeps only the latest value. It's for state, such as a configuration, where the newest is all anyone needs. A reader that's busy for half a second after each change, and a value sent every 200ms:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::sync::watch;

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let (tx, mut rx) = watch::channel("v1");

    let reader = tokio::spawn(async move {
        println!("reader starts with {}", *rx.borrow());
        // changed() waits for a value this receiver hasn't seen
        while rx.changed().await.is_ok() {
            println!("reader sees {}", *rx.borrow_and_update());
            // busy for half a second
            tokio::time::sleep(Duration::from_millis(500)).await;
        }
        println!("reader: the sender is gone");
    });

    for v in ["v2", "v3", "v4", "v5"] {
        tokio::time::sleep(Duration::from_millis(200)).await;
        tx.send(v).unwrap();
        println!("sent {v}");
    }
    tokio::time::sleep(Duration::from_millis(600)).await;
    drop(tx);
    reader.await.unwrap();
}
$ cargo run -q
reader starts with v1
sent v2
reader sees v2
sent v3
sent v4
reader sees v4
sent v5
reader sees v5
reader: the sender is gone
```

- `rx.borrow()` reads the current value, `v1`, without waiting. "At creation, the initial value is considered seen."
- `changed().await` waits for a value the receiver hasn't seen. `v2` came while it waited.
- While the reader was busy, `v3` and `v4` were sent. When it looked again, it saw `v4`: `v3` was replaced, never seen. There's no queue to fall behind in.
- `borrow_and_update()` reads the value and marks it seen. With the sender dropped and nothing unseen, `changed()` gave an error, and the loop ended.

## Check yourself

```quiz
id: two-binaries
question: "`src/bin` has `client.rs` and `server.rs`. What does `cargo run` do?"
options:
  - text: "Stops with an error: it could not determine which binary to run"
    correct: true
  - text: "Runs both"
    why: "``available binaries: client, server``: it runs one, named with `--bin`."
  - text: "Runs the first in alphabetical order"
    why: "Only a `default-run` key in `Cargo.toml` names a default."
explain: "`cargo run --bin server`, and `cargo run --bin client` in another terminal."
```

```quiz
id: why-manager
question: "Two tasks need the one mini-redis `Client`. Why does the tutorial give it to a manager task instead of a Tokio `Mutex`?"
options:
  - text: "A Mutex would allow one request in flight at a time; the manager's channel queues requests from every task for the one connection"
    correct: true
  - text: "A Tokio `Mutex` can't be held across an `.await`"
    why: "It can; that's what it's for. The cost is one request at a time."
  - text: "`Client` isn't `Send`"
    why: "The manager task owns it, and `tokio::spawn` took that task, so it is."
explain: "\"Additionally, the channel works as a buffer.\" Commands queue while the manager is busy."
```

```quiz
id: recv-none
question: "When does `rx.recv().await` on an `mpsc` receiver return `None`?"
options:
  - text: "When every `Sender` has been dropped and the channel is empty"
    correct: true
  - text: "When the channel is empty"
    why: "Then it waits: with `main`'s `tx` alive, the program hung until `timeout` killed it."
  - text: "After the channel's capacity of messages"
    why: "Capacity bounds how many wait in the channel at once, not how many go through."
explain: "\"At this point, the `recv` call on the `Receiver` will return `None`, which means that all senders are gone and the channel is closed.\""
```

```quiz
id: oneshot-send
question: "Why does `oneshot::Sender::send` take no `.await`?"
options:
  - text: "It has room for exactly one value, so it succeeds or fails at once, never waits"
    correct: true
  - text: "It blocks the thread until the value is received"
    why: "It returned `Ok(())` before anything received; `rx.await` read the value after."
  - text: "It spawns a task to deliver the value"
    why: "The value goes into the channel's one slot, where `rx.await` finds it."
explain: "With the receiver dropped it fails, `Err(\"pong\")`, giving the value back."
```

```quiz
id: manager-panic
question: "The manager task panicked because the server was down. What did the tasks awaiting answers get?"
options:
  - text: "`Err(RecvError(()))`: the manager's panic dropped their `oneshot` senders unsent"
    correct: true
  - text: "Nothing: they waited forever"
    why: "A dropped `Sender` ends the wait with an error; the program ended."
  - text: "The panic, through the `oneshot`"
    why: "A `oneshot` carries a value. The panic came out of `manager.await` as a `JoinError`."
explain: "Their sends had succeeded: the channel held the commands until the manager's panic dropped them."
```

```quiz
id: backpressure
question: "A producer sends into `mpsc::channel(2)` faster than the receiver takes messages. What happens?"
options:
  - text: "Once 2 messages wait in the channel, the producer's `send(...).await` waits for room"
    correct: true
  - text: "The oldest message is dropped"
    why: "That's `broadcast`. An `mpsc` channel never drops a message it took."
  - text: "`send` returns an error"
    why: "`try_send` does, `Full(..)`. `send(...).await` waits."
explain: "`sent 4` waited until `received 1`: backpressure slows the producer to the consumer's pace."
```

```quiz
id: lagged
question: "A `broadcast` receiver got `Err(Lagged(1))`. What now?"
options:
  - text: "It missed one value; the next `recv` goes on from the oldest value the channel still has"
    correct: true
  - text: "The receiver is closed"
    why: "\"Returning RecvError::Lagged does not close or disconnect the receiver.\""
  - text: "The sender has to send the value again"
    why: "The sender's `send` succeeded and doesn't know; `rx2` read `c` next."
explain: "A loop like `while let Ok(v) = rx.recv().await` stops at the first `Lagged`. Match it, and go on."
```

```quiz
id: watch-latest
question: "A `watch` receiver was busy while `v3` and `v4` were sent. What did it see next?"
options:
  - text: "`v4`: a `watch` channel keeps only the latest value"
    correct: true
  - text: "`v3`, then `v4`"
    why: "With `watch`, \"no history is kept.\" `v3` was replaced before the reader looked."
  - text: "`Err(Lagged(1))`"
    why: "Lagging is `broadcast`'s. A `watch` receiver has nothing to fall behind in."
explain: "Use `watch` for state where only the newest value matters, such as a configuration."
```

```command
id: run-bin
question: "Run the package's program `server`, from `src/bin/server.rs`."
accept: ["cargo run --bin server"]
pattern: '^cargo run( -q| --quiet)? --bin( |=)server$'
placeholder: cargo run …
```

```command
id: mkdir-bin
question: "Make the folder where Cargo looks for a package's extra programs, from the package's folder."
accept: ["mkdir src/bin", "mkdir -p src/bin"]
pattern: '^mkdir( -p)? (\./)?src/bin/?$'
placeholder: mkdir …
```

## Practice

```task
id: replies
title: Answers by oneshot
goal: |
  In `~/lab/store-handle`, `StoreHandle` in `src/lib.rs` is a handle to a store kept by a task of its own: `set` and `get` send it commands over an `mpsc` channel. `set` works. `get` sends its command, but the store's task has no way to answer, and `get` always returns `None`.

  Make `get` return the store's value for the key, with a `oneshot` channel in the `Get` command for the answer. Keep the store in its task; don't add a `Mutex`. `cargo run` prints:

  ```
  lang: Some("rust")
  runtime: Some("tokio")
  store: Some("a task")
  missing: None
  ```

  A test also sets and gets 100 keys at once, from 100 clones of the handle.
hints:
  - "Add `resp: oneshot::Sender<Option<String>>` to `Command::Get`. In `get`, make the pair with `oneshot::channel()`, send the command with the `Sender` in it, and return `rx.await`'s value."
  - "In the store's task, `let _ = resp.send(store.get(&key).cloned());`. No `.await`: a `oneshot` send never waits."
folder: /home/learner/lab/store-handle
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/store-handle/Cargo.toml ]; then
    pkg /home/learner/lab/store-handle
    cat > /home/learner/lab/store-handle/src/lib.rs <<'RS'
  use std::collections::HashMap;
  use tokio::sync::mpsc;

  /// What a StoreHandle asks the store's task to do.
  enum Command {
      Get { key: String },
      Set { key: String, value: String },
  }

  /// A handle to a store kept by a task of its own. Clones are handles to the same store.
  #[derive(Clone)]
  pub struct StoreHandle {
      tx: mpsc::Sender<Command>,
  }

  impl StoreHandle {
      /// Starts the store's task, with an empty store, and returns a handle to it.
      pub fn spawn() -> StoreHandle {
          let (tx, mut rx) = mpsc::channel(32);
          tokio::spawn(async move {
              let mut store: HashMap<String, String> = HashMap::new();
              while let Some(cmd) = rx.recv().await {
                  match cmd {
                      Command::Get { key } => {
                          let _value = store.get(&key).cloned();
                          // the value has no way back to get
                      }
                      Command::Set { key, value } => {
                          store.insert(key, value);
                      }
                  }
              }
          });
          StoreHandle { tx }
      }

      /// Sets key to value.
      pub async fn set(&self, key: &str, value: &str) {
          let cmd = Command::Set { key: key.to_string(), value: value.to_string() };
          self.tx.send(cmd).await.unwrap();
      }

      /// The store's value for key, or None.
      pub async fn get(&self, key: &str) -> Option<String> {
          let cmd = Command::Get { key: key.to_string() };
          self.tx.send(cmd).await.unwrap();
          None
      }
  }
  RS
    cat > /home/learner/lab/store-handle/src/main.rs <<'RS'
  use store_handle::StoreHandle;

  #[tokio::main]
  async fn main() {
      let store = StoreHandle::spawn();

      let mut tasks = Vec::new();
      for (key, value) in [("lang", "rust"), ("runtime", "tokio"), ("store", "a task")] {
          let store = store.clone();
          tasks.push(tokio::spawn(async move { store.set(key, value).await }));
      }
      for task in tasks {
          task.await.unwrap();
      }

      for key in ["lang", "runtime", "store", "missing"] {
          println!("{key}: {:?}", store.get(key).await);
      }
  }
  RS
  fi
checks:
  - name: cargo run gets back what was set
    run: |
      cd /home/learner/lab/store-handle || exit 1
      cargo build -q 2>/var/cache/sy-grade/store-handle.err || { grep -m 1 -E '^error' /var/cache/sy-grade/store-handle.err; exit 0; }
      timeout 20 ./target/debug/store-handle 2>&1 || echo "it didn't finish within 20s"
    expect: |
      lang: Some("rust")
      runtime: Some("tokio")
      store: Some("a task")
      missing: None
    timeout: 300
  - name: 100 clones set and get at once
    run: |
      d=/var/cache/sy-grade/store-handle
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/store-handle/src /home/learner/lab/store-handle/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/store.rs <<'RS'
      use std::time::Duration;
      use store_handle::StoreHandle;

      #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
      async fn hundred_clones_at_once() {
          let store = StoreHandle::spawn();
          let tasks: Vec<_> = (0..100)
              .map(|i| {
                  let store = store.clone();
                  tokio::spawn(async move {
                      store.set(&format!("key{i}"), &format!("value{i}")).await;
                      store.get(&format!("key{i}")).await
                  })
              })
              .collect();
          for (i, task) in tasks.into_iter().enumerate() {
              let got = tokio::time::timeout(Duration::from_secs(20), task).await.expect("no answer in 20s").unwrap();
              assert_eq!(got, Some(format!("value{i}")));
          }
          assert_eq!(store.get("nobody-set-this").await, None);
      }
      RS
      if timeout 100 cargo test -q --test store >/dev/null 2>&1; then echo "every value back"; else echo "the test fails"; fi
    expect: "every value back"
    timeout: 300
solution: |
  cd /home/learner/lab/store-handle
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("use tokio::sync::mpsc;", "use tokio::sync::{mpsc, oneshot};")
  # the Get command carries the Sender for its answer
  t = t.replace("    Get { key: String },", "    Get { key: String, resp: oneshot::Sender<Option<String>> },")
  t = t.replace("""                    Command::Get { key } => {
                          let _value = store.get(&key).cloned();
                          // the value has no way back to get
                      }""", """                    Command::Get { key, resp } => {
                          // the asker may have stopped waiting: ignore the error
                          let _ = resp.send(store.get(&key).cloned());
                      }""")
  t = t.replace("""        let cmd = Command::Get { key: key.to_string() };
          self.tx.send(cmd).await.unwrap();
          None""", """        let (resp, answer) = oneshot::channel();
          let cmd = Command::Get { key: key.to_string(), resp };
          self.tx.send(cmd).await.unwrap();
          answer.await.unwrap()""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: closing
title: Workers that finish
goal: |
  In `~/lab/sum-workers`, `sum_from_workers(workers)` in `src/lib.rs` spawns a task per worker. Worker `w` sends the numbers `w*100+1` to `w*100+100` over an `mpsc` channel, and the function adds up everything it receives, returning the sum once every worker is done. It never returns: run it with `timeout 10 cargo run`.

  Make it return the sum when the workers are done. Keep the workers sending over the channel, and the sum adding what arrives. `cargo run`, with 4 workers, prints:

  ```
  sum: 80200
  ```

  A test also checks 10 workers, and 0.
hints:
  - "The receive loop ends when `recv` returns `None`, which needs every `Sender` dropped. The workers drop their clones when they end; something else still holds one."
  - "`drop(tx);` after the spawning loop, before the receive loop. After the receive loop is too late."
folder: /home/learner/lab/sum-workers
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/sum-workers/Cargo.toml ]; then
    pkg /home/learner/lab/sum-workers
    cat > /home/learner/lab/sum-workers/src/lib.rs <<'RS'
  use tokio::sync::mpsc;

  /// Spawns a task per worker: worker w sends the numbers w*100+1 to w*100+100. Returns the sum
  /// of everything sent, once every worker is done.
  pub async fn sum_from_workers(workers: u64) -> u64 {
      let (tx, mut rx) = mpsc::channel(16);
      for w in 0..workers {
          let tx = tx.clone();
          tokio::spawn(async move {
              for n in w * 100 + 1..=w * 100 + 100 {
                  tx.send(n).await.unwrap();
              }
          });
      }

      let mut sum = 0;
      while let Some(n) = rx.recv().await {
          sum += n;
      }
      sum
  }
  RS
    cat > /home/learner/lab/sum-workers/src/main.rs <<'RS'
  #[tokio::main]
  async fn main() {
      let sum = sum_workers::sum_from_workers(4).await;
      println!("sum: {sum}");
  }
  RS
  fi
checks:
  - name: cargo run finishes with the sum
    run: |
      cd /home/learner/lab/sum-workers || exit 1
      cargo build -q 2>/var/cache/sy-grade/sum-workers.err || { grep -m 1 -E '^error' /var/cache/sy-grade/sum-workers.err; exit 0; }
      timeout 10 ./target/debug/sum-workers 2>&1 || echo "it didn't finish within 10s"
    expect: "sum: 80200"
    timeout: 300
  - name: 10 workers and 0 workers both return
    run: |
      # paused time: a receive loop that never ends fails the timeout at once
      d=/var/cache/sy-grade/sum-workers
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/sum-workers/src /home/learner/lab/sum-workers/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/sum.rs <<'RS'
      use std::time::Duration;
      use sum_workers::sum_from_workers;
      use tokio::time::timeout;

      #[tokio::test(start_paused = true)]
      async fn ten_and_none() {
          let ten = timeout(Duration::from_secs(60), sum_from_workers(10)).await.expect("10 workers: it never returned");
          assert_eq!(ten, 500500);
          let none = timeout(Duration::from_secs(60), sum_from_workers(0)).await.expect("0 workers: it never returned");
          assert_eq!(none, 0);
      }
      RS
      if timeout 100 cargo test -q --test sum >/dev/null 2>&1; then echo "both return"; else echo "the test fails"; fi
    expect: "both return"
    timeout: 300
solution: |
  cd /home/learner/lab/sum-workers
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    }

      let mut sum = 0;""", """    }
      // every worker has its own clone: drop this one, so recv returns None when they're done
      drop(tx);

      let mut sum = 0;""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: lagging
title: A subscriber that falls behind
goal: |
  In `~/lab/ticker-feed`, `follow(rx)` in `src/lib.rs` reads a `broadcast` receiver until the channel closes, and returns a `Feed`: the messages it read, in order, and how many it missed. `main` sends ten prices into a channel with room for 4 before the subscriber reads any. `follow` stops at the first error, so it reads nothing.

  Make `follow` count the messages it missed, and go on reading, until the channel is closed. `cargo run` prints:

  ```
  missed 6
  price 7
  price 8
  price 9
  price 10
  ```

  A test also has `follow` fall behind, catch up, and read on.
hints:
  - "Match `rx.recv().await`: `Ok(msg)` is a message, `Err(RecvError::Lagged(n))` is `n` missed, `Err(RecvError::Closed)` is the end. `RecvError` is in `tokio::sync::broadcast::error`."
  - "Ignoring every error loops forever once the channel closes: `Closed` must end the loop."
folder: /home/learner/lab/ticker-feed
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ticker-feed/Cargo.toml ]; then
    pkg /home/learner/lab/ticker-feed
    cat > /home/learner/lab/ticker-feed/src/lib.rs <<'RS'
  use tokio::sync::broadcast;

  /// What a subscriber got: the messages it read, in order, and how many it missed.
  #[derive(Debug, Default, PartialEq)]
  pub struct Feed {
      pub read: Vec<String>,
      pub missed: u64,
  }

  /// Reads rx until the channel is closed. A subscriber that falls behind misses the oldest
  /// messages: count them in missed, and go on reading.
  pub async fn follow(mut rx: broadcast::Receiver<String>) -> Feed {
      let mut feed = Feed::default();
      while let Ok(msg) = rx.recv().await {
          feed.read.push(msg);
      }
      feed
  }
  RS
    cat > /home/learner/lab/ticker-feed/src/main.rs <<'RS'
  use ticker_feed::follow;
  use tokio::sync::broadcast;

  #[tokio::main]
  async fn main() {
      // room for 4 messages
      let (tx, rx) = broadcast::channel(4);
      // ten prices, sent before the subscriber reads any
      for i in 1..=10 {
          tx.send(format!("price {i}")).unwrap();
      }
      drop(tx);

      let feed = follow(rx).await;
      println!("missed {}", feed.missed);
      for msg in feed.read {
          println!("{msg}");
      }
  }
  RS
  fi
checks:
  - name: cargo run counts the missed prices, and reads the rest
    run: |
      cd /home/learner/lab/ticker-feed || exit 1
      cargo build -q 2>/var/cache/sy-grade/ticker-feed.err || { grep -m 1 -E '^error' /var/cache/sy-grade/ticker-feed.err; exit 0; }
      timeout 10 ./target/debug/ticker-feed 2>&1 || echo "it didn't finish within 10s"
    expect: |
      missed 6
      price 7
      price 8
      price 9
      price 10
    timeout: 300
  - name: a subscriber falls behind, catches up, and reads on
    run: |
      d=/var/cache/sy-grade/ticker-feed
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/ticker-feed/src /home/learner/lab/ticker-feed/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/feed.rs <<'RS'
      use std::time::Duration;
      use ticker_feed::{Feed, follow};
      use tokio::sync::broadcast;

      #[tokio::test(start_paused = true)]
      async fn behind_then_caught_up() {
          let (tx, rx) = broadcast::channel(4);
          // six messages before the subscriber runs: it misses the first two
          for i in 1..=6 {
              tx.send(format!("m{i}")).unwrap();
          }
          let follower = tokio::spawn(follow(rx));
          // the subscriber reads what's left, and waits for more
          tokio::time::sleep(Duration::from_millis(10)).await;
          tx.send("m7".to_string()).unwrap();
          tx.send("m8".to_string()).unwrap();
          drop(tx);
          let feed = tokio::time::timeout(Duration::from_secs(60), follower).await.expect("follow never returned").unwrap();
          let read = ["m3", "m4", "m5", "m6", "m7", "m8"].map(String::from).to_vec();
          assert_eq!(feed, Feed { read, missed: 2 });
      }
      RS
      if timeout 100 cargo test -q --test feed >/dev/null 2>&1; then echo "behind, then caught up"; else echo "the test fails"; fi
    expect: "behind, then caught up"
    timeout: 300
solution: |
  cd /home/learner/lab/ticker-feed
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("use tokio::sync::broadcast;", "use tokio::sync::broadcast::{self, error::RecvError};")
  t = t.replace("""    while let Ok(msg) = rx.recv().await {
          feed.read.push(msg);
      }""", """    loop {
          match rx.recv().await {
              Ok(msg) => feed.read.push(msg),
              // fell behind: n messages are gone, and the next recv reads the oldest left
              Err(RecvError::Lagged(n)) => feed.missed += n,
              Err(RecvError::Closed) => break,
          }
      }""")
  open(p, "w").write(t)
  PY
  cargo run
```
