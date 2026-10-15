---
id: spawning
title: "Spawning"
summary: "The tutorial now builds the server. This lesson writes an accept loop on port 8080, sees it serve one connection at a time while a silent client holds it up, and fixes that with a task per connection. Then tasks on their own: `JoinHandle` and its `Result`, a panicking task, `abort`, tasks nothing awaits, a hundred thousand of them. Then the two bounds `tokio::spawn` puts on a task, `'static` and `Send`, with their errors, and a server that stores values, one `HashMap` per connection."
minutes: 55
objectives:
  - "Accept TCP connections with `TcpListener` and serve each in a task of its own with `tokio::spawn`"
  - "Get a task's output from its `JoinHandle`, and tell a panicked task from a cancelled one by its `JoinError`"
  - "Explain what happens to a task nothing awaits, and to tasks still running when the runtime shuts down"
  - "Fix the `'static` errors of a spawned task with `async move`, a clone per task, or an `Arc`"
  - "Read the `Send` error of a task that holds an `Rc` across an `.await`"
sources:
  - title: "Tokio tutorial, Spawning"
    url: https://tokio.rs/tokio/tutorial/spawning
  - title: "tokio, Function tokio::task::spawn"
    url: https://docs.rs/tokio/latest/tokio/task/fn.spawn.html
  - title: "tokio, Struct tokio::task::JoinHandle"
    url: https://docs.rs/tokio/latest/tokio/task/struct.JoinHandle.html
  - title: "tokio, Struct tokio::net::TcpListener"
    url: https://docs.rs/tokio/latest/tokio/net/struct.TcpListener.html
  - title: "Rust error codes, E0373"
    url: https://doc.rust-lang.org/error_codes/E0373.html
resources:
  - title: "Common Rust Lifetime Misconceptions"
    url: https://github.com/pretzelhammer/rust-blog/blob/master/posts/common-rust-lifetime-misconceptions.md
    kind: article
    note: "What `T: 'static` means, and why it isn't \"lives forever\". The tutorial points to it."
  - title: "tokio, Struct tokio::task::JoinError"
    url: https://docs.rs/tokio/latest/tokio/task/struct.JoinError.html
    kind: reference
    note: "`is_panic`, `is_cancelled`, and `into_panic` to get a task's panic back and resume it."
  - title: "mini-redis, src/server.rs"
    url: https://github.com/tokio-rs/mini-redis/blob/master/src/server.rs
    kind: reference
    note: "mini-redis's own accept loop: a task per connection, with a limit on how many."
---

## A server of your own

The tutorial now turns from the client to the server: "We are going to shift gears and start working on the Redis server." Your server will listen on port 8080, so stop the mini-redis server first, with Ctrl-C in its terminal.

The client from the last lesson becomes an example, a second program in the package that `cargo run --example hello-redis` runs:

```console runnable
$ mkdir -p examples
$ mv src/main.rs examples/hello-redis.rs
$ ls examples src
examples:
hello-redis.rs

src:
```

- Cargo builds each `.rs` file in `examples/` as a program of its own, with the package's dependencies.
- `src/` is empty now. The server goes in a new `src/main.rs`.

## Accepting connections

The tutorial's first server accepts connections in a loop, reads one command from each, prints it, and answers with an error. On port 8080:

```console runnable
$ cat src/main.rs
use mini_redis::{Connection, Frame};
use tokio::net::{TcpListener, TcpStream};

#[tokio::main]
async fn main() {
    // Bind the listener to the address
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    loop {
        // The second item contains the IP and port of the new connection.
        let (socket, _) = listener.accept().await.unwrap();
        process(socket).await;
    }
}

async fn process(socket: TcpStream) {
    // The `Connection` lets us read/write redis **frames** instead of
    // byte streams. The `Connection` type is defined by mini-redis.
    let mut connection = Connection::new(socket);

    if let Some(frame) = connection.read_frame().await.unwrap() {
        println!("GOT: {:?}", frame);

        // Respond with an error
        let response = Frame::Error("unimplemented".to_string());
        connection.write_frame(&response).await.unwrap();
    }
}
$ cargo build -q
```

- `TcpListener::bind("127.0.0.1:8080")` makes a socket that listens on port 8080. Many of tokio's types share their names with the standard library's, and this one is `std::net::TcpListener` with `async fn`s.
- `listener.accept().await` waits for a client to connect, and gives the connection, a `TcpStream`, and the client's address, ignored here with `_`.
- `Connection` is mini-redis's: it reads and writes Redis frames over the `TcpStream`, instead of bytes. Lesson 6 writes it.
- `read_frame()` gives `Ok(Some(frame))` for a frame, and `Ok(None)` when the client closes the connection.
- `Frame::Error("unimplemented")` is the answer, an error frame, for every command.

If the mini-redis server still has the port, the server can't have it too:

```console runnable
$ cargo run -q; echo "exit status: $?"

thread 'main' (198362) panicked at src/main.rs:7:62:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

- `AddrInUse`, ``Address already in use``: one socket per address and port. The `unwrap()` on `bind` turned the error into a panic, and the panic ended the program with status 101.

With mini-redis stopped, run the server in one terminal with `cargo run`, and the client in a second:

```console runnable
$ cargo run -q --example hello-redis; echo "exit status: $?"

thread 'main' (198381) panicked at examples/hello-redis.rs:6:62:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

The server printed the command it got:

```console runnable
$ cargo run -q
```

- `Error: "unimplemented"`: the client got the error frame, and `set` returned it as an `Err`.
- `GOT: Array([Bulk(b"set"), Bulk(b"hello"), Bulk(b"world")])`: a Redis command is an array of strings, here `set`, `hello` and `world`. Lesson 6 parses frames like this.

## One connection at a time

"Our server has a slight problem (besides only responding with errors). It processes inbound requests one at a time." The loop awaits `process(socket)` before it calls `accept` again. A client that connects and says nothing holds everyone up. `nc` (netcat) is one: in a third terminal, `nc 127.0.0.1 8080` connects and waits for you to type. Then the client:

```console runnable
$ nc 127.0.0.1 8080 &
$ timeout 5 cargo run -q --example hello-redis; echo "exit status: $?"

thread 'main' (198482) panicked at examples/hello-redis.rs:6:62:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

- The client got no answer. `timeout 5` killed it after 5 seconds, and exit status 124 is `timeout`'s way of saying so.
- The server accepted `nc`'s connection first, and `read_frame().await` is waiting for `nc` to send a frame. Until it does, or closes, the loop doesn't get back to `accept`.
- Stop `nc` with Ctrl-C, and the server reads `None`, goes back to `accept`, and takes the next client.

## A task per connection

"To process connections concurrently, a new task is spawned for each inbound connection." The loop becomes:

```console runnable
$ sed -n '/loop {/,/^}/p' src/main.rs
    loop {
        // The second item contains the IP and port of the new connection.
        let (socket, _) = listener.accept().await.unwrap();
        // A new task is spawned for each inbound socket. The socket is
        // moved to the new task and processed there.
        tokio::spawn(async move {
            process(socket).await;
        });
    }
}
$ nc 127.0.0.1 8080 &
$ timeout 5 cargo run -q --example hello-redis; echo "exit status: $?"

thread 'main' (198630) panicked at examples/hello-redis.rs:6:62:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

- `tokio::spawn(async move { ... })` hands the async block to the runtime as a new task and returns at once, so the loop is back at `accept` while the task serves the connection.
- `async move` moves `socket` into the task. The task owns its connection.
- With `nc` connected and silent, the client got its answer, `Error: "unimplemented"`, straight away. `nc`'s task is still waiting for a frame; nothing else is.

"A Tokio task is an asynchronous green thread." It's what Module 18 spawned: a future the runtime polls on its own, and on the multi-thread runtime, on whichever worker is free. "Concurrency and parallelism are not the same thing." Two workers poll at most two tasks at the same moment, but any number can be waiting at their `.await`s, like `nc`'s. Even a current-thread runtime runs many tasks concurrently, on its one thread.

## JoinHandle

`tokio::spawn` returns a `JoinHandle`, and awaiting it gives the task's output:

```console runnable
$ cat src/main.rs
#[tokio::main]
async fn main() {
    let handle = tokio::spawn(async {
        // Do some async work
        "return value"
    });

    // Do some other work

    let out = handle.await.unwrap();
    println!("GOT {}", out);
}
$ cargo run -q
GOT return value
```

"Awaiting on `JoinHandle` returns a `Result`." It's an `Err` if the task didn't finish: "This happens when the task either panics, or if the task is forcefully cancelled by the runtime shutting down." A task that panics:

```console runnable
$ cat src/main.rs
#[tokio::main]
async fn main() {
    let handle = tokio::spawn(async {
        let ids: Vec<u32> = Vec::new();
        ids[0]
    });

    let result = handle.await;
    println!("{result:?}");
    if let Err(err) = result {
        println!("is_panic: {}", err.is_panic());
        println!("{err}");
    }
    println!("main goes on");
}
$ cargo run -q

thread 'tokio-rt-worker' (199374) panicked at src/main.rs:5:12:
index out of bounds: the len is 0 but the index is 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Err(JoinError::Panic(Id(3), "index out of bounds: the len is 0 but the index is 0", ...))
is_panic: true
task 3 panicked with message "index out of bounds: the len is 0 but the index is 0"
main goes on
```

- The panic message came first, from the worker thread, `tokio-rt-worker`, that was polling the task.
- The runtime caught the panic. It ended the task, not the program: `handle.await` gave `Err(JoinError::Panic(Id(3), ...))`, and `main goes on` printed.
- `is_panic()` tells a panic from a cancellation. The error's `Display` names the task's id and the panic's message.

`abort()` cancels a task: "Abort the task associated with the handle."

```console runnable
$ cat src/main.rs
use std::time::Duration;

#[tokio::main]
async fn main() {
    let handle = tokio::spawn(async {
        tokio::time::sleep(Duration::from_secs(10)).await;
        println!("never printed");
    });

    handle.abort();
    let result = handle.await;
    println!("{result:?}");
    println!("is_cancelled: {}", result.unwrap_err().is_cancelled());
}
$ cargo run -q
Err(JoinError::Cancelled(Id(3)))
is_cancelled: true
```

- The task was asleep at its `.await`. Aborting dropped it there, so `never printed` never printed, and `handle.await` gave `JoinError::Cancelled`.
- A task can only be stopped at an `.await`. A task that never reaches one can't be aborted.

### Tasks nothing awaits

A task runs whether or not anyone awaits it: "The provided future will start running in the background immediately when spawn is called, even if you don't await the returned JoinHandle."

```console runnable
$ cat src/main.rs
use std::time::Duration;

#[tokio::main]
async fn main() {
    // the JoinHandle is dropped at once: nothing awaits the task
    tokio::spawn(async {
        tokio::time::sleep(Duration::from_millis(100)).await;
        println!("the task ran");
    });

    tokio::time::sleep(Duration::from_millis(500)).await;
    println!("main returns");
}
$ cargo run -q
the task ran
main returns
```

- The handle was dropped at once. "A JoinHandle detaches the associated task when it is dropped, which means that there is no longer any handle to the task, and no way to join on it." The task ran anyway, after 100ms, while `main` slept 500ms.

With `main` sleeping 10ms instead:

```console runnable
$ grep -n 'from_millis(10)' src/main.rs
11:    tokio::time::sleep(Duration::from_millis(10)).await;
$ cargo run -q
main returns
```

- `main` returned before the task's 100ms were up, and the runtime shut down with it. "There is no guarantee that a spawned task will execute to completion. When a runtime is shutdown, all outstanding tasks are dropped, regardless of the lifecycle of that task."
- To make sure a task finishes, await its handle. Lesson 8 does this for a whole server's tasks.

### Many tasks

"Tasks in Tokio are very lightweight. Under the hood, they require only a single allocation and 64 bytes of memory." A hundred thousand, each sleeping a second:

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};

#[tokio::main]
async fn main() {
    let started = Instant::now();
    let mut handles = Vec::new();
    for n in 0..100_000u64 {
        handles.push(tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(1)).await;
            n
        }));
    }
    let mut sum = 0;
    for handle in handles {
        sum += handle.await.unwrap();
    }
    println!("100000 tasks, sum {sum}, in {:.2?}", started.elapsed());
}
$ cargo run -q
100000 tasks, sum 4999950000, in 1.11s
```

- All 100,000 slept at the same time, on 2 worker threads: about one second in all, not 100,000.
- A thread per sleep would need 100,000 threads, each with a stack of its own.

## The 'static bound

"When you spawn a task on the Tokio runtime, its type's lifetime must be `'static`. This means that the spawned task must not contain any references to data owned outside the task." The tutorial's example:

```console runnable
$ cat src/main.rs
use tokio::task;

#[tokio::main]
async fn main() {
    let v = vec![1, 2, 3];

    task::spawn(async {
        println!("Here's a vec: {:?}", v);
    });
}
$ cargo build -q
error[E0373]: async block may outlive the current function, but it borrows `v`, which is owned by the current function
 --> src/main.rs:7:17
  |
7 |     task::spawn(async {
  |                 ^^^^^ may outlive borrowed value `v`
8 |         println!("Here's a vec: {:?}", v);
  |                                        - `v` is borrowed here
  |
  = note: async blocks are not executed immediately and must either take a reference or ownership of outside variables they use
help: to force the async block to take ownership of `v` (and any other referenced variables), use the `move` keyword
  |
7 |     task::spawn(async move {
  |                       ++++
```

- E0373: the async block uses `v`, and without `move` it borrows `v`. `main` owns `v`, and the task may outlive `main`'s use of it, as the last section showed.
- The `help` has the fix the tutorial uses, `async move`, and the `note` says why the borrow happens at all: async blocks ``must either take a reference or ownership of outside variables they use``.

```console runnable
$ sed -n '7p' src/main.rs
    task::spawn(async move {
$ cargo run -q
Here's a vec: [1, 2, 3]
```

`move` moves each variable the block uses. In a loop, the first task takes it, and the next has nothing to take:

```console runnable
$ cat src/main.rs
#[tokio::main]
async fn main() {
    let names = vec!["ana".to_string(), "bo".to_string()];

    let mut handles = Vec::new();
    for n in 0..2 {
        handles.push(tokio::spawn(async move {
            println!("task {n} sees {} names", names.len());
        }));
    }
    for handle in handles {
        handle.await.unwrap();
    }
}
$ cargo build -q
error[E0382]: use of moved value: `names`
 --> src/main.rs:7:35
  |
3 |     let names = vec!["ana".to_string(), "bo".to_string()];
  |         ----- move occurs because `names` has type `Vec<String>`, which does not implement the `Copy` trait
...
6 |     for n in 0..2 {
  |     ------------- inside of this loop
7 |         handles.push(tokio::spawn(async move {
  |                                   ^^^^^^^^^^ value moved here, in previous iteration of loop
8 |             println!("task {n} sees {} names", names.len());
  |                                                ----- use occurs due to use in coroutine
  |
help: consider cloning the value before moving it into the closure
  |
7 ~         let value = names.clone();
8 ~         handles.push(tokio::spawn(async move {
9 ~             println!("task {n} sees {} names", value.len());
  |
```

- E0382, ``value moved here, in previous iteration of loop``: the first task owns `names`.
- The `help` suggests a clone per task, which copies the whole `Vec` each time.

"If a single piece of data must be accessible from more than one task concurrently, then it must be shared using synchronization primitives such as `Arc`." `Arc::clone` copies a pointer, and each task moves its own:

```console runnable
$ cat src/main.rs
use std::sync::Arc;

#[tokio::main]
async fn main() {
    let names = Arc::new(vec!["ana".to_string(), "bo".to_string()]);

    let mut handles = Vec::new();
    for n in 0..2 {
        // a second pointer to the same Vec, moved into the task
        let names = Arc::clone(&names);
        handles.push(tokio::spawn(async move {
            println!(
                "task {n} sees {} names, {} pointers",
                names.len(),
                Arc::strong_count(&names)
            );
        }));
    }
    for handle in handles {
        handle.await.unwrap();
    }
    println!(
        "main: {} pointer left, {:?}",
        Arc::strong_count(&names),
        names
    );
}
$ cargo run -q
task 0 sees 2 names, 3 pointers
task 1 sees 2 names, 2 pointers
main: 1 pointer left, ["ana", "bo"]
```

- Three `Arc`s to one `Vec`: `main`'s and one per task. Task 0 saw all 3. By the time task 1 counted, task 0 had ended and dropped its own, and at the end only `main`'s was left.
- `Arc` gives shared, read-only access. The next lesson adds a `Mutex` to change what it points to.

## The Send bound

A spawned task must also be `Send`: "This allows the Tokio runtime to move the tasks between threads while they are suspended at an `.await`." Module 18 met this error; here it is with the tutorial's example:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use tokio::task::yield_now;

#[tokio::main]
async fn main() {
    tokio::spawn(async {
        let rc = Rc::new("hello");

        // `rc` is used after `.await`. It must be persisted to
        // the task's state.
        yield_now().await;

        println!("{}", rc);
    });
}
$ cargo build -q
error: future cannot be sent between threads safely
   --> src/main.rs:6:5
    |
  6 | /     tokio::spawn(async {
  7 | |         let rc = Rc::new("hello");
...   |
 13 | |         println!("{}", rc);
 14 | |     });
    | |______^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:6:18: 6:23}`, the trait `Send` is not implemented for `Rc<&str>`
note: future is not `Send` as this value is used across an await
   --> src/main.rs:11:21
    |
  7 |         let rc = Rc::new("hello");
    |             -- has type `Rc<&str>` which is not `Send`
...
 11 |         yield_now().await;
    |                     ^^^^^ await occurs here, with `rc` maybe used later
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
```

- The task holds `rc`, an `Rc<&str>`, at the `.await`, because it's used after it. An `Rc` isn't `Send`, so the task isn't, and `tokio::spawn` asks for `F: Future + Send + 'static`.

A block that ends before the `.await` drops `rc` there, and the task is `Send`:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use tokio::task::yield_now;

#[tokio::main]
async fn main() {
    tokio::spawn(async {
        // The scope forces `rc` to drop before `.await`.
        {
            let rc = Rc::new("hello");
            println!("{}", rc);
        }

        // `rc` is no longer used. It is **not** persisted when
        // the task yields to the scheduler
        yield_now().await;
    })
    .await
    .unwrap();
}
$ cargo run -q
hello
```

## Storing values

The tutorial's next server reads commands in a loop and keeps values in a `HashMap`: `SET` inserts, `GET` looks up.

```console runnable
$ cat src/main.rs
use mini_redis::{Connection, Frame};
use tokio::net::{TcpListener, TcpStream};

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    loop {
        let (socket, _) = listener.accept().await.unwrap();
        tokio::spawn(async move {
            process(socket).await;
        });
    }
}

async fn process(socket: TcpStream) {
    use mini_redis::Command::{self, Get, Set};
    use std::collections::HashMap;

    // A hashmap is used to store data
    let mut db = HashMap::new();

    // Connection, provided by `mini-redis`, handles parsing frames from
    // the socket
    let mut connection = Connection::new(socket);

    // Use `read_frame` to receive a command from the connection.
    while let Some(frame) = connection.read_frame().await.unwrap() {
        let response = match Command::from_frame(frame).unwrap() {
            Set(cmd) => {
                // The value is stored as `Vec<u8>`
                db.insert(cmd.key().to_string(), cmd.value().to_vec());
                Frame::Simple("OK".to_string())
            }
            Get(cmd) => {
                if let Some(value) = db.get(cmd.key()) {
                    // `Frame::Bulk` expects data to be of type `Bytes`. This
                    // type will be covered later in the tutorial. For now,
                    // `&Vec<u8>` is converted to `Bytes` using `into()`.
                    Frame::Bulk(value.clone().into())
                } else {
                    Frame::Null
                }
            }
            cmd => panic!("unimplemented {:?}", cmd),
        };

        // Write the response to the client
        connection.write_frame(&response).await.unwrap();
    }
}
$ cargo build -q
$ cargo run -q --example hello-redis

thread 'main' (198803) panicked at examples/hello-redis.rs:6:62:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `while let Some(frame)` reads frames until the client closes the connection, so one connection can send many commands.
- `Command::from_frame` turns a frame into a mini-redis `Command`, and the `match` handles `Set` and `Get`. The value is stored as a `Vec<u8>`, and goes back as a `Frame::Bulk`.
- `Frame::Simple("OK")` is `SET`'s answer, `Frame::Null` the answer for a missing key.

The client's `set` then `get` worked, on one connection. `mini-redis-cli` opens a new connection for each command:

```console runnable
$ mini-redis-cli --port 8080 get hello
(nil)
$ mini-redis-cli --port 8080 set lang rust
OK
$ mini-redis-cli --port 8080 get lang
(nil)
```

- `get hello`, which the example had just set: `(nil)`. `set lang rust`, then `get lang`: `(nil)`.
- `db` is a local variable of `process`, so each connection's task has a `HashMap` of its own, gone when the connection closes. "The values are not shared between connections." The next lesson shares one.

## A panic in a task

Any other command reaches `cmd => panic!("unimplemented {:?}", cmd)`. A client that publishes a message:

```console runnable
$ cat examples/publish.rs
use mini_redis::{Result, client};

#[tokio::main]
async fn main() -> Result<()> {
    let mut client = client::connect("127.0.0.1:8080").await?;
    let subscribers = client.publish("news", "hello".into()).await?;
    println!("{subscribers} subscribers got it");
    Ok(())
}
$ cargo run -q --example publish; echo "exit status: $?"
Error: Custom { kind: ConnectionReset, error: "connection reset by server" }
exit status: 1
$ mini-redis-cli --port 8080 set lang rust
OK
```

The server's terminal:

```console runnable
$ cargo run -q

thread 'tokio-rt-worker' (198801) panicked at src/main.rs:45:20:
unimplemented Publish(Publish { channel: "news", message: b"hello" })
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The task serving the publish panicked, on a worker thread, and its connection closed: the client read ``connection reset by server``.
- The server went on: the next `set` got `OK`. The panic ended one task, the way `JoinError::Panic` showed, and nothing awaited its handle to see it.
- Before the `tokio::spawn`, `process` ran in `main`'s own task, and the same panic would have stopped the server.

## Check yourself

```quiz
id: addr-in-use
question: "The server panicked with `AddrInUse` when you ran it. What was wrong?"
options:
  - text: "Another program, the mini-redis server, already listened on 127.0.0.1:8080"
    correct: true
  - text: "Port 8080 needs root"
    why: "Only ports below 1024 do. The error was ``Address already in use``."
  - text: "`TcpListener::bind` must be called outside `#[tokio::main]`"
    why: "It's an `async fn`, called and awaited inside the async main."
explain: "Stop the other server, or bind another port; this sandbox keeps 8080 to 8089 for yours."
```

```quiz
id: silent-client
question: "With `nc 127.0.0.1 8080` connected and silent, why did the client get no answer from the first server?"
options:
  - text: "The loop awaited `process` for `nc`'s connection, which waits for a frame, and didn't call `accept` again until it finished"
    correct: true
  - text: "The server has only one worker thread"
    why: "It had two, but there was one task: the loop itself, stuck at `read_frame().await`."
  - text: "`nc` blocked the port"
    why: "The client connected; the kernel queued its connection. Nothing accepted it."
explain: "\"It processes inbound requests one at a time.\" A task per connection fixes it."
```

```quiz
id: join-error-kinds
question: "When does awaiting a `JoinHandle` give an `Err`?"
options:
  - text: "When the task panicked, or was cancelled, by `abort()` or by the runtime shutting down"
    correct: true
  - text: "When the task's output is a `Result::Err`"
    why: "The task's output, `Err` or not, comes back inside `Ok`. `JoinError` is about the task itself."
  - text: "Never: a panic in a task ends the program"
    why: "The runtime caught it: `Err(JoinError::Panic(Id(3), ...))`, and `main goes on`."
explain: "`is_panic()` and `is_cancelled()` say which."
```

```quiz
id: detached-dropped
question: "`main` spawned a task that prints after 100ms, dropped the handle, and returned after 10ms. Why did the task print nothing?"
options:
  - text: "The runtime shut down when `main` returned, and dropped the task before its 100ms were up"
    correct: true
  - text: "Dropping the `JoinHandle` cancelled the task"
    why: "Dropping it detaches the task. With `main` sleeping 500ms, the same task printed."
  - text: "A task only runs while something awaits its handle"
    why: "It \"will start running in the background immediately when spawn is called\"."
explain: "\"When a runtime is shutdown, all outstanding tasks are dropped, regardless of the lifecycle of that task.\""
```

```quiz
id: e0373-why
question: "Why did `task::spawn(async { println!(\"{:?}\", v) })` fail with E0373?"
options:
  - text: "Without `move` the block borrows `v`, and a spawned task must be `'static`: it may outlive `main`'s `v`"
    correct: true
  - text: "`Vec` isn't `Send`"
    why: "`Vec<i32>` is `Send`; with `move`, the same block compiled and ran."
  - text: "`println!` can't be used in a task"
    why: "It can: `Here's a vec: [1, 2, 3]` printed once the block was `async move`."
explain: "\"This means that the spawned task must not contain any references to data owned outside the task.\""
```

```quiz
id: share-across-tasks
question: "Two tasks spawned in a loop both need the same `Vec<String>`, and `main` uses it after. What works?"
options:
  - text: "Put it in an `Arc`, and move an `Arc::clone` into each task"
    correct: true
  - text: "`async move` in the loop"
    why: "The first task takes it: E0382, ``value moved here, in previous iteration of loop``."
  - text: "Borrow it with `&names` in each task"
    why: "A spawned task can't hold a borrow of `main`'s data: E0373."
explain: "Cloning the `Vec` for each task also works, at the cost of a copy each time; `Arc::clone` copies a pointer."
```

```quiz
id: per-connection-map
question: "`mini-redis-cli set lang rust`, then `mini-redis-cli get lang`, gave `(nil)`. Why?"
options:
  - text: "Each command was a new connection, and each connection's task had a `HashMap` of its own"
    correct: true
  - text: "`set` failed"
    why: "It answered `OK`: the value went into that connection's map, which was dropped when the connection closed."
  - text: "`get` needs the key as bytes"
    why: "The example's `set` then `get` on one connection found its value."
explain: "\"The values are not shared between connections.\""
```

```quiz
id: panic-in-task
question: "A publish made one connection's task panic. Why did the server keep running?"
options:
  - text: "The runtime caught the panic and ended only that task; the accept loop is another task"
    correct: true
  - text: "mini-redis catches panics"
    why: "`panic!` is in your `process`. Tokio caught it, as it did for `JoinError::Panic`."
  - text: "Panics on worker threads are ignored"
    why: "The task ended and its connection closed: ``connection reset by server``."
explain: "Without the `tokio::spawn`, `process` runs in `main`'s task, and the same panic stops the server."
```

```command
id: run-example
question: "Run the package's example program `hello-redis`, in `examples/hello-redis.rs`."
accept: ["cargo run --example hello-redis"]
pattern: '^cargo run( -q| --quiet)? --example( |=)hello-redis$'
placeholder: cargo run …
```

```command
id: silent-nc
question: "Connect to port 8080 on this machine with netcat, to hold a connection open without sending anything."
accept: ["nc 127.0.0.1 8080", "nc localhost 8080"]
pattern: '^(nc|netcat) (127\.0\.0\.1|localhost) 8080$'
placeholder: nc …
```

## Practice

```task
id: task-per-connection
title: A task per connection
goal: |
  `~/lab/kv-server` is the lesson's server, on port 8081. It serves one connection at a time: while a client is connected and silent, the next waits, and a command it doesn't handle stops the whole server.

  Make it serve each connection in a task of its own, so that:

  - a client gets its answer while another client is connected and silent;
  - a connection whose command panics, such as a `PUBLISH`, doesn't stop the server.

  Keep the `HashMap` per connection; the next lesson shares one. To try it: `cargo run` in one terminal, `nc 127.0.0.1 8081` in a second, and `mini-redis-cli --port 8081 set lang rust` in a third answers `OK`.
hints:
  - "The loop awaits `process(socket)`. `tokio::spawn(async move { process(socket).await; });` runs it in a task instead, and the loop goes back to `accept` at once."
  - "Don't await the `JoinHandle` in the loop: that waits for the connection to end, as before."
folder: /home/learner/lab/kv-server
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/kv-server/Cargo.toml ]; then
    pkg /home/learner/lab/kv-server
    cat > /home/learner/lab/kv-server/src/main.rs <<'RS'
  use mini_redis::{Connection, Frame};
  use tokio::net::{TcpListener, TcpStream};

  #[tokio::main]
  async fn main() {
      let listener = TcpListener::bind("127.0.0.1:8081").await.unwrap();

      loop {
          let (socket, _) = listener.accept().await.unwrap();
          process(socket).await;
      }
  }

  async fn process(socket: TcpStream) {
      use mini_redis::Command::{self, Get, Set};
      use std::collections::HashMap;

      // values stored by this connection
      let mut db = HashMap::new();
      let mut connection = Connection::new(socket);

      while let Some(frame) = connection.read_frame().await.unwrap() {
          let response = match Command::from_frame(frame).unwrap() {
              Set(cmd) => {
                  db.insert(cmd.key().to_string(), cmd.value().to_vec());
                  Frame::Simple("OK".to_string())
              }
              Get(cmd) => {
                  if let Some(value) = db.get(cmd.key()) {
                      Frame::Bulk(value.clone().into())
                  } else {
                      Frame::Null
                  }
              }
              cmd => panic!("unimplemented {:?}", cmd),
          };
          connection.write_frame(&response).await.unwrap();
      }
  }
  RS
  fi
checks:
  - name: a client gets its answer while another is connected and silent
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/kv-server || exit 1
      cargo build -q 2>/var/cache/sy-grade/kv-server.err || { grep -m 1 -E '^error' /var/cache/sy-grade/kv-server.err; exit 0; }
      start_bin ./target/debug/kv-server 8081 || exit 0
      # a client that connects and sends nothing
      nc -d 127.0.0.1 8081 >/dev/null 2>&1 &
      quiet=$!
      tries=0
      until ss -Htn state established '( dport = :8081 )' | grep -q 8081; do
        tries=$((tries + 1)); [ $tries -ge 100 ] && { echo "nc didn't connect"; break; }
        sleep 0.1
      done
      timeout 5 mini-redis-cli --port 8081 set lang rust 2>&1 || echo "no answer within 5s while another client was connected"
      kill $quiet 2>/dev/null; wait $quiet 2>/dev/null
      stop_bin
    expect: "OK"
    timeout: 300
  - name: a command that panics leaves the server running
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/kv-server || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/kv-server 8081 || exit 0
      # PUBLISH news hello, as a Redis frame: the server doesn't handle it, and panics
      printf '*3\r\n$7\r\npublish\r\n$4\r\nnews\r\n$5\r\nhello\r\n' | timeout 5 nc -q 1 127.0.0.1 8081 >/dev/null 2>&1
      timeout 5 mini-redis-cli --port 8081 set lang rust 2>&1 | head -n 1
      stop_bin
    expect: "OK"
    timeout: 300
solution: |
  cd /home/learner/lab/kv-server
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""        let (socket, _) = listener.accept().await.unwrap();
          process(socket).await;""", """        let (socket, _) = listener.accept().await.unwrap();
          // each connection in a task of its own: the loop is back at accept at once
          tokio::spawn(async move {
              process(socket).await;
          });""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: join-errors
title: Lookups that may panic
goal: |
  In `~/lab/lookups`, `lookup(id)` in `src/lib.rs` takes 50ms, and panics for an id over 100. `lookup_all(ids)` is meant to look up all the ids at once, each in a task of its own, and give, for each id in order, `Ok` with the user, or `Err("lookup of ID panicked")` for one whose lookup panicked. It looks them up one after another instead, and the first panic ends the program.

  Fix `lookup_all`. Don't change `lookup`. `cargo run` prints, on standard output:

  ```
  7: Ok("user-7")
  101: Err("lookup of 101 panicked")
  42: Ok("user-42")
  ```

  The panic's own message still goes to standard error. A test also checks that 20 lookups take about 50ms, not 1000.
hints:
  - "Spawn every lookup first, keeping each id with its `JoinHandle`: `tokio::spawn(lookup(id))`. Await the handles after, in order."
  - "`handle.await` is `Err(err)` when the task panicked: `err.is_panic()` says so. Map that to `Err(format!(\"lookup of {id} panicked\"))`."
folder: /home/learner/lab/lookups
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lookups/Cargo.toml ]; then
    pkg /home/learner/lab/lookups
    cat > /home/learner/lab/lookups/src/lib.rs <<'RS'
  use std::time::Duration;

  /// Looks up the user with this id. It takes 50ms, and panics for an id over 100.
  pub async fn lookup(id: u32) -> String {
      tokio::time::sleep(Duration::from_millis(50)).await;
      assert!(id <= 100, "no user {id}");
      format!("user-{id}")
  }

  /// Looks up all the ids at once, each in a task of its own. For each id, in order, gives Ok
  /// with the user, or Err("lookup of ID panicked") if its lookup panicked.
  pub async fn lookup_all(ids: &[u32]) -> Vec<Result<String, String>> {
      let mut results = Vec::new();
      for &id in ids {
          results.push(Ok(lookup(id).await));
      }
      results
  }
  RS
    cat > /home/learner/lab/lookups/src/main.rs <<'RS'
  #[tokio::main]
  async fn main() {
      let ids = [7, 101, 42];
      let results = lookups::lookup_all(&ids).await;
      for (id, result) in ids.iter().zip(results) {
          println!("{id}: {result:?}");
      }
  }
  RS
  fi
checks:
  - name: cargo run gives each id's user, or the panic as an Err
    run: |
      cd /home/learner/lab/lookups || exit 1
      cargo build -q 2>/var/cache/sy-grade/lookups.err || { grep -m 1 -E '^error' /var/cache/sy-grade/lookups.err; exit 0; }
      timeout 20 ./target/debug/lookups 2>/var/cache/sy-grade/lookups.run || { echo "it ended with:"; grep -m 1 -A 1 panicked /var/cache/sy-grade/lookups.run | tail -n 1; }
    expect: |
      7: Ok("user-7")
      101: Err("lookup of 101 panicked")
      42: Ok("user-42")
    timeout: 300
  - name: lookup_all runs the lookups at once, and turns panics into errors
    run: |
      # a test of the learner's library, on paused time: the sleeps take no real time
      d=/var/cache/sy-grade/lookups
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/lookups/src /home/learner/lab/lookups/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/all.rs <<'RS'
      use lookups::lookup_all;
      use std::time::Duration;
      use tokio::time::Instant;

      #[tokio::test(start_paused = true)]
      async fn twenty_at_once_with_panics_as_errors() {
          let ids: Vec<u32> = (95..115).collect();
          let started = Instant::now();
          let results = lookup_all(&ids).await;
          let took = started.elapsed();
          assert_eq!(results.len(), 20);
          for (id, result) in ids.iter().zip(&results) {
              if *id <= 100 {
                  assert_eq!(result, &Ok(format!("user-{id}")));
              } else {
                  assert_eq!(result, &Err(format!("lookup of {id} panicked")));
              }
          }
          assert!(took < Duration::from_millis(200), "20 lookups of 50ms took {took:?}");
      }
      RS
      if timeout 100 cargo test -q --test all >/dev/null 2>&1; then echo "at once, panics as errors"; else echo "the test fails"; fi
    expect: "at once, panics as errors"
    timeout: 300
solution: |
  cd /home/learner/lab/lookups
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    let mut results = Vec::new();
      for &id in ids {
          results.push(Ok(lookup(id).await));
      }
      results""", """    // every lookup starts now, in a task of its own
      let handles: Vec<_> = ids.iter().map(|&id| (id, tokio::spawn(lookup(id)))).collect();
      let mut results = Vec::new();
      for (id, handle) in handles {
          results.push(match handle.await {
              Ok(user) => Ok(user),
              Err(err) if err.is_panic() => Err(format!("lookup of {id} panicked")),
              Err(err) => Err(err.to_string()),
          });
      }
      results""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: greeters
title: A template for every task
goal: |
  `src/main.rs` in `~/lab/greeters` spawns a task per name, each filling in a greeting from `template`, and prints the template at the end. It doesn't compile: the tasks borrow `template`.

  Make it compile and run. Keep the tasks, and keep the last line printing the template. `cargo run` prints:

  ```
  hello, ana! welcome to tokio
  hello, bo! welcome to tokio
  hello, cy! welcome to tokio
  template: hello, {name}! welcome to tokio
  ```
hints:
  - "The compiler's first suggestion is `async move`, which moves `template` into the first task, and the loop's next task has none: E0382."
  - "Give each task its own: `let template = template.clone();` before the `tokio::spawn`, or an `Arc<String>` and an `Arc::clone` per task. Then `async move`."
folder: /home/learner/lab/greeters
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/greeters/Cargo.toml ]; then
    pkg /home/learner/lab/greeters
    cat > /home/learner/lab/greeters/src/main.rs <<'RS'
  use std::time::Duration;

  #[tokio::main]
  async fn main() {
      let template = String::from("hello, {name}! welcome to tokio");
      let names = ["ana", "bo", "cy"];

      let mut handles = Vec::new();
      for name in names {
          handles.push(tokio::spawn(async {
              tokio::time::sleep(Duration::from_millis(10)).await;
              template.replace("{name}", name)
          }));
      }
      for handle in handles {
          println!("{}", handle.await.unwrap());
      }
      println!("template: {template}");
  }
  RS
  fi
checks:
  - name: cargo run prints the three greetings and the template
    run: |
      cd /home/learner/lab/greeters || exit 1
      cargo build -q 2>/var/cache/sy-grade/greeters.err || { grep -m 1 -E '^error' /var/cache/sy-grade/greeters.err; exit 0; }
      timeout 20 ./target/debug/greeters 2>&1 | head -n 6
    expect: |
      hello, ana! welcome to tokio
      hello, bo! welcome to tokio
      hello, cy! welcome to tokio
      template: hello, {name}! welcome to tokio
    timeout: 300
  - name: the greetings are made in spawned tasks
    run: |
      cd /home/learner/lab/greeters || exit 1
      if grep -q 'tokio::spawn' src/main.rs; then echo "spawns tasks"; else echo "src/main.rs doesn't call tokio::spawn any more"; fi
    expect: "spawns tasks"
solution: |
  cd /home/learner/lab/greeters
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""        handles.push(tokio::spawn(async {""", """        // each task gets a template of its own
          let template = template.clone();
          handles.push(tokio::spawn(async move {""")
  open(p, "w").write(t)
  PY
  cargo run
```
