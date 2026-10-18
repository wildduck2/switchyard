---
id: thread-pool
title: "A thread pool"
summary: "One slow request holds up every other on a single-threaded server. This lesson shows it with a `/sleep` route and curl's timings, fixes it with a thread per connection, and counts the threads that makes: one per request, without a limit. Then it builds the Book's `ThreadPool` the way the Book does, from the compiler's errors: `E0433`, `E0599`, `E0382`, `E0277`. Four workers share one channel's receiver through `Arc<Mutex<…>>` and run the jobs `execute` sends. The lesson ends with the pool's limit at work, eight slow requests on four threads, and the `while let` that looks the same and makes one worker do everything."
minutes: 55
objectives:
  - "Show a slow request holding up a single-threaded server, and measure it with curl's `time_total`"
  - "Spawn a thread per connection, and explain why the Book limits the threads instead"
  - "Design `ThreadPool::new` and `execute` from the interface first, following the compiler's errors"
  - "Share one `mpsc` receiver among workers with `Arc<Mutex<Receiver<Job>>>`, and send them boxed `FnOnce` jobs"
  - "Explain why `while let` with `lock()` keeps the lock for the whole job, and what that does to the pool"
sources:
  - title: "The Rust Programming Language, From a Single-Threaded to a Multithreaded Server"
    url: https://doc.rust-lang.org/book/ch21-02-multithreaded.html
  - title: "std, Function std::thread::spawn"
    url: https://doc.rust-lang.org/std/thread/fn.spawn.html
  - title: "std, Struct std::thread::Builder"
    url: https://doc.rust-lang.org/std/thread/struct.Builder.html
  - title: "std, Module std::sync::mpsc"
    url: https://doc.rust-lang.org/std/sync/mpsc/index.html
  - title: "std, Struct std::sync::mpsc::Receiver"
    url: https://doc.rust-lang.org/std/sync/mpsc/struct.Receiver.html
  - title: "std, Struct std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
  - title: "std, Struct std::sync::Arc"
    url: https://doc.rust-lang.org/std/sync/struct.Arc.html
resources:
  - title: "Rust Error Codes Index"
    url: https://doc.rust-lang.org/error_codes/error-index.html
    kind: reference
    note: "The long explanations of E0433, E0599, E0382 and E0277, as `rustc --explain` prints them."
  - title: "threadpool"
    url: https://docs.rs/threadpool/latest/threadpool/
    kind: reference
    note: "A crate with a pool much like this one: a fixed number of workers, jobs sent over a channel, and `join` to wait for them."
  - title: "The Rust Reference, Temporary scopes"
    url: https://doc.rust-lang.org/reference/destructors.html#temporary-scopes
    kind: reference
    note: "Where each temporary is dropped: at the end of a `let` statement, or of the block a `while let`, `if let` or `match` controls."
---

## A slow request

The server from lesson 1 takes connections one at a time. A request that takes long holds every other back. Listing 21-10 adds one, `/sleep`, which sleeps five seconds before it answers. With three cases, the `if` becomes a `match`:

```console runnable
$ cat src/main.rs
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
    thread,
    time::Duration,
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let request_line = buf_reader.lines().next().unwrap().unwrap();

    let (status_line, filename) = match &request_line[..] {
        "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", "hello.html"),
        "GET /sleep HTTP/1.1" => {
            thread::sleep(Duration::from_secs(5));
            ("HTTP/1.1 200 OK", "hello.html")
        }
        _ => ("HTTP/1.1 404 NOT FOUND", "404.html"),
    };

    let contents = fs::read_to_string(filename).unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).unwrap();
}
$ cargo build -q
```

- `match &request_line[..]`: the arms are string literals, `&str`s, and `request_line` is a `String`. `&request_line[..]` is the whole `String` as a `&str`. "match doesn't do automatic referencing and dereferencing, like the equality method does."
- `thread::sleep(Duration::from_secs(5))` stops the thread for five seconds: the only thread there is.
- `_` matches everything else: the 404.

Run it, then `/sleep` in the background and `/` a second later. `-w` prints curl's `%{time_total}`, the seconds the request took:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/sleep: 200 after 5.010728s
/: 200 after 4.006537s
```

- `/` took 4 seconds, for a page the server answers in under a millisecond. It waited for `/sleep`'s five seconds to end, less the second curl started later.
- The order is the order they finished: `/` was answered right after `/sleep`, when the server got back to its loop.

## A thread per connection

The quickest fix, Listing 21-11: run each connection on a thread of its own.

```console runnable
$ sed -n 9,19p src/main.rs
fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        thread::spawn(|| {
            handle_connection(stream);
        });
    }
}
```

- `thread::spawn(|| { handle_connection(stream); })`: the closure owns `stream`, since `handle_connection` takes it by value, and runs on a new thread. The loop goes straight back to `incoming()`.

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 0.000637s
/sleep: 200 after 5.008846s
```

- `/` took under a millisecond, while `/sleep` slept on another thread.

But there's no limit. 50 requests for `/sleep` at once, and a second in, the server's threads: each is a folder in `/proc/<pid>/task`, and `pgrep -x hello` gives the pid:

```console runnable
$ for i in $(seq 50); do curl -sS -o /dev/null http://127.0.0.1:8080/sleep & done; sleep 1; ls /proc/$(pgrep -x hello)/task | wc -l; wait
51
$ ls /proc/$(pgrep -x hello)/task | wc -l
1
```

- 51 threads: `main` and one per request. Each has its own stack, and the kernel schedules each.
- When the 50 had ended, 1 thread was left.

The Book: "if we had our program create a new thread for each request as it came in, someone making 10 million requests to our server could wreak havoc by using up all our server's resources and grinding the processing of requests to a halt." So it builds a pool: "We'll limit the number of threads in the pool to a small number to protect us from DoS attacks".

## A thread pool

"A thread pool is a group of spawned threads that are ready and waiting to handle a task." A fixed number of threads wait; each connection becomes a job in a queue; each thread takes a job, runs it, and comes back for another. "With this design, we can process up to N requests concurrently, where N is the number of threads."

The Book designs the interface first, the code that uses the pool, and then lets the compiler say what's missing: "compiler-driven development". Listing 21-12 is `main` as it should look, with `pool.execute` in place of `thread::spawn`:

```console runnable
$ sed -n 9,20p src/main.rs
fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();
    let pool = ThreadPool::new(4);

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        pool.execute(|| {
            handle_connection(stream);
        });
    }
}
$ cargo check
error[E0433]: cannot find type `ThreadPool` in this scope
  --> src/main.rs:11:16
   |
11 |     let pool = ThreadPool::new(4);
   |                ^^^^^^^^^^ use of undeclared type `ThreadPool`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `hello` (bin "hello") due to 1 previous error
```

- `E0433`, ``cannot find type `ThreadPool` in this scope``: there's no `ThreadPool` anywhere yet.

The pool doesn't depend on HTTP, so it goes in a library crate: `src/lib.rs`, next to `src/main.rs` in the same package. The binary uses it as `hello::ThreadPool`, `hello` being the package's name:

```console runnable
$ cat src/lib.rs
pub struct ThreadPool;
$ head -n 8 src/main.rs
use hello::ThreadPool;
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
    thread,
    time::Duration,
};
$ cargo check
error[E0599]: no associated function or constant named `new` found for struct `ThreadPool` in the current scope
  --> src/main.rs:12:28
   |
12 |     let pool = ThreadPool::new(4);
   |                            ^^^ associated function or constant not found in `ThreadPool`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `hello` (bin "hello") due to 1 previous error
```

- `pub struct ThreadPool;` is a unit struct: no fields yet.
- `E0599`, ``no associated function or constant named `new` found``: the type exists, `new` doesn't.

`new` takes the number of threads. `usize`: a negative count makes no sense, and it will size a collection:

```console runnable
$ cat src/lib.rs
pub struct ThreadPool;

impl ThreadPool {
    pub fn new(size: usize) -> ThreadPool {
        ThreadPool
    }
}
$ cargo check
error[E0599]: no method named `execute` found for struct `ThreadPool` in the current scope
  --> src/main.rs:17:14
   |
17 |         pool.execute(|| {
   |         -----^^^^^^^ method not found in `ThreadPool`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `hello` (bin "hello") due to 1 previous error
```

- `E0599` again, for the method `execute` now.

`execute` will do what `thread::spawn` does, but on a pool thread, so its closure needs `spawn`'s bounds. `spawn`'s signature:

```rust
pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    where
        F: FnOnce() -> T,
        F: Send + 'static,
        T: Send + 'static,
```

- `FnOnce`: the thread calls the closure once. A pool's job runs once too.
- `Send`: the closure moves to another thread. `'static`: it borrows nothing that could end before the thread is done, since "we don't know how long the thread will take to execute."
- `T` is what the closure returns. A connection's closure returns nothing, so `execute` drops `T` and writes `FnOnce()`, short for `FnOnce() -> ()`.

```console runnable
$ cat src/lib.rs
pub struct ThreadPool;

impl ThreadPool {
    pub fn new(size: usize) -> ThreadPool {
        ThreadPool
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
    }
}
$ cargo check
    Checking hello v0.1.0 (/home/learner/lab/hello)
warning: unused variable: `size`
 --> src/lib.rs:4:16
  |
4 |     pub fn new(size: usize) -> ThreadPool {
  |                ^^^^ help: if this is intentional, prefix it with an underscore: `_size`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `f`
 --> src/lib.rs:8:30
  |
8 |     pub fn execute<F>(&self, f: F)
  |                              ^ help: if this is intentional, prefix it with an underscore: `_f`

warning: `hello` (lib) generated 2 warnings (run `cargo fix --lib -p hello` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- It compiles, with two warnings: `size` and `f` are unused. `execute` takes the closure and does nothing with it.

Run it and ask for `/`:

```console runnable
$ curl -sS http://127.0.0.1:8080/; echo "exit status: $?"
curl: (52) Empty reply from server
exit status: 52
```

- `(52) Empty reply from server`. `execute` dropped the closure without calling it, and the `stream` it owned with it, which closed the connection. The Book: "Our project compiles, but it does absolutely nothing!"

## Checking the size

Zero is a valid `usize`, and a pool of zero threads would never run a job. Listing 21-13 makes `new` panic on it, with `assert!`, and documents that in a `# Panics` section:

```console runnable
$ cat src/lib.rs
pub struct ThreadPool;

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        ThreadPool
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
    }
}
$ grep -n 'ThreadPool::new' src/main.rs
12:    let pool = ThreadPool::new(0);
$ cargo run -q; echo "exit status: $?"
warning: unused variable: `f`
  --> src/lib.rs:17:30
   |
17 |     pub fn execute<F>(&self, f: F)
   |                              ^ help: if this is intentional, prefix it with an underscore: `_f`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default


thread 'main' (489187) panicked at src/lib.rs:12:9:
assertion failed: size > 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
```

- `assertion failed: size > 0`, at `src/lib.rs:12:9`, the `assert!`. Exit status 101.
- `/// # Panics` is the doc comment section for when a function panics; `cargo doc` shows it with `new`.

The alternative the Book offers: `build`, which returns a `Result` instead, as `Config::build` did in minigrep. Its signature:

```rust
pub fn build(size: usize) -> Result<ThreadPool, PoolCreationError> {
```

The Book chooses the panic: "trying to create a thread pool without any threads should be an unrecoverable error." Practice writes `build`.

## Storing the threads

`thread::spawn` returns a `JoinHandle<T>`, the handle to wait for its thread with. A connection's closure returns `()`, so the pool will hold `JoinHandle<()>`s. Listing 21-14 makes room for them:

```console runnable
$ cat src/lib.rs
use std::thread;

pub struct ThreadPool {
    threads: Vec<thread::JoinHandle<()>>,
}

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        let mut threads = Vec::with_capacity(size);

        for _ in 0..size {
            // create some threads and store them in the vector
        }

        ThreadPool { threads }
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
    }
}
$ cargo check
    Checking hello v0.1.0 (/home/learner/lab/hello)
warning: variable does not need to be mutable
  --> src/lib.rs:18:13
   |
18 |         let mut threads = Vec::with_capacity(size);
   |             ----^^^^^^^
   |             |
   |             help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `f`
  --> src/lib.rs:27:30
   |
27 |     pub fn execute<F>(&self, f: F)
   |                              ^ help: if this is intentional, prefix it with an underscore: `_f`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: field `threads` is never read
 --> src/lib.rs:4:5
  |
3 | pub struct ThreadPool {
  |            ---------- field in this struct
4 |     threads: Vec<thread::JoinHandle<()>>,
  |     ^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `hello` (lib) generated 3 warnings (run `cargo fix --lib -p hello` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
```

- `Vec::with_capacity(size)`: "The with_capacity function performs the same task as Vec::new but with an important difference: It pre-allocates space in the vector."
- Three warnings, for what isn't written yet: `threads` is `mut` and never pushed to; `f` is unused; the field `threads` is never read.

But a thread from `thread::spawn` runs its closure as soon as it starts, and these threads need to wait for closures sent later. "The standard library's implementation of threads doesn't include any way to do that; we have to implement it manually." That's what a `Worker` is for.

## Workers

A `Worker` holds a thread and an `id`. "The Worker picks up code that needs to be run and runs the code in its thread." Listing 21-15 has the pool keep `Worker`s; each spawns its thread with an empty closure for now:

```console runnable
$ sed -n '/^struct Worker/,$p' src/lib.rs
struct Worker {
    id: usize,
    thread: thread::JoinHandle<()>,
}

impl Worker {
    fn new(id: usize) -> Worker {
        let thread = thread::spawn(|| {});

        Worker { id, thread }
    }
}
$ cargo check 2>&1 | grep -E '^(warning|error)|Finished'
warning: unused variable: `f`
warning: field `workers` is never read
warning: fields `id` and `thread` are never read
warning: `hello` (lib) generated 3 warnings (run `cargo fix --lib -p hello` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- The pool's field is now `workers: Vec<Worker>`, and `new`'s loop pushes `Worker::new(id)` for each `id` in `0..size`: the `id` tells the workers apart.
- `Worker` and its `new` aren't `pub`: code using the pool doesn't need them.
- `cargo check` passes, with warnings for the fields nothing reads yet. `grep` keeps the warnings' first lines.
- `thread::spawn` panics when the system can't make a thread: "Panics if the OS fails to create a thread; use Builder::spawn to recover from such errors." This lesson ends with `Builder`.

## A channel for the jobs

The queue of jobs is a channel. The Book's plan:

- The ThreadPool will create a channel and hold on to the sender.
- Each Worker will hold on to the receiver.
- The execute method will send the job it wants to execute through the sender.
- In its thread, the Worker will loop over its receiver and execute the closures of any jobs it receives.

Listing 21-16 makes the channel in `new` and keeps the `Sender`; Listing 21-17 gives each `Worker` the `Receiver`. `struct Job;` stands in for a job for now:

```console runnable
$ cat src/lib.rs
use std::{sync::mpsc, thread};

pub struct ThreadPool {
    workers: Vec<Worker>,
    sender: mpsc::Sender<Job>,
}

struct Job;

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        let (sender, receiver) = mpsc::channel();

        let mut workers = Vec::with_capacity(size);

        for id in 0..size {
            workers.push(Worker::new(id, receiver));
        }

        ThreadPool { workers, sender }
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
    }
}

struct Worker {
    id: usize,
    thread: thread::JoinHandle<()>,
}

impl Worker {
    fn new(id: usize, receiver: mpsc::Receiver<Job>) -> Worker {
        let thread = thread::spawn(|| {
            receiver;
        });

        Worker { id, thread }
    }
}
$ cargo check
error[E0382]: use of moved value: `receiver`
  --> src/lib.rs:26:42
   |
21 |         let (sender, receiver) = mpsc::channel();
   |                      -------- move occurs because `receiver` has type `std::sync::mpsc::Receiver<Job>`, which does not implement the `Copy` trait
...
25 |         for id in 0..size {
   |         ----------------- inside of this loop
26 |             workers.push(Worker::new(id, receiver));
   |                                          ^^^^^^^^ value moved here, in previous iteration of loop
   |
note: consider changing this parameter type in method `new` to borrow instead if owning the value isn't necessary
  --> src/lib.rs:45:33
   |
45 |     fn new(id: usize, receiver: mpsc::Receiver<Job>) -> Worker {
   |        --- in this method       ^^^^^^^^^^^^^^^^^^^ this parameter takes ownership of the value

warning: unused variable: `f`
  --> src/lib.rs:32:30
   |
32 |     pub fn execute<F>(&self, f: F)
   |                              ^ help: if this is intentional, prefix it with an underscore: `_f`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0382`.
warning: `hello` (lib) generated 1 warning
error: could not compile `hello` (lib) due to 1 previous error; 1 warning emitted
```

- `E0382`, ``use of moved value: `receiver` ``: the first pass of the loop moved `receiver` into the first `Worker::new`. ``value moved here, in previous iteration of loop``.
- `Receiver` isn't `Copy`, and it isn't `Clone` either: `mpsc` is "multi-producer, single-consumer". Many `Sender`s, one `Receiver`.
- The note, to borrow instead, wouldn't help: a borrow can't go into a thread that may outlive `new`.
- The warning after the error is the unused `f`, and `could not compile` counts both: `1 previous error; 1 warning emitted`.

Four threads need to share one `Receiver`, and `recv` takes `&self` but changes the queue, so only one should call it at a time. That's `Arc<Mutex<T>>`: "The Arc type will let multiple Worker instances own the receiver, and Mutex will ensure that only one Worker gets a job from the receiver at a time." Listing 21-18:

```console runnable
$ cat src/lib.rs
use std::{
    sync::{Arc, Mutex, mpsc},
    thread,
};

pub struct ThreadPool {
    workers: Vec<Worker>,
    sender: mpsc::Sender<Job>,
}

struct Job;

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        let (sender, receiver) = mpsc::channel();

        let receiver = Arc::new(Mutex::new(receiver));

        let mut workers = Vec::with_capacity(size);

        for id in 0..size {
            workers.push(Worker::new(id, Arc::clone(&receiver)));
        }

        ThreadPool { workers, sender }
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
    }
}

struct Worker {
    id: usize,
    thread: thread::JoinHandle<()>,
}

impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::spawn(|| {
            receiver;
        });

        Worker { id, thread }
    }
}
$ cargo check 2>&1 | grep -E '^(warning|error)|Finished'
warning: unused variable: `f`
warning: fields `workers` and `sender` are never read
warning: fields `id` and `thread` are never read
warning: path statement drops value
warning: `hello` (lib) generated 4 warnings (run `cargo fix --lib -p hello` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `Arc::new(Mutex::new(receiver))`, once; then `Arc::clone(&receiver)` for each `Worker`, which adds an owner and copies only the pointer.
- `Worker::new` takes `Arc<Mutex<mpsc::Receiver<Job>>>`.
- It compiles. `path statement drops value`: `receiver;` alone is a statement that moves the value into the closure and drops it. It's a placeholder until the loop of Listing 21-20.

## Jobs

A job is the closure `execute` gets. Each `execute` call can have a different closure type, and a channel carries one type, so the closure goes in a `Box` as a trait object: `Box<dyn FnOnce() + Send + 'static>`. Listing 21-19 names it `Job`, with a type alias, and sends it:

```console runnable
$ sed -n '/^type Job/p; /pub fn execute/,/^    }/p' src/lib.rs
type Job = Box<dyn FnOnce() + Send + 'static>;
    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
        let job = Box::new(f);

        self.sender.send(job).unwrap();
    }
$ cargo check 2>&1 | grep -E '^(warning|error)|Finished'
warning: field `workers` is never read
warning: fields `id` and `thread` are never read
warning: path statement drops value
warning: `hello` (lib) generated 3 warnings (run `cargo fix --lib -p hello` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `type Job = Box<dyn FnOnce() + Send + 'static>;` replaces `struct Job;`. `Job` is a shorter name for the type, nothing new.
- `Box::new(f)` boxes the closure, and Rust turns the `Box<F>` into a `Box<dyn …>` where `send` wants a `Job`.
- `self.sender.send(job).unwrap()`: `send` fails only when the receiver is gone, and the workers never stop yet.
- The warnings for `sender` and `f` went: they're used now.

The bounds on `F` are what make that turn possible. Without `Send + 'static`:

```console runnable
$ sed -n '/pub fn execute/,/^    }/p' src/lib.rs
    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce(),
    {
        let job = Box::new(f);

        self.sender.send(job).unwrap();
    }
$ cargo check
error[E0277]: `F` cannot be sent between threads safely
  --> src/lib.rs:43:26
   |
43 |         self.sender.send(job).unwrap();
   |                          ^^^ `F` cannot be sent between threads safely
   |
   = note: required for the cast from `Box<F>` to `Box<(dyn FnOnce() + Send + 'static)>`
help: consider further restricting type parameter `F` with trait `Send`
   |
39 |         F: FnOnce() + std::marker::Send,
   |                     +++++++++++++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `hello` (lib) due to 1 previous error
```

- `E0277`, ``F` cannot be sent between threads safely``: a `Job` is `Send`, so only a `Send` closure can become one. ``required for the cast from `Box<F>` to `Box<(dyn FnOnce() + Send + 'static)>` ``. The help adds `Send`; `'static` would come next.

## Workers that run jobs

Listing 21-20 gives each worker's thread its loop: take the lock, receive a job, run it.

```console runnable
$ sed -n '/^impl Worker/,$p' src/lib.rs
impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::spawn(move || {
            loop {
                let job = receiver.lock().unwrap().recv().unwrap();

                println!("Worker {id} got a job; executing.");

                job();
            }
        });

        Worker { id, thread }
    }
}
$ cargo build
   Compiling hello v0.1.0 (/home/learner/lab/hello)
warning: field `workers` is never read
 --> src/lib.rs:7:5
  |
6 | pub struct ThreadPool {
  |            ---------- field in this struct
7 |     workers: Vec<Worker>,
  |     ^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: fields `id` and `thread` are never read
  --> src/lib.rs:48:5
   |
47 | struct Worker {
   |        ------ fields in this struct
48 |     id: usize,
   |     ^^
49 |     thread: thread::JoinHandle<()>,
   |     ^^^^^^

warning: `hello` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.24s
```

- `thread::spawn(move || …)`: `move`, because the closure must own its `receiver`, its `Arc`, and `id`.
- `receiver.lock()` waits for the `Mutex` and returns a guard, inside a `Result`: `Err` if a thread panicked while holding it. "In this situation, calling unwrap to have this thread panic is the correct action to take."
- `.recv()` waits for a job: "This function will always block the current thread if there is no data available and it's possible for more data to be sent." Its `unwrap()` would panic if every `Sender` were gone.
- `let job = …;`: the guard is a temporary, dropped at the end of the `let` statement. The lock is released before `job()` runs.
- `job()` calls the boxed closure: a `Box<dyn FnOnce()>` can be called directly.
- Two warnings left: `workers`, and `Worker`'s `id` and `thread`, are never read. Lesson 3 reads them.

```diagram thread-pool
```

Eight requests, one after another:

```console runnable
$ for i in $(seq 8); do curl -sS -o /dev/null -w '%{http_code} ' http://127.0.0.1:8080/; done; echo
200 200 200 200 200 200 200 200 
```

```console runnable
$ cargo run
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Worker 1 got a job; executing.
Worker 2 got a job; executing.
Worker 3 got a job; executing.
Worker 0 got a job; executing.
Worker 1 got a job; executing.
Worker 2 got a job; executing.
Worker 3 got a job; executing.
```

- Each request was a job for the next worker. Which worker gets a job is the one that gets the lock first, here in turn.

The slow request again, `/sleep` and then `/`:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 0.000415s
/sleep: 200 after 5.005595s
```

- `/` in under a millisecond: one worker slept, another answered.

And eight `/sleep`s at once, on a pool of four, with the thread count a second in:

```console runnable
$ for i in $(seq 8); do curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & done; sleep 1; ls /proc/$(pgrep -x hello)/task | wc -l; wait
5
/sleep: 200 after 5.000261s
/sleep: 200 after 5.000639s
/sleep: 200 after 5.003169s
/sleep: 200 after 5.001989s
/sleep: 200 after 10.002747s
/sleep: 200 after 10.005939s
/sleep: 200 after 10.003145s
/sleep: 200 after 10.003511s
```

- 5 threads: `main` and the four workers. Never more, whatever comes in.
- Four requests took 5 seconds, and four took 10: they waited in the channel until a worker was free. A pool caps the threads; the rest wait their turn.

```console runnable
…
Worker 0 got a job; executing.
Worker 1 got a job; executing.
Worker 2 got a job; executing.
Worker 3 got a job; executing.
Worker 1 got a job; executing.
Worker 0 got a job; executing.
Worker 1 got a job; executing.
Worker 3 got a job; executing.
Worker 2 got a job; executing.
Worker 0 got a job; executing.
$ cat /proc/$(pgrep -x hello)/task/*/comm
hello
hello
hello
hello
hello
```

- The log goes on from the eight requests before: two jobs for the `/sleep` and `/` test, then the eight `/sleep`s, four at once and four five seconds later.
- `/proc/<pid>/task/*/comm` holds each thread's name: `hello` five times. A thread from `thread::spawn` has no name, and the kernel shows the process's name for it.

## `while let` holds the lock

Listing 21-21 writes the worker's loop with `while let`, which looks the same:

```console runnable
$ sed -n '/^impl Worker/,$p' src/lib.rs
impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::spawn(move || {
            while let Ok(job) = receiver.lock().unwrap().recv() {
                println!("Worker {id} got a job; executing.");

                job();
            }
        });

        Worker { id, thread }
    }
}
```

- `while let Ok(job) = receiver.lock().unwrap().recv()`: the loop ends when `recv` returns `Err`, instead of panicking.

It compiles and runs. The slow request again, then two `/sleep`s at once:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait
/: 200 after 4.001079s
/sleep: 200 after 5.009336s
$ for i in 1 2; do curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & done; wait
/sleep: 200 after 5.007560s
/sleep: 200 after 10.011529s
```

```console runnable
$ cargo run
   Compiling hello v0.1.0 (/home/learner/lab/hello)
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Worker 0 got a job; executing.
Worker 0 got a job; executing.
Worker 0 got a job; executing.
```

- `/` took 4 seconds again, as on one thread.
- The two `/sleep`s took 5 and 10 seconds: one after the other.
- `Worker 0` got every job. The other three never got one.

The reason: "while let (and if let and match) does not drop temporary values until the end of the associated block." The `MutexGuard` from `lock()` is a temporary in the `while let`'s condition, so it lives until the end of the loop's body, through `job()`. Worker 0 holds the lock while it sleeps; the others wait for the lock, not for a job. When the job ends, worker 0 drops the guard and locks again at once, before any other worker wakes, and takes the next job too.

"The Mutex struct has no public unlock method": the lock is released when its guard is dropped. Listing 21-20's `let` drops it at the end of the statement, before the job; that's the whole difference.

## Naming the threads

`thread::Builder` makes a thread with settings, a name among them: "Names the thread-to-be." And its `spawn` returns a `Result`: "Unlike the spawn free function, this method yields an io::Result to capture any failure to create the thread at the OS level." The worker, with `Builder`:

```console runnable
$ sed -n '/^impl Worker/,$p' src/lib.rs
impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::Builder::new()
            .name(format!("worker-{id}"))
            .spawn(move || {
                loop {
                    let job = receiver.lock().unwrap().recv().unwrap();

                    println!("Worker {id} got a job; executing.");

                    job();
                }
            });

        let thread = thread.expect("couldn't spawn a worker thread");

        Worker { id, thread }
    }
}
```

```console runnable
$ cat /proc/$(pgrep -x hello)/task/*/comm
hello
worker-0
worker-1
worker-2
worker-3
```

- `worker-0` to `worker-3`, in `/proc/<pid>/task/*/comm`, where `ps`, `top` and debuggers find them. A panic's message names the thread too: `thread 'worker-2' panicked at …`.
- `expect` still panics if the thread can't be made. `new` could return the error instead, as `build` would.

## Check yourself

```quiz
id: slow-blocks
question: "On the single-threaded server, `/sleep` starts, and `/` is requested a second later. How long does `/` take?"
options:
  - text: "About 4 seconds: it waits for `/sleep` to finish"
    correct: true
  - text: "Under a millisecond: `/` is a different path"
    why: "The one thread is in `thread::sleep`; it doesn't call `accept` again until `handle_connection` returns."
  - text: "It fails: the server is busy"
    why: "The kernel holds the connection in the backlog until the server accepts it. It's answered, late."
explain: "`/: 200 after 4.006537s`, finishing right after `/sleep`'s 5 seconds."
```

```quiz
id: thread-per-connection
question: "With `thread::spawn` per connection, 50 `/sleep` requests arrive at once. How many threads does the server have a second later?"
options:
  - text: "51: main and one per request"
    correct: true
  - text: "50: the main thread hands each to a new one and ends"
    why: "`main` keeps accepting connections: `ls /proc/<pid>/task` counted 51."
  - text: "As many as the machine has CPUs"
    why: "Nothing limits `thread::spawn`. That's why the Book builds a pool."
explain: "No limit: 10 million requests, 10 million threads."
```

```quiz
id: compiler-driven
question: "`main` calls `ThreadPool::new(4)`, and `src/lib.rs` has only `pub struct ThreadPool;`. Which error comes next?"
options:
  - text: "E0599: no associated function `new` found for `ThreadPool`"
    correct: true
  - text: "E0433: cannot find type `ThreadPool`"
    why: "That was before `lib.rs` and `use hello::ThreadPool;`: the type exists now."
  - text: "E0599: no method named `execute`"
    why: "That comes after `new` exists: the compiler reports `new` first."
explain: "Each fix moves to the next missing piece: the type, then `new`, then `execute`."
```

```quiz
id: receiver-shared
question: "Why does the Book put the `Receiver` in `Arc<Mutex<…>>`?"
options:
  - text: "There's one `Receiver`; `Arc` lets every worker own it, and `Mutex` lets one at a time take a job"
    correct: true
  - text: "To clone the `Receiver` for each worker"
    why: "A `Receiver` can't be cloned: `mpsc` is single-consumer. `Arc::clone` copies the pointer, not the `Receiver`."
  - text: "Because `recv` needs `&mut self`"
    why: "`recv` takes `&self`. The `Mutex` makes sure that one worker at a time waits on it."
explain: "Without it, the second pass of the loop gets `E0382`, use of moved value: `receiver`."
```

```quiz
id: job-type
question: "Why is `Job` `Box<dyn FnOnce() + Send + 'static>` and not the closure's own type?"
options:
  - text: "Each closure has its own type, and a channel carries one type: a boxed trait object holds any of them"
    correct: true
  - text: "Closures can't be sent through channels unboxed"
    why: "A channel of one closure type works. It's the many closure types that need `dyn`."
  - text: "`Box` makes the closure `Send`"
    why: "`Box<F>` is `Send` only if `F` is. Without `F: Send`, the cast failed with `E0277`."
explain: "`dyn FnOnce()` is a trait object; it has no fixed size, so it lives behind a pointer: the `Box`."
```

```quiz
id: eight-on-four
question: "A pool of four workers gets eight `/sleep` requests at once. How long do they take?"
options:
  - text: "Four take 5 seconds and four take 10"
    correct: true
  - text: "All eight take 5 seconds"
    why: "Only four threads: the other four jobs wait in the channel."
  - text: "All eight take 40 seconds"
    why: "Four run at once, so two rounds of 5 seconds."
explain: "And the server had 5 threads the whole time: `main` and four workers."
```

```quiz
id: while-let-lock
question: "With `while let Ok(job) = receiver.lock().unwrap().recv() { job(); }`, why does one worker get every job?"
options:
  - text: "The guard from `lock()` lives until the end of the loop body, so the lock is held through `job()`"
    correct: true
  - text: "`while let` runs only on the first worker's thread"
    why: "All four threads run the loop; three wait on `lock()` the whole time."
  - text: "`recv` gives every job to the first `Receiver`"
    why: "There's one `Receiver`. Who gets a job depends on who holds the lock."
explain: "\"while let (and if let and match) does not drop temporary values until the end of the associated block.\" With `let job = …;`, it's dropped at the end of the statement."
```

```quiz
id: builder-result
question: "What does `thread::Builder::new().spawn(f)` return that `thread::spawn(f)` doesn't?"
options:
  - text: "An `io::Result`, `Err` if the system can't make the thread"
    correct: true
  - text: "The thread's name"
    why: "The name is set with `.name(…)` before `spawn`; `spawn` returns a `Result` around the `JoinHandle`."
  - text: "Nothing: they're the same function"
    why: "\"Unlike the spawn free function, this method yields an io::Result to capture any failure to create the thread at the OS level.\""
explain: "`thread::spawn` panics instead: \"Panics if the OS fails to create a thread\"."
```

```command
id: count-threads
question: "Count the threads of the process named `hello`, from its folder in `/proc`."
accept: ["ls /proc/$(pgrep -x hello)/task | wc -l"]
pattern: '^ls /proc/\$\(pgrep -x hello\)/task \| wc -l$'
placeholder: ls …
```

```command
id: time-total
question: "Request `http://127.0.0.1:8080/sleep`, throw the body away, and print how long it took."
accept: ["curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/sleep"]
pattern: '^curl( -[sS]+)? -o /dev/null( -[sS]+)? -w ''[^'']*%\{time_total\}[^'']*''( -[sS]+)? http://127\.0\.0\.1:8080/sleep$'
placeholder: curl …
```

## Practice

```task
id: pool-hello
title: Serve with a thread pool
goal: |
  `~/lab/hello` serves one connection at a time, with the `/sleep` route of Listing 21-10. Give it the Book's thread pool: a `ThreadPool` in `src/lib.rs`, with `new(size)` and `execute(f)`, whose workers take jobs from a channel. `main` makes it with `ThreadPool::new(4)` and runs each connection with `pool.execute`.

  The checks start the server themselves: stop yours first. They look at three things: `/` is answered while `/sleep` sleeps; four `/sleep`s at once take one sleep, not four; and eight at once never make more than four workers.
hints:
  - "Listings 21-12 to 21-20, step by step; `cargo check` says what's missing."
  - "`main.rs` needs `use hello::ThreadPool;` at the top."
  - "Each worker's loop: `let job = receiver.lock().unwrap().recv().unwrap();`, then `job();`."
folder: /home/learner/lab/hello
setup: |
  @include shared/hello.sh
  hello 2
checks:
  - name: "main makes a ThreadPool of 4, and doesn't spawn threads itself"
    run: |
      cd /home/learner/lab/hello || exit 1
      grep -c 'ThreadPool::new(4)' src/main.rs
      grep -c 'thread::spawn' src/main.rs
    expect: |
      1
      0
  - name: "`/` is answered while `/sleep` sleeps"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello.slept 2>&1 ) &
      slept=$!
      sleep 1
      # / comes a second into /sleep's five: in milliseconds from a pool, in about 4 seconds from one thread
      t=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code} %{time_total}' http://127.0.0.1:8080/ 2>&1)
      echo "/: ${t%% *}"
      s=${t#* }
      [ "${s%%.*}" -lt 3 ] 2>/dev/null && echo "/ didn't wait for /sleep" || echo "/ took ${s}s: it waited for /sleep"
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello.slept)"
      stop_bin
    expect: |
      /: 200
      / didn't wait for /sleep
      /sleep: 200
    timeout: 300
  - name: "four `/sleep`s at once take one sleep, and eight make no more than four workers"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      # four at once: 5 seconds with four workers, 10 or more with fewer
      # the server runs in the background too: wait for the curls by pid
      start=$(date +%s); pids=
      for i in 1 2 3 4; do curl -sS --max-time 30 -o /dev/null http://127.0.0.1:8080/sleep & pids="$pids $!"; done
      wait $pids
      took=$(( $(date +%s) - start ))
      [ $took -le 8 ] && echo "4 slept at once" || echo "4 took ${took}s"
      # eight at once: main and four workers, whatever comes in
      pids=
      for i in 1 2 3 4 5 6 7 8; do curl -sS --max-time 30 -o /dev/null http://127.0.0.1:8080/sleep & pids="$pids $!"; done
      sleep 1
      echo "threads with 8 in: $(ls /proc/$bin/task | wc -l)"
      wait $pids
      stop_bin
    expect: |
      4 slept at once
      threads with 8 in: 5
    timeout: 300
solution: |
  @include shared/hello.sh
  rm -rf /home/learner/lab/hello
  hello 3
  cd /home/learner/lab/hello
  cargo build
```

```task
id: pool-build
title: "ThreadPool::build"
goal: |
  `~/lab/hello-build` has the Book's pool, whose `new` panics on a size of 0. Write the Book's alternative, next to `new`:

  ```rust
  pub fn build(size: usize) -> Result<ThreadPool, PoolCreationError> {
  ```

  It returns `Err` for 0, and a pool for anything else. `PoolCreationError` is your own public type; it implements `Debug` and `Display` (and so can be `.expect()`ed and printed), and its message says the size must be at least 1. Make `main` use `ThreadPool::build(4)`.

  The check builds tests against your library: `build(0)` is an `Err` whose message isn't empty, and `build(4)` is a pool.
hints:
  - "`pub struct PoolCreationError;` with `#[derive(Debug)]` is enough of a type; `impl fmt::Display for PoolCreationError` gives it a message."
  - "`if size == 0 { return Err(PoolCreationError); }`, then the same body as `new`, ending in `Ok(ThreadPool { … })`."
  - "`ThreadPool::build(4).expect(…)` needs the error to be `Debug`."
folder: /home/learner/lab/hello-build
setup: |
  @include shared/hello.sh
  hello 3 /home/learner/lab/hello-build
checks:
  - name: "main uses `ThreadPool::build(4)`"
    run: grep -c 'ThreadPool::build(4)' /home/learner/lab/hello-build/src/main.rs
    expect: "1"
  - name: "`build(0)` is an error with a message, `build(4)` a pool"
    run: |
      cd /home/learner/lab/hello-build || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-build.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-build.err; exit 0; }
      # the tests go in a copy, so the package stays as it is
      rm -rf /var/cache/sy-grade/hello-build && mkdir -p /var/cache/sy-grade/hello-build
      cp -r Cargo.toml src /var/cache/sy-grade/hello-build/
      mkdir -p /var/cache/sy-grade/hello-build/tests
      cat > /var/cache/sy-grade/hello-build/tests/build.rs <<'RS'
      use hello_build::{PoolCreationError, ThreadPool};

      #[test]
      fn zero_is_an_error_with_a_message() {
          let result: Result<ThreadPool, PoolCreationError> = ThreadPool::build(0);
          match result {
              Ok(_) => panic!("build(0) returned a pool"),
              Err(e) => {
                  assert!(!e.to_string().is_empty(), "the error's message is empty");
                  let _ = format!("{e:?}");
              }
          }
      }

      #[test]
      fn four_is_a_pool() {
          assert!(ThreadPool::build(4).is_ok(), "build(4) returned an error");
      }
      RS
      cd /var/cache/sy-grade/hello-build && CARGO_TARGET_DIR=/home/learner/lab/hello-build/target cargo test -q --test build 2>&1 | grep -E '^(error|test result)|panicked|returned' | head -n 3 | sed 's/; finished in .*//'
    expect: "test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out"
    timeout: 300
solution: |
  cd /home/learner/lab/hello-build
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""use std::{
      sync::{Arc, Mutex, mpsc},
      thread,
  };""", """use std::{
      fmt,
      sync::{Arc, Mutex, mpsc},
      thread,
  };

  /// Why `ThreadPool::build` couldn't make a pool: the size was 0.
  #[derive(Debug)]
  pub struct PoolCreationError;

  impl fmt::Display for PoolCreationError {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "a thread pool needs at least 1 thread")
      }
  }""")
  t = t.replace("""    pub fn execute<F>""", """    /// Create a new ThreadPool, or an error if the size is zero.
      pub fn build(size: usize) -> Result<ThreadPool, PoolCreationError> {
          if size == 0 {
              return Err(PoolCreationError);
          }

          Ok(ThreadPool::new(size))
      }

      pub fn execute<F>""")
  open(p, "w").write(t)
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("ThreadPool::new(4);", "ThreadPool::build(4).expect(\"4 is a valid size\");")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: lock-held
title: Let go of the lock
goal: |
  `~/lab/hello-lock` has a pool whose workers use Listing 21-21's `while let`, and a `main` that runs two jobs on a pool of two. Each job waits, with a `Barrier`, until the other has started too. With the lock held through each job, the second job is never taken, and `cargo run` hangs after:

  ```
  Worker 0 got a job; executing.
  job 1: waiting for the other job
  ```

  Change the workers so that a worker lets go of the lock before it runs its job, and keep the loop ending when `recv` returns `Err`. `cargo run` then ends with:

  ```
  both jobs ran at the same time
  ```
hints:
  - "Take the job in a `let` statement of its own: the guard is dropped at the end of the statement."
  - "`let message = receiver.lock().unwrap().recv();` then `match message { Ok(job) => …, Err(_) => break }`, inside `loop`."
folder: /home/learner/lab/hello-lock
setup: |
  if [ ! -e /home/learner/lab/hello-lock/Cargo.toml ]; then
    mkdir -p /home/learner/lab && cd /home/learner/lab && cargo new -q hello-lock && cd hello-lock || exit 1
    cat > src/lib.rs <<'RS'
  use std::{
      sync::{Arc, Mutex, mpsc},
      thread,
  };

  pub struct ThreadPool {
      _workers: Vec<Worker>,
      sender: mpsc::Sender<Job>,
  }

  type Job = Box<dyn FnOnce() + Send + 'static>;

  impl ThreadPool {
      /// Create a new ThreadPool of `size` workers.
      ///
      /// # Panics
      ///
      /// The `new` function will panic if the size is zero.
      pub fn new(size: usize) -> ThreadPool {
          assert!(size > 0);

          let (sender, receiver) = mpsc::channel();
          let receiver = Arc::new(Mutex::new(receiver));

          let mut workers = Vec::with_capacity(size);
          for id in 0..size {
              workers.push(Worker::new(id, Arc::clone(&receiver)));
          }

          ThreadPool { _workers: workers, sender }
      }

      pub fn execute<F>(&self, f: F)
      where
          F: FnOnce() + Send + 'static,
      {
          self.sender.send(Box::new(f)).unwrap();
      }
  }

  struct Worker {
      _thread: thread::JoinHandle<()>,
  }

  impl Worker {
      fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
          let thread = thread::spawn(move || {
              while let Ok(job) = receiver.lock().unwrap().recv() {
                  println!("Worker {id} got a job; executing.");

                  job();
              }
          });

          Worker { _thread: thread }
      }
  }
  RS
    cat > src/main.rs <<'RS'
  use hello_lock::ThreadPool;
  use std::sync::{Arc, Barrier, mpsc};

  fn main() {
      let pool = ThreadPool::new(2);
      // each job waits here until both have started
      let barrier = Arc::new(Barrier::new(2));
      let (done_tx, done_rx) = mpsc::channel();

      for n in 1..=2 {
          let barrier = Arc::clone(&barrier);
          let done_tx = done_tx.clone();
          pool.execute(move || {
              println!("job {n}: waiting for the other job");
              barrier.wait();
              done_tx.send(n).unwrap();
          });
      }

      for _ in 0..2 {
          done_rx.recv().unwrap();
      }
      println!("both jobs ran at the same time");
  }
  RS
  fi
checks:
  - name: "the two jobs run at the same time"
    run: |
      cd /home/learner/lab/hello-lock || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-lock.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-lock.err; exit 0; }
      timeout 10 ./target/debug/hello-lock > /var/cache/sy-grade/hello-lock.out 2>&1
      status=$?
      [ $status = 124 ] && echo "it hung, and was stopped after 10 seconds" || echo "exit status: $status"
      tail -n 1 /var/cache/sy-grade/hello-lock.out
    expect: |
      exit status: 0
      both jobs ran at the same time
    timeout: 300
  - name: "the workers still end when `recv` returns `Err`"
    run: |
      cd /home/learner/lab/hello-lock || exit 1
      grep -c 'recv().unwrap()' src/lib.rs
    expect: "0"
solution: |
  cd /home/learner/lab/hello-lock
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  old = """            while let Ok(job) = receiver.lock().unwrap().recv() {
                  println!("Worker {id} got a job; executing.");

                  job();
              }"""
  assert old in t
  t = t.replace(old, """            loop {
                  // the guard from lock() is dropped at the end of this statement
                  let message = receiver.lock().unwrap().recv();

                  match message {
                      Ok(job) => {
                          println!("Worker {id} got a job; executing.");

                          job();
                      }
                      // every Sender is gone
                      Err(_) => break,
                  }
              }""")
  open(p, "w").write(t)
  PY
  cargo build
```
