---
id: async-server
title: "An async server"
summary: "The same server on tokio: an `async fn main`, `accept().await`, and a task per connection with `tokio::spawn`. Fifty `/sleep`s at once all finish in five seconds, on a runtime of two worker threads, where the pool would take 65. Then what a blocking call does to it: `std::thread::sleep` on a worker holds up `/`, on the multi-thread runtime and more so on `current_thread`, and `spawn_blocking` moves the wait off the runtime. Last, the graceful shutdown again, on Ctrl-C this time: `tokio::select!` on `accept` and `signal::ctrl_c`, the listener dropped first, and a `TaskTracker` that waits for the requests still running."
minutes: 50
objectives:
  - "Rewrite the server on tokio: `#[tokio::main]`, `TcpListener::accept`, `tokio::spawn`, and the async versions of reading a line, reading a file and writing"
  - "Count the threads of the async server under load, and explain the worker threads and the blocking pool"
  - "Explain what a blocking call does on a runtime worker, on the multi-thread and the current-thread runtime, and move it off with `spawn_blocking`"
  - "Shut the server down on Ctrl-C: `tokio::select!` on `accept` and `signal::ctrl_c`, drop the listener, and wait for the connections with a `TaskTracker`"
  - "Compare the thread pool and the async server: threads, how many requests run at once, blocking, and shutdown"
sources:
  - title: "Tokio tutorial, Spawning"
    url: https://tokio.rs/tokio/tutorial/spawning
  - title: "tokio, Struct tokio::net::TcpListener"
    url: https://docs.rs/tokio/latest/tokio/net/struct.TcpListener.html
  - title: "tokio, Trait tokio::io::AsyncBufReadExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncBufReadExt.html
  - title: "tokio, Function tokio::task::spawn_blocking"
    url: https://docs.rs/tokio/latest/tokio/task/fn.spawn_blocking.html
  - title: "tokio-util, Struct tokio_util::task::TaskTracker"
    url: https://docs.rs/tokio-util/latest/tokio_util/task/struct.TaskTracker.html
resources:
  - title: "tokio, Attribute Macro tokio::main"
    url: https://docs.rs/tokio/latest/tokio/attr.main.html
    kind: reference
    note: "The runtime `#[tokio::main]` builds, its `flavor` and its `worker_threads`."
  - title: "tokio, Module tokio::fs"
    url: https://docs.rs/tokio/latest/tokio/fs/index.html
    kind: reference
    note: "Why tokio's file functions run on the blocking pool: most systems have no asynchronous file API."
  - title: "tokio, Function tokio::signal::ctrl_c"
    url: https://docs.rs/tokio/latest/tokio/signal/fn.ctrl_c.html
    kind: reference
    note: "The future that completes on Ctrl-C, and the handler it leaves installed for the rest of the process."
  - title: "tokio, Struct tokio::runtime::Builder"
    url: https://docs.rs/tokio/latest/tokio/runtime/struct.Builder.html
    kind: reference
    note: "`max_blocking_threads` and `thread_keep_alive`: how many blocking threads the runtime may start, and how long an idle one stays."
---

## The other way

The Book built a thread pool, and named the other ways it could have gone: "There are multiple techniques we could use to avoid requests backing up behind a slow request, including using async as we did Chapter 17; the one we'll implement is a thread pool." And: "Other options you might explore are the fork/join model, the single-threaded async I/O model, and the multithreaded async I/O model."

This lesson builds the multithreaded async I/O model, with tokio, the runtime of [[tokio]]. A new package beside `~/lab/hello`, with the same two pages:

```console runnable
$ cargo new hello-async
    Creating binary (application) `hello-async` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cp ../hello/hello.html ../hello/404.html .
$ cargo add tokio@1.53.3 -F full
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + bytes
             + fs
             + full
             + io-std
             + io-util
             + libc
             + macros
             + net
             + parking_lot
             + process
             + rt
             + rt-multi-thread
             + signal
             + signal-hook-registry
             + socket2
             + sync
             + time
             + tokio-macros
             - io-uring
             - mio
             - schedule-latency
             - taskdump
             - test-util
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 24 packages to highest Rust 1.99.0 compatible versions
```

- `cargo new hello-async` makes the package; `cp` copies `hello.html` and `404.html` from the last project.
- `cargo add tokio@1.53.3 -F full` adds tokio with its `full` feature. The `+` lines are the features that turns on: among them `net` for TCP, `fs` for files, `io-util` for the reading and writing helpers, `time`, `signal`, `macros` for `#[tokio::main]`, and `rt-multi-thread`, the runtime with worker threads. The `-` lines are features that stay off.
- `Locking 24 packages`: tokio and what it depends on, written to `Cargo.lock`.

## The server on tokio

Listing 21-10's server, the one with `/sleep`, line for line on tokio:

```console runnable
$ cat src/main.rs
use std::time::Duration;

use tokio::{
    fs,
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    time,
};

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    loop {
        let (stream, _) = listener.accept().await.unwrap();

        tokio::spawn(handle_connection(stream));
    }
}

async fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&mut stream);
    let request_line = buf_reader.lines().next_line().await.unwrap().unwrap();

    let (status_line, filename) = match &request_line[..] {
        "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", "hello.html"),
        "GET /sleep HTTP/1.1" => {
            time::sleep(Duration::from_secs(5)).await;
            ("HTTP/1.1 200 OK", "hello.html")
        }
        _ => ("HTTP/1.1 404 NOT FOUND", "404.html"),
    };

    let contents = fs::read_to_string(filename).await.unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).await.unwrap();
}
$ cargo build -q
```

- `use tokio::{…}` brings in tokio's own `fs`, `io`, `net` and `time`, in place of std's. `AsyncBufReadExt` and `AsyncWriteExt` are the traits that add `lines` and `write_all` to tokio's readers and writers, as `BufRead` and `Write` did for std's.
- `#[tokio::main] async fn main()`: the attribute builds a runtime and runs `main`'s future on it. "This is the default flavor": the multi-thread runtime, with worker threads that run the tasks.
- `TcpListener::bind(…).await`: tokio's `bind` is an `async fn`.
- `listener.accept().await` waits for the next connection. "This function will yield once a new TCP connection is established. When established, the corresponding TcpStream and the remote peer's address will be returned." `let (stream, _)` keeps the stream and drops the address. std's `for stream in listener.incoming()` becomes a `loop` around it.
- `tokio::spawn(handle_connection(stream))`: calling an `async fn` gives a future, and `spawn` makes it a task that the runtime runs beside the others. No closure, no pool. The tutorial: "Tasks in Tokio are very lightweight. Under the hood, they require only a single allocation and 64 bytes of memory. Applications should feel free to spawn thousands, if not millions of tasks."
- `handle_connection` is an `async fn` now. Every call that waited in std waits with `.await`: reading the request line, `time::sleep` for `/sleep`, `fs::read_to_string`, and `write_all`.
- `BufReader::new(&mut stream)` is tokio's `BufReader`, and it needs `&mut`: tokio's reading traits take `&mut self`, and `&TcpStream` doesn't implement them.
- `lines().next_line().await.unwrap().unwrap()`. The two `unwrap`s are the other way round from std's. "The stream returned from this function will yield instances of io::Result<Option<String>>": the first `unwrap` is for a read error, the second for `None`, a connection that closed without sending anything. std's `lines().next()` gave `Option<io::Result<String>>`.
- `cargo build -q` printed nothing: no errors and no warnings.

`pgrep -x hello-async` gives the running server's pid. `/proc/<pid>/task` has a folder per thread of it, and each one's `comm` file holds that thread's name. `sort | uniq -c` counts the names:

```console runnable
$ ls /proc/$(pgrep -x hello-async)/task | wc -l; cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c
3
      1 hello-async
      2 tokio-rt-worker
$ nproc; cat /sys/fs/cgroup/cpu.max
4
200000 100000
```

- 3 threads. `hello-async` is the main thread, which keeps the program's name. The two `tokio-rt-worker` are the runtime's worker threads: "The default name is "tokio-rt-worker"."
- `nproc` says 4 CPUs, but `cpu.max` is the sandbox's limit, two CPUs' worth: tokio starts one worker per CPU the program may use, as [[tokio]] found.
- Listing 21-20's pool had 5: `main` and four workers.

## Requests

The page, a 404, and `/sleep` with `/` a second later, as in the last two lessons. `%{time_total}` is how long each request took, in seconds:

```console runnable
$ curl -sS http://127.0.0.1:8080/ | head -n 4; curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/nothing
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
404
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 0.000517s
/sleep: 200 after 5.006443s
$ cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c
      1 hello-async
      3 tokio-rt-worker
```

- The page and the 404, the same as from the std server.
- `/: 200 after 0.000517s`, while `/sleep` was still waiting: it came after 5.006443 seconds. The task in `/sleep` didn't hold a worker: `time::sleep(…).await` gave the thread back to the runtime, which woke the task again 5 seconds later.
- Three `tokio-rt-worker` now, one more than before. It isn't a worker: `fs::read_to_string` made it. "This operation is implemented by running the equivalent blocking operation on a separate thread pool using spawn_blocking."

The `fs` module says why: "Be aware that most operating systems do not provide asynchronous file system APIs. Because of that, Tokio will use ordinary blocking file operations behind the scenes. This is done using the spawn_blocking threadpool to run them in the background." That pool, the blocking pool, starts its threads when work comes, with the same name, and "Unlike the worker_threads, they are not always active and will exit if left idle for too long." "By default, the timeout for a thread is set to 10 seconds."

## Fifty at once

Fifty `/sleep`s at the same time, on a freshly started server. Each `curl` runs in the background and appends its time to `/var/tmp/t50`. One second in, the threads; then `wait` for all fifty, count the lines, and print the fastest and the slowest time:

```console runnable
$ rm -f /var/tmp/t50; for i in $(seq 50); do curl -sS -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/sleep >> /var/tmp/t50 & done; sleep 1; cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c; wait; wc -l < /var/tmp/t50; sort -n /var/tmp/t50 | sed -n '1p;$p'
      1 hello-async
      2 tokio-rt-worker
50
5.003590
5.035994
$ cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c
      1 hello-async
     20 tokio-rt-worker
```

- One second in: still 1 + 2 threads, with fifty connections open. Each is a task waiting in `time::sleep`, and a waiting task holds no thread.
- `50`: every request was answered. The fastest took 5.003590 seconds, the slowest 5.035994: all fifty in about one sleep.
- The pool of the last lessons runs four at a time: fifty would take 13 rounds of 5 seconds, 65 seconds. A thread per connection, two lessons back, took 51 threads.
- Afterwards, 20 `tokio-rt-worker`: the 2 workers and 18 blocking threads. The fifty sleeps ended together, and the fifty `fs::read_to_string` calls came at once. "Tokio will spawn more blocking threads when they are requested through this function until the upper limit configured on the Builder is reached." The limit is `max_blocking_threads`: "The default value is 512."

## A blocking call on a worker

`time::sleep(…).await` lets the worker go. `std::thread::sleep` doesn't: it stops the thread that calls it, and that thread is a runtime worker. Here `/sleep` uses it, and `time` leaves the `use`:

```console runnable
$ sed -n '/^use/,/^};/p; /GET \/sleep/,/}/p' src/main.rs
use std::{thread, time::Duration};

use tokio::{
    fs,
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
};
        "GET /sleep HTTP/1.1" => {
            thread::sleep(Duration::from_secs(5));
            ("HTTP/1.1 200 OK", "hello.html")
        }
$ cargo build -q
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 0.000900s
/sleep: 200 after 5.000597s
$ for i in 1 2 3 4; do curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & done; sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/sleep: 200 after 5.005765s
/: 200 after 3.997475s
/sleep: 200 after 5.006137s
/sleep: 200 after 10.007963s
/sleep: 200 after 10.007255s
```

- It compiles. Nothing in an `async fn` stops a blocking call.
- One `/sleep` and `/`: `/` came after 0.0009 seconds. One worker was stuck in `thread::sleep`, and the other served `/`.
- Four `/sleep`s, then `/` a second later. Two `/sleep`s took 5 seconds: they blocked both workers. `/` waited for a worker to come free: 3.997 seconds, from the second it was sent at to the fifth. The last two `/sleep`s waited for a worker too, then slept 5 seconds on it: 10 seconds.
- Which waiting task a freed worker takes first isn't fixed. In another run, `/` was third in line, after 9 seconds.

`spawn_blocking`'s documentation: "In general, issuing a blocking call or performing a lot of compute in a future without yielding is problematic, as it may prevent the executor from driving other futures forward." The pool's workers expected to block; a runtime's workers are shared by every task.

## One thread

`#[tokio::main(flavor = "current_thread")]` asks for the other runtime: "the single-threaded runtime known as the current_thread runtime". It's the Book's "single-threaded async I/O model". With the blocking sleep still in:

```console runnable
$ grep -n 'tokio::main' src/main.rs
9:#[tokio::main(flavor = "current_thread")]
$ cargo build -q
$ cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c
      1 hello-async
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 3.995653s
/sleep: 200 after 5.003149s
```

- `grep -n` finds the attribute on line 9.
- One thread, `hello-async`: the current-thread runtime runs every task on the thread that calls `block_on`, here the main thread.
- `/: 200 after 3.995653s`. That one thread was in `thread::sleep`, so nothing else ran until it ended: the single-threaded server of the first lesson again.

## spawn_blocking

The blocking call is still needed, it stands for work that has no async version, but it shouldn't run on the runtime's thread. `tokio::task::spawn_blocking` "Runs the provided closure on a thread where blocking is acceptable":

```console runnable
$ sed -n '/GET \/sleep/,/^        }/p' src/main.rs
        "GET /sleep HTTP/1.1" => {
            tokio::task::spawn_blocking(|| thread::sleep(Duration::from_secs(5)))
                .await
                .unwrap();
            ("HTTP/1.1 200 OK", "hello.html")
        }
$ cargo build -q
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; cat /proc/$(pgrep -x hello-async)/task/*/comm | sort | uniq -c; wait
/: 200 after 0.000785s
      1 hello-async
      2 tokio-rt-worker
/sleep: 200 after 5.004132s
```

- `spawn_blocking(|| thread::sleep(…))` hands the closure to the blocking pool and returns a `JoinHandle`. `.await` waits for it the async way: the task gives the thread back until the closure has finished.
- `.unwrap()`: awaiting a `JoinHandle` gives a `Result`, an `Err` if the closure panicked.
- Still on the current-thread runtime, `/` came after 0.000785 seconds.
- The threads, while `/sleep` waited: `hello-async` and two `tokio-rt-worker`, which are blocking threads: one in `thread::sleep`, one started for `/`'s `fs::read_to_string`. "Note that if you are using the single threaded runtime, this function will still spawn additional threads for blocking operations. The current-thread scheduler's single thread is only used for asynchronous code."

What `spawn_blocking` is for: "Use spawn_blocking for short-lived blocking operations" and "Use dedicated threads for long-lived or persistent blocking workloads". A blocking task can't be stopped once it has started: "Be aware that tasks spawned using spawn_blocking cannot be aborted because they are not async."

## Ctrl-C, gracefully

The pool's shutdown was `Drop`, after two requests, because Ctrl-C ended the process at once. A tokio program can wait for Ctrl-C itself, as in [[tokio]]'s last lesson, and then shut down: stop accepting, stop listening, and wait for the requests still running. Back to the multi-thread server, with tokio-util for its `TaskTracker`:

```console runnable
$ cargo add tokio-util@0.7.20 -F rt
    Updating crates.io index
      Adding tokio-util v0.7.20 to dependencies
             Features:
             + futures-util
             + rt
             - __docs_rs
             - codec
             - compat
             - full
             - futures-io
             - hashbrown
             - io
             - io-util
             - join-map
             - libc
             - net
             - slab
             - time
             - tracing
    Updating crates.io index
     Locking 7 packages to highest Rust 1.99.0 compatible versions
      Adding futures-core v0.3.34
      Adding futures-macro v0.3.34
      Adding futures-sink v0.3.34
      Adding futures-task v0.3.34
      Adding futures-util v0.3.34
      Adding slab v0.4.12
      Adding tokio-util v0.7.20
$ sed -n '1,/^}$/p' src/main.rs
use std::time::Duration;

use tokio::{
    fs,
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    signal, time,
};
use tokio_util::task::TaskTracker;

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();
    let tracker = TaskTracker::new();

    let shutdown = signal::ctrl_c();
    tokio::pin!(shutdown);

    loop {
        tokio::select! {
            accepted = listener.accept() => {
                let (stream, _) = accepted.unwrap();

                tracker.spawn(handle_connection(stream));
            }
            _ = &mut shutdown => {
                println!("Shutting down.");
                break;
            }
        }
    }

    // stop listening, then wait for the connections in progress
    drop(listener);
    tracker.close();
    tracker.wait().await;

    println!("Every connection is done.");
}
$ cargo build -q
```

- `cargo add tokio-util@0.7.20 -F rt`: `TaskTracker` is in tokio-util's `rt` feature.
- `TaskTracker::new()`, and `tracker.spawn` in place of `tokio::spawn`: "Spawn the provided future on the current Tokio runtime, and track it in this TaskTracker."
- `signal::ctrl_c()` is a future that "Completes when a "ctrl-c" notification is sent to the process." It's made once, before the loop, and every turn of the loop polls that same future through `&mut shutdown`. An `async fn`'s future isn't `Unpin`, and can be polled through `&mut` only once it's pinned: `tokio::pin!` pins it in place.
- `tokio::select!` waits on both and runs the branch of the first one that finishes. A connection: spawn its task, and loop. Ctrl-C: print `Shutting down.` and `break`. `accept` may lose the race safely: "If the method is used as a branch in tokio::select! and another branch completes first, then it is guaranteed that no new connections were accepted by this method."
- `drop(listener)` closes the socket first, the fix of the last lesson's practice: new connections are refused from here on.
- `tracker.close()`, then `tracker.wait().await`, which "Waits until this TaskTracker is both closed and empty": every connection's task has finished. `close` "allows wait futures to complete. It does not prevent you from spawning new tasks."

`kill -INT` sends `SIGINT`, what Ctrl-C sends, a second into a `/sleep`; half a second later, a new request:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; kill -INT $(pgrep -x hello-async); sleep 0.5; curl -sS -o /dev/null http://127.0.0.1:8080/; echo "a new request: curl exit status $?"; wait
curl: (7) Failed to connect to 127.0.0.1 port 8080 after 0 ms: Could not connect to server
a new request: curl exit status 7
/sleep: 200 after 5.006816s
$ pgrep -c -x hello-async
0
```

- The new request: `(7) Failed to connect`, at once. Nothing listened on 8080 any more.
- `/sleep: 200 after 5.006816s`: the request that was running got its page.
- `pgrep -c` counts 0: then the server ended.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello-async`
Shutting down.
Every connection is done.
```

- `Shutting down.` when `SIGINT` came, and `Every connection is done.` 4 seconds later, after `/sleep`'s task.

`SIGINT` didn't end the process this time: "On Unix platforms, the first time that a Signal instance is registered for a particular signal kind, an OS signal-handler is installed which replaces the default platform behavior when that signal is received, for the duration of the entire process." A second Ctrl-C during the wait does nothing, as [[tokio]] showed.

## Threads or tasks

| | The thread pool | tokio |
| --- | --- | --- |
| Threads | `main` and 4 workers, always | `main`, a worker per CPU, and blocking threads while there's work for them |
| Fifty `/sleep`s | 4 at a time: 65 seconds | all at once: 5 seconds |
| A blocking call | Holds one worker: that's what they're for | Holds a worker that every task shares; `spawn_blocking` moves it off |
| How many requests run at once | 4; the rest wait in the channel | No limit: every connection gets a task |
| Shutdown | `Drop` joins the workers | `select!` on `ctrl_c`, then a `TaskTracker` waits |

The pool's four threads were a limit as well as a cost: "There are never more than four threads created, so our system won't get overloaded if the server receives a lot of requests." The tokio server has no such limit, and nothing stops one slow client from holding a connection open forever. The next lesson adds both.

## Check yourself

```quiz
id: next-line-unwraps
question: "`buf_reader.lines().next_line().await.unwrap().unwrap()`: when does the second `unwrap` panic?"
options:
  - text: "When the client closed the connection without sending anything: `next_line` gave `Ok(None)`"
    correct: true
  - text: "When reading from the socket failed"
    why: "That's the first one. `next_line` gives `io::Result<Option<String>>`: the `Result` is unwrapped first."
  - text: "Never: tokio's `next_line` always has a line"
    why: "At the end of the stream it gives `None`, as std's `lines().next()` does."
explain: "std's `lines().next()` gives `Option<io::Result<String>>`, so its two `unwrap`s are the other way round."
```

```quiz
id: sleep-holds-no-worker
question: "The tokio server has two worker threads. A `/sleep` is waiting in `time::sleep(…).await`. How does `/` get answered at once?"
options:
  - text: "The `/sleep` task gave its worker back at `.await`; the runtime wakes it when the timer fires"
    correct: true
  - text: "The other worker was free; with two `/sleep`s, `/` would wait"
    why: "Fifty `/sleep`s at once still left the two workers free: all fifty finished in about 5 seconds."
  - text: "tokio starts a new thread for every `/sleep`"
    why: "One second into fifty `/sleep`s, the server had 3 threads."
explain: "A task waiting at `.await` holds no thread. That's why fifty waits fit on two workers."
```

```quiz
id: twenty-threads
question: "After fifty `/sleep`s, the server has 20 threads named `tokio-rt-worker`, and it had 2 before. What are the other 18?"
options:
  - text: "Blocking threads, started for the fifty `fs::read_to_string` calls that came at once"
    correct: true
  - text: "Worker threads the runtime added under load"
    why: "The number of workers is fixed when the runtime starts: one per CPU it may use, 2 here."
  - text: "One thread per connection still open"
    why: "Every connection had been answered and closed; and during the sleeps there were only 3 threads."
explain: "tokio's file functions run on the blocking pool, which starts threads as work comes and lets them go after 10 idle seconds."
```

```quiz
id: blocking-on-a-worker
question: "`/sleep` calls `std::thread::sleep(Duration::from_secs(5))` on the multi-thread runtime, with two workers. Four `/sleep`s, then `/` a second later. What happens to `/`?"
options:
  - text: "It waits for a worker to come free: about 4 seconds"
    correct: true
  - text: "It's answered at once: tokio moves blocking calls to other threads"
    why: "Nothing moves them: `thread::sleep` stops the worker that calls it. Only `spawn_blocking` moves work to the blocking pool."
  - text: "It's never answered"
    why: "The sleeps end after 5 seconds and the workers come free. `/` came after 3.997 seconds."
explain: "Two `/sleep`s held both workers; the other tasks waited for them, and two `/sleep`s took 10 seconds."
```

```quiz
id: current-thread-blocked
question: "With `#[tokio::main(flavor = \"current_thread\")]` and the blocking `thread::sleep`, `/` sent a second after `/sleep` takes 4 seconds. Why?"
options:
  - text: "The runtime runs every task on one thread, and that thread is in `thread::sleep`"
    correct: true
  - text: "The current-thread runtime runs one task at a time even when they `.await`"
    why: "Tasks that `.await` take turns on the one thread. Only a call that blocks the thread stops them all."
  - text: "The current-thread runtime starts no blocking threads"
    why: "It does: `spawn_blocking` there started threads beside the main one. This code just doesn't use it."
explain: "One thread, `hello-async`, and nothing else: the single-threaded server of the first lesson again."
```

```quiz
id: spawn-blocking-await
question: "`tokio::task::spawn_blocking(|| thread::sleep(Duration::from_secs(5))).await.unwrap();` on the current-thread runtime. What does the runtime's one thread do during those 5 seconds?"
options:
  - text: "It runs other tasks: the closure runs on a blocking thread, and the task waits for it at `.await`"
    correct: true
  - text: "It sleeps: `.await` waits for the closure"
    why: "`.await` gives the thread back until the `JoinHandle` is ready. `/` came after 0.000785 seconds."
  - text: "It runs the closure"
    why: "\"The current-thread scheduler's single thread is only used for asynchronous code.\""
explain: "The `unwrap` is for the `JoinHandle`'s `Result`: an `Err` if the closure panicked."
```

```quiz
id: select-accept-ctrl-c
question: "The loop is `tokio::select!` on `listener.accept()` and `&mut shutdown`, the `ctrl_c()` future. Ctrl-C comes while the loop waits for a connection. What happens?"
options:
  - text: "The `shutdown` branch runs and breaks the loop; `accept` is dropped without having accepted a connection"
    correct: true
  - text: "The loop waits for the next connection first, then shuts down"
    why: "`select!` runs the branch of whichever future finishes first, and drops the other."
  - text: "The process ends: `SIGINT`'s default action"
    why: "Once `ctrl_c()` is polled, tokio's handler replaces the default for the rest of the process."
explain: "`accept` is cancel safe: \"it is guaranteed that no new connections were accepted by this method\"."
```

```quiz
id: drop-listener-then-wait
question: "After the loop: `drop(listener); tracker.close(); tracker.wait().await;`. A `/sleep` is running, and a new request comes during the wait. What does it get?"
options:
  - text: "Refused at once, `(7) Failed to connect`; the `/sleep` still gets its page"
    correct: true
  - text: "The page: the tracker's tasks still run"
    why: "Nothing accepts it: the loop is over and the listener is closed."
  - text: "It waits, and is reset when the server ends"
    why: "That's what happens when the listener outlives the wait, as in the last lesson."
explain: "`wait` \"Waits until this TaskTracker is both closed and empty\": every connection's task has finished."
```

## Practice

```task
id: async-hello
title: The server on tokio
goal: |
  `~/lab/hello-async` has the std server of Listing 21-10, the one with `/sleep`, one request at a time, and its two pages. Its `Cargo.toml` already has tokio, with the `full` feature.

  Rewrite it on tokio so that requests don't wait for each other: `/` is answered while a `/sleep` waits, and many `/sleep`s at once all finish in about 5 seconds, on fewer threads than there are requests. It still answers `/` and `/sleep` with `hello.html`, and anything else with `404.html` and `404 NOT FOUND`.

  The checks start the server themselves: stop yours first.
hints:
  - "`#[tokio::main] async fn main()`, `TcpListener::bind(…).await`, then a `loop` around `listener.accept().await`, and `tokio::spawn(handle_connection(stream))` for each connection."
  - "`handle_connection` becomes an `async fn`: tokio's `BufReader::new(&mut stream)`, `lines().next_line().await`, `tokio::time::sleep(…).await`, `tokio::fs::read_to_string(…).await` and `write_all(…).await`, with `AsyncBufReadExt` and `AsyncWriteExt` in scope."
  - "`std::thread::sleep` holds a worker thread: with many `/sleep`s at once, they wait for each other again."
folder: /home/learner/lab/hello-async
setup: |
  @include shared/hello.sh
  hello_async 0
checks:
  - name: "`/` is answered while `/sleep` waits, and anything else is a 404"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-async || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-async.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-async.err; exit 0; }
      start_bin ./target/debug/hello-async 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-async.slept 2>&1 ) &
      slept=$!
      sleep 1
      s=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code} %{time_total}' http://127.0.0.1:8080/ 2>/var/cache/sy-grade/hello-async.curl)
      case $s in
      000*) echo "/: $(cat /var/cache/sy-grade/hello-async.curl)" ;;
      *) t=${s#* }; if [ "${t%%.*}" -lt 3 ]; then echo "/: ${s%% *}, at once"; else echo "/: ${s%% *} after ${t}s: it waited for /sleep"; fi ;;
      esac
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello-async.slept)"
      echo "/nothing: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/nothing 2>&1)"
      stop_bin
    expect: |
      /: 200, at once
      /sleep: 200
      /nothing: 404
    timeout: 300
  - name: "twenty `/sleep`s at once all finish in about 5 seconds, on fewer than 20 threads"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-async || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-async.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-async.err; exit 0; }
      start_bin ./target/debug/hello-async 8080 || exit 0
      rm -f /var/cache/sy-grade/hello-async.twenty
      start=$(date +%s)
      pids=
      for i in $(seq 20); do
        curl -sS --max-time 30 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/sleep >> /var/cache/sy-grade/hello-async.twenty 2>/dev/null &
        pids="$pids $!"
      done
      sleep 1
      threads=$(ls /proc/$bin/task | wc -l)
      wait $pids
      took=$(($(date +%s) - start))
      echo "answered: $(grep -c '^200$' /var/cache/sy-grade/hello-async.twenty) of 20"
      if [ $took -lt 9 ]; then echo "all in about one sleep"; else echo "they took $took seconds: a few at a time"; fi
      if [ "$threads" -lt 20 ]; then echo "threads: fewer than requests"; else echo "threads: $threads, for 20 requests"; fi
      stop_bin
    expect: |
      answered: 20 of 20
      all in about one sleep
      threads: fewer than requests
    timeout: 300
solution: |
  @include shared/hello.sh
  rm -rf /home/learner/lab/hello-async
  hello_async 1
  cd /home/learner/lab/hello-async
  cargo build
```

```task
id: unblock
title: Off the runtime's thread
goal: |
  `~/lab/hello-blocking` is the tokio server on the current-thread runtime, and its `/sleep` calls `std::thread::sleep`. That sleep stands for work that has no async version: a library that blocks, or a long computation. While it runs, the runtime's one thread runs nothing else, and `/` waits.

  Keep the blocking call, and keep `flavor = "current_thread"`, but run the call where blocking is acceptable, so that `/` is answered at once while a `/sleep` waits. `/sleep` must still take its 5 seconds.
hints:
  - "`tokio::task::spawn_blocking(closure)` runs the closure on the blocking pool and returns a `JoinHandle`."
  - "`.await` the `JoinHandle`, and `unwrap()` its `Result`, before answering."
folder: /home/learner/lab/hello-blocking
setup: |
  @include shared/hello.sh
  hello_async 2 /home/learner/lab/hello-blocking
checks:
  - name: "`/` is answered while `/sleep` blocks, and `/sleep` still takes 5 seconds"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-blocking || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-blocking.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-blocking.err; exit 0; }
      start_bin ./target/debug/hello-blocking 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code} %{time_total}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-blocking.slept 2>&1 ) &
      slept=$!
      sleep 1
      s=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code} %{time_total}' http://127.0.0.1:8080/ 2>/var/cache/sy-grade/hello-blocking.curl)
      case $s in
      000*) echo "/: $(cat /var/cache/sy-grade/hello-blocking.curl)" ;;
      *) t=${s#* }; if [ "${t%%.*}" -lt 3 ]; then echo "/: ${s%% *}, at once"; else echo "/: ${s%% *} after ${t}s: it waited for /sleep"; fi ;;
      esac
      wait $slept
      s=$(cat /var/cache/sy-grade/hello-blocking.slept)
      t=${s#* }
      if [ "${t%%.*}" -ge 4 ] 2>/dev/null; then echo "/sleep: ${s%% *}, after the sleep"; else echo "/sleep: $s"; fi
      stop_bin
    expect: |
      /: 200, at once
      /sleep: 200, after the sleep
    timeout: 300
  - name: "the blocking `thread::sleep` and the current-thread runtime are still there"
    run: |
      cd /home/learner/lab/hello-blocking || exit 1
      if grep -q -E 'thread::sleep\(' src/main.rs; then echo "thread::sleep: still there"; else echo "thread::sleep is gone: keep the blocking call, and run it off the runtime"; fi
      if grep -q -E 'flavor *= *"current_thread"' src/main.rs; then echo "current_thread: still there"; else echo "flavor = \"current_thread\" is gone: keep the runtime"; fi
    expect: |
      thread::sleep: still there
      current_thread: still there
solution: |
  cd /home/learner/lab/hello-blocking
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  old = """            thread::sleep(Duration::from_secs(5));"""
  assert old in t
  t = t.replace(old, """            tokio::task::spawn_blocking(|| thread::sleep(Duration::from_secs(5)))
                  .await
                  .unwrap();""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: async-graceful
title: Ctrl-C, gracefully
goal: |
  `~/lab/hello-graceful` is the tokio server of this lesson. Ctrl-C ends it at once, and cuts off any request it's answering.

  Make it shut down gracefully on Ctrl-C, `SIGINT`:

  - stop accepting, and stop listening at once: a new connection is refused;
  - wait for the requests still running, which get their answers;
  - then end, with exit status 0.

  Until Ctrl-C comes, it serves as before: `/` is answered while `/sleep` waits. The checks start the server themselves: stop yours first.
hints:
  - "`tokio::signal::ctrl_c()` is a future that completes on Ctrl-C. Make it once, before the loop, and `tokio::pin!` it; then `tokio::select!` on `listener.accept()` and `&mut shutdown` in the loop, and `break` on the second."
  - "To wait for the connections: `cargo add tokio-util@0.7.20 -F rt` and spawn them with a `tokio_util::task::TaskTracker`, then `close()` and `wait().await` it after the loop. Or keep them in a `tokio::task::JoinSet`."
  - "`drop(listener)` right after the loop, before the wait."
folder: /home/learner/lab/hello-graceful
setup: |
  @include shared/hello.sh
  hello_async 1 /home/learner/lab/hello-graceful
checks:
  - name: "on `SIGINT`, a new connection is refused, the running `/sleep` is answered, and the server ends with exit status 0"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-graceful || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-graceful.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-graceful.err; exit 0; }
      start_bin ./target/debug/hello-graceful 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-graceful.slept 2>&1 ) &
      slept=$!
      sleep 1
      kill -INT "$bin"
      sleep 0.5
      curl -sS --max-time 10 -o /dev/null http://127.0.0.1:8080/ 2>/dev/null
      echo "a request after SIGINT: curl exit status $?"
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello-graceful.slept)"
      ended_bin
    expect: |
      a request after SIGINT: curl exit status 7
      /sleep: 200
      exit status: 0
    timeout: 300
  - name: "until then, `/` is answered while `/sleep` waits"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-graceful || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-graceful.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-graceful.err; exit 0; }
      start_bin ./target/debug/hello-graceful 8080 || exit 0
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-graceful.slept 2>&1 ) &
      slept=$!
      sleep 1
      s=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code} %{time_total}' http://127.0.0.1:8080/ 2>/var/cache/sy-grade/hello-graceful.curl)
      case $s in
      000*) echo "/: $(cat /var/cache/sy-grade/hello-graceful.curl)" ;;
      *) t=${s#* }; if [ "${t%%.*}" -lt 3 ]; then echo "/: ${s%% *}, at once"; else echo "/: ${s%% *} after ${t}s: it waited for /sleep"; fi ;;
      esac
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello-graceful.slept)"
      stop_bin
    expect: |
      /: 200, at once
      /sleep: 200
    timeout: 300
solution: |
  @include shared/hello.sh
  rm -rf /home/learner/lab/hello-graceful
  hello_async 3 /home/learner/lab/hello-graceful
  cd /home/learner/lab/hello-graceful
  cargo build
```
