---
id: hello-tokio
title: "Hello, Tokio"
summary: "Tokio is the runtime most async Rust runs on. This module follows its tutorial, which builds a client and a server for mini-redis, a small Redis. This lesson starts the mini-redis server on port 8080, writes the tutorial's first client, and opens up `#[tokio::main]`: the runtime it builds, how many worker threads that runtime starts and why, the single-threaded flavour, and building a runtime by hand with `Builder`."
minutes: 50
objectives:
  - "Add tokio and mini-redis to a package, and run the mini-redis server and CLI on port 8080"
  - "Write the tutorial's first client: connect, `set` and `get`, each with `.await`"
  - "Explain what `#[tokio::main]` expands to, and why `async fn main` needs it"
  - "Choose the runtime's flavour and worker count with the attribute, `TOKIO_WORKER_THREADS` or `Builder`, and read them back from `Handle`"
  - "Read the errors of a missing server, an `async fn main` without the macro, and a runtime without timers"
sources:
  - title: "Tokio tutorial, Setup"
    url: https://tokio.rs/tokio/tutorial/setup
  - title: "Tokio tutorial, Hello Tokio"
    url: https://tokio.rs/tokio/tutorial/hello-tokio
  - title: "tokio, Attribute Macro tokio::main"
    url: https://docs.rs/tokio/latest/tokio/attr.main.html
  - title: "tokio, Module tokio::runtime"
    url: https://docs.rs/tokio/latest/tokio/runtime/index.html
  - title: "tokio, Struct tokio::runtime::Builder"
    url: https://docs.rs/tokio/latest/tokio/runtime/struct.Builder.html
  - title: "std, Function std::thread::available_parallelism"
    url: https://doc.rust-lang.org/std/thread/fn.available_parallelism.html
  - title: "mini_redis, Struct mini_redis::client::Client"
    url: https://docs.rs/mini-redis/latest/mini_redis/client/struct.Client.html
resources:
  - title: "mini-redis"
    url: https://github.com/tokio-rs/mini-redis
    kind: reference
    note: "The whole project this module builds a piece at a time, client and server, heavily commented."
  - title: "Tokio tutorial"
    url: https://tokio.rs/tokio/tutorial
    kind: guide
    note: "The tutorial this module follows, from Setup to Streams."
  - title: "Making the Tokio scheduler 10x faster"
    url: https://tokio.rs/blog/2019-10-scheduler
    kind: article
    note: "How the multi-thread scheduler's local queues, global queue and work-stealing came to be."
---

## Tokio and mini-redis

Module 18 used tokio as the runtime for its futures. This module is about tokio itself, and follows its tutorial, which builds a client and a server for a small Redis: "We will implement a subset of Redis commands but will get a comprehensive tour of Tokio." The finished project is a crate of its own, mini-redis: "Mini-Redis is designed with the primary goal of learning Tokio, and is therefore very well commented, but this also means that Mini-Redis is missing some features you would want in a real Redis library."

The tutorial has you `cargo install mini-redis`. This sandbox has done that, so its server and command-line client are in `~/.cargo/bin`:

```console runnable
$ mini-redis-server --help
mini-redis-server 0.4.1
Carl Lerche <me@carllerche.com>
A Redis server

USAGE:
    mini-redis-server [OPTIONS]

FLAGS:
    -h, --help       Prints help information
    -V, --version    Prints version information

OPTIONS:
        --port <port>    
```

- `--port <port>` is its only option. Without it, the server listens on mini-redis's default port:

```console runnable
$ grep -n 'DEFAULT_PORT' ~/.cargo/registry/src/index.crates.io-*/mini-redis-0.4.1/src/lib.rs
57:pub const DEFAULT_PORT: &str = "6379";
$ grep -n -B1 -A1 'DEFAULT_PORT' ~/.cargo/registry/src/index.crates.io-*/mini-redis-0.4.1/src/bin/server.rs
8-
9:use mini_redis::{server, DEFAULT_PORT};
10-
--
21-    let cli = Cli::from_args();
22:    let port = cli.port.as_deref().unwrap_or(DEFAULT_PORT);
23-
```

- `6379` is the port Redis itself uses. This sandbox keeps ports 8080 to 8089 for the servers you write, so this module runs mini-redis on 8080: `mini-redis-server --port 8080`.

Start it in a second terminal, where it keeps running, and talk to it with `mini-redis-cli`, which takes the same `--port`:

```console runnable
$ mini-redis-server --port 8080 &
$ mini-redis-cli --port 8080 get foo
(nil)
$ mini-redis-cli --port 8080 set foo bar
OK
$ mini-redis-cli --port 8080 get foo
"bar"
```

- `get foo` before anything set it: `(nil)`, no value.
- `set foo bar` stores `bar` under the key `foo`, and the server answers `OK`. The next `get foo` gives `"bar"`.
- The server keeps its keys in memory until it stops. It prints nothing while it runs.

While it runs, it's a socket in the `LISTEN` state:

```console runnable
$ mini-redis-server --port 8080 &
$ ss -ltn 'sport = :8080'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      1024       127.0.0.1:8080      0.0.0.0:*   
$ ps -o pid,args -C mini-redis-server
    PID COMMAND
 173443 mini-redis-server --port 8080
```

- `127.0.0.1:8080`: it listens on the loopback address only, so programs on this machine can reach it and nothing else can.
- `ss -ltn` lists listening (`-l`) TCP (`-t`) sockets by number (`-n`); `sport = :8080` keeps the one on port 8080.

## A package with tokio

The tutorial's package is `my-redis`, with two dependencies, tokio with its `full` feature and mini-redis:

```console runnable
$ cargo new my-redis
    Creating binary (application) `my-redis` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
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
$ cargo add mini-redis@0.4.1
    Updating crates.io index
      Adding mini-redis v0.4.1 to dependencies
    Updating crates.io index
     Locking 81 packages to highest Rust 1.99.0 compatible versions
      Adding aho-corasick v1.1.5
      Adding android_system_properties v0.1.6
      Adding ansi_term v0.12.1
…
      Adding mini-redis v0.4.1
…
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
mini-redis = "0.4.1"
tokio = { version = "1.53.3", features = ["full"] }
```

- `-F full` turns on the `full` feature, and `cargo add` lists what that includes, `+`, and what it leaves out, `-`. It includes the multi-thread runtime (`rt-multi-thread`), networking (`net`), timers (`time`), files (`fs`), channels and locks (`sync`), signals (`signal`) and the macros (`macros`) that `#[tokio::main]` comes from.
- `test-util` and `tracing` aren't in `full`; this module turns `test-util` on when its tests need it. "Not all applications need all functionality." A library usually asks only for the features it uses, as module 18's packages did.
- mini-redis brought 81 packages with it, most of them for its command-line programs. The `…` lines stand for the ones cut here.

## The first client

The tutorial's first program connects to the server, sets `hello` to `world`, and gets it back. The only change here is the port:

```console runnable
$ cat src/main.rs
use mini_redis::{Result, client};

#[tokio::main]
async fn main() -> Result<()> {
    // Open a connection to the mini-redis address.
    let mut client = client::connect("127.0.0.1:8080").await?;

    // Set the key "hello" with value "world"
    client.set("hello", "world".into()).await?;

    // Get key "hello"
    let result = client.get("hello").await?;

    println!("got value from the server; result={:?}", result);

    Ok(())
}
$ cargo run -q
got value from the server; result=Some(b"world")
$ mini-redis-cli --port 8080 get hello
"world"
```

- `client::connect("127.0.0.1:8080")` opens a TCP connection. It's an `async fn`, so it returns a future, and `.await` waits for the connection without blocking the thread. "The only indication that the operation is asynchronous is the `.await` operator."
- `connect` gives a `Client`, which is "Backed by a single TcpStream". Its methods are `async fn`s too: `set(&mut self, key: &str, value: Bytes)` and `get(&mut self, key: &str) -> Result<Option<Bytes>>`.
- `"world".into()` makes the `Bytes` that `set` takes. `Bytes` is a byte buffer from the `bytes` crate, which lesson 6 is about.
- `Some(b"world")` is `get`'s `Option<Bytes>` printed with `{:?}`: `Bytes` shows itself as a byte string literal.
- `mini_redis::Result` is a `Result` whose error is a boxed error of any kind, so `?` works on every call here, and `main` can return it.
- The value stays on the server after the program ends: `mini-redis-cli` gets it too.

With no server on the port, `connect` fails. Stop the server with Ctrl-C and run it again:

```console runnable
$ cargo run -q; echo "exit status: $?"
Error: Os { code: 111, kind: ConnectionRefused, message: "Connection refused" }
exit status: 1
```

- `Error: Os { code: 111, kind: ConnectionRefused, ... }`: nothing listens on `127.0.0.1:8080`, so the kernel refused the connection, and `connect` returned an `io::Error`.
- `?` returned it from `main`, and a `main` that returns `Err` prints it with `{:?}` and exits with status 1.
- The same happens with the tutorial's address, `127.0.0.1:6379`, as long as nothing listens there.

## Futures are lazy

Module 18 showed that calling an `async fn` doesn't run it. The tutorial's example, run as a tokio program:

```console runnable
$ cat src/main.rs
async fn say_world() {
    println!("world");
}

#[tokio::main]
async fn main() {
    // Calling `say_world()` does not execute the body of `say_world()`.
    let op = say_world();

    // This println! comes first
    println!("hello");

    // Calling `.await` on `op` starts executing `say_world`.
    op.await;
}
$ cargo run -q
hello
world
```

- `say_world()` returned a future and ran nothing: "Instead, calling an `async fn` returns a value representing the operation."
- `op.await` ran it, after `hello` was printed.
- The client above works the same way: `client::connect(...)` makes a future, and nothing connects until it's awaited.

## What #[tokio::main] does

`main` can't be an `async fn` by itself:

```console runnable
$ cat src/main.rs
async fn main() {
    println!("hello");
}
$ cargo build -q
error[E0752]: `main` function is not allowed to be `async`
 --> src/main.rs:1:1
  |
1 | async fn main() {
  | ^^^^^^^^^^^^^^^ `main` function is not allowed to be `async`

For more information about this error, try `rustc --explain E0752`.
error: could not compile `my-redis` (bin "my-redis") due to 1 previous error
```

- ``E0752: `main` function is not allowed to be `async` ``. A program starts in an ordinary function, and a future needs something to poll it: a runtime.

`#[tokio::main]` is the something. "The `#[tokio::main]` function is a macro. It transforms the `async fn main()` into a synchronous `fn main()` that initializes a runtime instance and executes the async main function." `cargo expand` shows the code it writes:

```console runnable
$ cat src/main.rs
#[tokio::main]
async fn main() {
    println!("hello");
}
$ cargo expand --bin my-redis 2>/dev/null
#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
fn main() {
    let body = async {
        {
            ::std::io::_print(format_args!("hello\n"));
        };
    };
    let body = {
        if false {
            let _: &dyn ::core::future::Future<Output = ()> = &body;
        }
        body
    };
    #[allow(
        clippy::expect_used,
        clippy::diverging_sub_expression,
        clippy::needless_return,
        clippy::unwrap_in_result
    )]
    {
        use tokio::runtime::Builder;
        return Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("Failed building the Runtime")
            .block_on(body);
    }
}
```

- The body of the `async fn main` became `body`, an async block: a future.
- The `if false` block never runs. It makes the compiler check that `body` is a future whose output is what `main` returns, `()` here, at no cost when the program runs.
- `Builder::new_multi_thread()` starts a runtime with the multi-thread scheduler. `.enable_all()` turns on its I/O and timers, `.build()` makes it, and `.block_on(body)` polls `body` on this thread, `main`, until it's done, and returns its output.
- That's the whole trick: a plain `fn main` that builds a runtime and blocks on the future.

## The runtime's worker threads

The multi-thread runtime runs tasks on worker threads of its own. A program that asks the runtime about itself, and spawns three tasks that say where they ran:

```console runnable
$ cat src/main.rs
use std::thread;
use tokio::runtime::Handle;

#[tokio::main]
async fn main() {
    let runtime = Handle::current();
    println!("flavor: {:?}", runtime.runtime_flavor());
    println!("worker threads: {}", runtime.metrics().num_workers());
    println!("main runs on: {}", thread::current().name().unwrap());

    let mut handles = Vec::new();
    for n in 1..=3 {
        handles.push(tokio::spawn(async move {
            format!("task {n} runs on: {}", thread::current().name().unwrap())
        }));
    }
    for handle in handles {
        println!("{}", handle.await.unwrap());
    }
}
$ cargo run -q
flavor: MultiThread
worker threads: 2
main runs on: main
task 1 runs on: tokio-rt-worker
task 2 runs on: tokio-rt-worker
task 3 runs on: tokio-rt-worker
$ nproc
4
```

- `Handle::current()` is a handle to the runtime the code runs in. `runtime_flavor()` says which scheduler it has, `MultiThread`, and `metrics().num_workers()` how many worker threads: 2.
- The async `main` runs on the thread called `main`, inside `block_on`. "Note that the async function marked with this macro does not run as a worker."
- The spawned tasks ran on the workers, which are all named `tokio-rt-worker`, the default thread name.

```diagram tokio-runtime
The multi-thread runtime: `main` blocks on the async main, and the worker threads poll the tasks.
```

The runtime docs describe the workers this way: "The multi thread runtime maintains one global queue, and a local queue for each worker thread." A worker takes tasks from its own queue first, and "If both the local queue and global queue is empty, then the worker thread will attempt to steal tasks from the local queue of another worker thread."

### Why two workers

The docs say the worker count "defaults to the number of cpus on the system", but `nproc` said 4, and the runtime started 2. Tokio asks the standard library how many threads the program should use:

```console runnable
$ cat src/main.rs
fn main() {
    println!(
        "available_parallelism: {:?}",
        std::thread::available_parallelism()
    );
}
$ cargo run -q
available_parallelism: Ok(2)
$ nproc
4
$ cat /sys/fs/cgroup/cpu.max
200000 100000
```

- `available_parallelism()` said 2. `nproc` counts the CPUs this process may run on, 4.
- `/sys/fs/cgroup/cpu.max` is the sandbox's CPU limit: 200000 microseconds of CPU time every 100000, two CPUs' worth. `available_parallelism` reads it: "Host environments such as VMs or container orchestrators may want to restrict the amount of parallelism made available to programs in them."
- On your own computer, with no limit, the two numbers are usually the same.

Tokio's source shows the order it decides in:

```console runnable
$ sed -n '85,105p' ~/.cargo/registry/src/index.crates.io-*/tokio-1.53.3/src/loom/std/mod.rs
    pub(crate) fn num_cpus() -> usize {
        use std::num::NonZeroUsize;

        const ENV_WORKER_THREADS: &str = "TOKIO_WORKER_THREADS";

        match std::env::var(ENV_WORKER_THREADS) {
            Ok(s) => {
                let n = s.parse().unwrap_or_else(|e| {
                    panic!("\"{ENV_WORKER_THREADS}\" must be usize, error: {e}, value: {s}")
                });
                assert!(n > 0, "\"{ENV_WORKER_THREADS}\" cannot be set to 0");
                n
            }
            Err(std::env::VarError::NotPresent) => {
                std::thread::available_parallelism().map_or(1, NonZeroUsize::get)
            }
            Err(std::env::VarError::NotUnicode(e)) => {
                panic!("\"{ENV_WORKER_THREADS}\" must be valid unicode, error: {e:?}")
            }
        }
    }
```

- `TOKIO_WORKER_THREADS`, if it's set, is the count. It must parse as a number above 0, or the program panics.
- Otherwise, `available_parallelism()`, or 1 if that fails.

### Choosing the flavour and the count

`#[tokio::main]` takes options. `flavor = "current_thread"` picks the other scheduler, which has no worker threads: "All tasks will be created and executed on the current thread."

```console runnable
$ sed -n '4p' src/main.rs
#[tokio::main(flavor = "current_thread")]
$ cargo run -q
flavor: CurrentThread
worker threads: 1
main runs on: main
task 1 runs on: main
task 2 runs on: main
task 3 runs on: main
```

- `CurrentThread`, and 1 worker: the thread that calls `block_on`.
- The three tasks ran on `main`, taking turns with the async `main` whenever it waited at an `.await`. "A current-thread runtime does not spawn any worker threads, so it can only execute tasks when you provide a thread by calling Runtime::block_on."

`worker_threads = 2` sets the count of a multi-thread runtime:

```console runnable
$ sed -n '4p' src/main.rs
#[tokio::main(worker_threads = 2)]
$ cargo run -q
flavor: MultiThread
worker threads: 2
main runs on: main
task 1 runs on: tokio-rt-worker
task 2 runs on: tokio-rt-worker
task 3 runs on: tokio-rt-worker
```

The environment variable sets it without changing the code:

```console runnable
$ TOKIO_WORKER_THREADS=3 cargo run -q
flavor: MultiThread
worker threads: 3
main runs on: main
task 1 runs on: tokio-rt-worker
task 2 runs on: tokio-rt-worker
task 3 runs on: tokio-rt-worker
```

- 3 workers, from `TOKIO_WORKER_THREADS=3`, set for this one command.

When both are set, the code wins. `Builder::worker_threads`, which the option calls: "This will override the value read from environment variable TOKIO_WORKER_THREADS."

```console runnable
$ cat src/main.rs
#[tokio::main(worker_threads = 2)]
async fn main() {
    let workers = tokio::runtime::Handle::current().metrics().num_workers();
    println!("worker threads: {workers}");
}
$ TOKIO_WORKER_THREADS=3 cargo run -q
worker threads: 2
```

A current-thread runtime has no workers to count, so the two options together are an error:

```console runnable
$ cargo build -q
error: The `worker_threads` option requires the `multi_thread` runtime flavor. Use `#[tokio::main(flavor = "multi_thread")]`
 --> src/main.rs:4:59
  |
4 | #[tokio::main(flavor = "current_thread", worker_threads = 2)]
  |                                                           ^
```

## Building a runtime yourself

`#[tokio::main]` covers the common case. `Builder` sets everything else; here, the workers' thread name:

```console runnable
$ cat src/main.rs
use tokio::runtime::Builder;

fn main() {
    let runtime = Builder::new_multi_thread()
        .worker_threads(2)
        .thread_name("my-worker")
        .enable_all()
        .build()
        .unwrap();
    let name = runtime.block_on(async {
        tokio::spawn(async { std::thread::current().name().unwrap().to_string() })
            .await
            .unwrap()
    });
    println!("the task ran on: {name}");
}
$ cargo run -q
the task ran on: my-worker
```

- `Builder::new_multi_thread()`, then the settings: 2 workers, named `my-worker`, and `enable_all()`. `.build()` returns `io::Result<Runtime>`, since starting threads can fail.
- `runtime.block_on(...)` is what the macro called: it runs the future on `main` and returns its output, here the name of the thread the spawned task ran on.
- A `Runtime` shuts down when it's dropped, at the end of `main` here.

A runtime built by hand has no I/O or timers unless they're asked for: "When configuring a runtime by hand, no resource drivers are enabled by default." Without `enable_all()`:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::runtime::Builder;

fn main() {
    let runtime = Builder::new_multi_thread().build().unwrap();
    runtime.block_on(async {
        tokio::time::sleep(Duration::from_millis(10)).await;
        println!("slept");
    });
}
$ cargo run -q

thread 'main' (173393) panicked at src/main.rs:7:9:
A Tokio 1.x context was found, but timers are disabled. Call `enable_time` on the runtime builder to enable timers.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The `sleep` panicked: ``A Tokio 1.x context was found, but timers are disabled. Call `enable_time` on the runtime builder to enable timers.``
- `enable_time()` turns on timers, `enable_io()` sockets, and `enable_all()` both: "Doing this is a shorthand for calling enable_io and enable_time individually."

A runtime with timers but no I/O can't open a socket:

```console runnable
$ cat src/main.rs
use tokio::runtime::Builder;

fn main() {
    let runtime = Builder::new_multi_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:8081").await;
        println!("{listener:?}");
    });
}
$ cargo run -q

thread 'main' (174387) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/net/tcp/listener.rs:304:22:
A Tokio 1.x context was found, but IO is disabled. Call `enable_io` on the runtime builder to enable IO.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The same kind of panic: ``IO is disabled``. This one points into tokio's own source, `listener.rs`, where `bind` asked for the I/O driver.

## Check yourself

```quiz
id: mini-redis-port
question: "Why does this module run `mini-redis-server --port 8080` instead of plain `mini-redis-server`?"
options:
  - text: "Plain `mini-redis-server` listens on 6379, Redis's port, and this sandbox keeps 8080 to 8089 for your servers"
    correct: true
  - text: "mini-redis can't listen on 6379 without root"
    why: "Only ports below 1024 need extra privileges. 6379 is mini-redis's default: `DEFAULT_PORT: &str = \"6379\"`."
  - text: "`--port` is required"
    why: "It's optional: `cli.port.as_deref().unwrap_or(DEFAULT_PORT)`."
explain: "A client has to connect to the port the server listens on: `client::connect(\"127.0.0.1:8080\")`."
```

```quiz
id: connection-refused
question: "With no server running, the client printed `Error: Os { code: 111, kind: ConnectionRefused, ... }` and exited with status 1. Where did that come from?"
options:
  - text: "`connect` returned an `io::Error`, `?` returned it from `main`, and a `main` returning `Err` prints it and exits with 1"
    correct: true
  - text: "The tokio runtime panicked"
    why: "A panic prints `panicked at`. This was an `Err` returned from `main`."
  - text: "mini-redis-cli refused the connection"
    why: "No program refused it: nothing listened on the port, so the kernel did."
explain: "Start the server first, and the same program prints `got value from the server; result=Some(b\"world\")`."
```

```quiz
id: tokio-main-expansion
question: "What does `#[tokio::main]` turn `async fn main() { ... }` into?"
options:
  - text: "A plain `fn main` that builds a multi-thread runtime with `enable_all()` and calls `block_on` on the body"
    correct: true
  - text: "An `async fn main` that the operating system polls"
    why: "Nothing polls `main` for you: an `async fn main` alone is error E0752."
  - text: "A `main` that spawns the body as a task on a worker thread"
    why: "`block_on` runs the body on the `main` thread: it \"does not run as a worker\"."
explain: "`cargo expand` showed it: `Builder::new_multi_thread().enable_all().build()`, then `.block_on(body)`."
```

```quiz
id: two-workers
question: "On this sandbox, `nproc` prints 4, but the default runtime started 2 workers. Why?"
options:
  - text: "Tokio uses `available_parallelism()`, which honours the sandbox's CPU limit in `cpu.max`: two CPUs' worth"
    correct: true
  - text: "Tokio always starts half as many workers as there are CPUs"
    why: "It starts one per CPU the program may use. Without a limit, that's all of them."
  - text: "`#[tokio::main]` defaults to 2 workers"
    why: "`TOKIO_WORKER_THREADS=3` gave 3 with the same attribute: the default isn't fixed."
explain: "Tokio's `num_cpus()`: `TOKIO_WORKER_THREADS` if it's set, else `std::thread::available_parallelism()`."
```

```quiz
id: env-or-attribute
question: "`#[tokio::main(worker_threads = 2)]`, run as `TOKIO_WORKER_THREADS=3 cargo run`. How many workers start?"
options:
  - text: "2: the count in the code overrides the environment variable"
    correct: true
  - text: "3: the environment variable overrides the code"
    why: "It's the other way round: `worker_threads` \"will override the value read from environment variable TOKIO_WORKER_THREADS\"."
  - text: "5"
    why: "They aren't added. The run printed `worker threads: 2`."
explain: "The environment variable only replaces the default, `available_parallelism()`."
```

```quiz
id: current-thread-tasks
question: "With `flavor = \"current_thread\"`, the spawned tasks said they ran on `main`. Why?"
options:
  - text: "The current-thread runtime has no worker threads: it polls every task on the thread that called `block_on`"
    correct: true
  - text: "`tokio::spawn` doesn't spawn on a current-thread runtime"
    why: "It does spawn tasks; they're polled on `main` when the async main waits at an `.await`."
  - text: "The tasks ran on workers that are also named `main`"
    why: "`num_workers()` was 1: the `main` thread itself."
explain: "\"All tasks will be created and executed on the current thread.\""
```

```quiz
id: timers-disabled
question: "`Builder::new_multi_thread().build()` made a runtime, and a `sleep` in it panicked with `timers are disabled`. What fixes it?"
options:
  - text: "Calling `enable_time()` or `enable_all()` on the builder before `build()`"
    correct: true
  - text: "Using `std::thread::sleep` in the task"
    why: "That blocks the worker thread. The fix is to turn the timer driver on."
  - text: "Adding the `time` feature to tokio"
    why: "`full` already has it; the sleep compiled. A built runtime turns on only the drivers it's asked for."
explain: "\"When configuring a runtime by hand, no resource drivers are enabled by default.\""
```

```command
id: start-mini-redis
question: "Start the mini-redis server so that it listens on port 8080."
accept: ["mini-redis-server --port 8080"]
pattern: '^mini-redis-server --port( |=)8080( &)?$'
placeholder: mini-redis-server …
```

```command
id: add-tokio-full
question: "Add tokio to the package with its `full` feature."
accept: ["cargo add tokio -F full", "cargo add tokio --features full"]
pattern: '^cargo add tokio(@[0-9.]+)? (-F|--features) full$'
placeholder: cargo add …
```

```command
id: three-workers-env
question: "Run the package with the default runtime's worker count set to 3, without changing the code."
accept: ["TOKIO_WORKER_THREADS=3 cargo run"]
pattern: '^TOKIO_WORKER_THREADS=3 cargo run( -q| --quiet)?$'
placeholder: … cargo run
```

## Practice

```task
id: first-client
title: The first client, on port 8080
goal: |
  `~/lab/hello-redis` has the tutorial's first client, which connects to `127.0.0.1:6379`, Redis's port. This sandbox runs mini-redis on port 8080.

  Change the client so that it connects to `127.0.0.1:8080`, sets `language` to `rust` and `runtime` to `tokio`, then gets `language`, `runtime` and `missing`, a key nobody sets, and prints each with `{:?}`.

  Start the server in a second terminal with `mini-redis-server --port 8080`. `cargo run` prints:

  ```
  language = Some(b"rust")
  runtime = Some(b"tokio")
  missing = None
  ```
hints:
  - "`client::connect` takes the address: `client::connect(\"127.0.0.1:8080\").await?`."
  - "`client.set(\"language\", \"rust\".into()).await?;` stores a value. `client.get(key).await?` gives an `Option<Bytes>`, and `println!(\"{key} = {value:?}\")` prints it as the goal shows."
folder: /home/learner/lab/hello-redis
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/hello-redis/Cargo.toml ]; then
    pkg /home/learner/lab/hello-redis
    cat > /home/learner/lab/hello-redis/src/main.rs <<'RS'
  use mini_redis::{Result, client};

  #[tokio::main]
  async fn main() -> Result<()> {
      // Open a connection to the mini-redis address.
      let mut client = client::connect("127.0.0.1:6379").await?;

      // Set the key "hello" with value "world"
      client.set("hello", "world".into()).await?;

      // Get key "hello"
      let result = client.get("hello").await?;

      println!("got value from the server; result={:?}", result);

      Ok(())
  }
  RS
  fi
checks:
  - name: cargo run prints the three keys from the server on port 8080
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/hello-redis || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-redis.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-redis.err; exit 0; }
      server || exit 0
      # the keys hold something else first, so only the client's set can make them rust and tokio
      mini-redis-cli --port 8080 set language unset >/dev/null
      mini-redis-cli --port 8080 set runtime unset >/dev/null
      timeout 20 ./target/debug/hello-redis 2>&1 | head -5
      stop_server
    expect: |
      language = Some(b"rust")
      runtime = Some(b"tokio")
      missing = None
    timeout: 300
  - name: the server has the values the client set
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/hello-redis || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      server || exit 0
      mini-redis-cli --port 8080 set language unset >/dev/null
      mini-redis-cli --port 8080 set runtime unset >/dev/null
      timeout 20 ./target/debug/hello-redis >/dev/null 2>&1
      mini-redis-cli --port 8080 get language
      mini-redis-cli --port 8080 get runtime
      stop_server
    expect: |
      "rust"
      "tokio"
    timeout: 300
solution: |
  cd /home/learner/lab/hello-redis
  cat > src/main.rs <<'RS'
  use mini_redis::{Result, client};

  #[tokio::main]
  async fn main() -> Result<()> {
      // this sandbox's mini-redis server listens on port 8080
      let mut client = client::connect("127.0.0.1:8080").await?;

      client.set("language", "rust".into()).await?;
      client.set("runtime", "tokio".into()).await?;

      for key in ["language", "runtime", "missing"] {
          let value = client.get(key).await?;
          println!("{key} = {value:?}");
      }

      Ok(())
  }
  RS
  cargo build
```

```task
id: worker-count
title: Two workers, whatever the environment says
goal: |
  `src/main.rs` in `~/lab/workers` has an `async fn main`, and doesn't compile.

  Make it run on a multi-thread runtime with exactly 2 worker threads, whatever `TOKIO_WORKER_THREADS` is set to. Don't change the body of `main`.

  `TOKIO_WORKER_THREADS=4 cargo run` and `TOKIO_WORKER_THREADS=1 cargo run` both print:

  ```
  flavor: MultiThread
  worker threads: 2
  tasks ran on: tokio-rt-worker
  ```
hints:
  - "`async fn main` needs `#[tokio::main]` above it, which builds the runtime and blocks on `main`."
  - "`#[tokio::main(worker_threads = 2)]` sets the count, and a count in the code overrides `TOKIO_WORKER_THREADS`."
folder: /home/learner/lab/workers
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/workers/Cargo.toml ]; then
    pkg /home/learner/lab/workers
    cat > /home/learner/lab/workers/src/main.rs <<'RS'
  use std::collections::BTreeSet;
  use std::thread;
  use tokio::runtime::Handle;

  async fn main() {
      let runtime = Handle::current();
      println!("flavor: {:?}", runtime.runtime_flavor());
      println!("worker threads: {}", runtime.metrics().num_workers());

      // eight tasks, each giving the name of the thread it ran on
      let mut handles = Vec::new();
      for _ in 0..8 {
          handles.push(tokio::spawn(async {
              thread::current().name().unwrap_or("unnamed").to_string()
          }));
      }
      let mut names = BTreeSet::new();
      for handle in handles {
          names.insert(handle.await.unwrap());
      }
      let names: Vec<String> = names.into_iter().collect();
      println!("tasks ran on: {}", names.join(", "));
  }
  RS
  fi
checks:
  - name: cargo run uses 2 workers with TOKIO_WORKER_THREADS set to 4, and to 1
    run: |
      cd /home/learner/lab/workers || exit 1
      cargo build -q 2>/var/cache/sy-grade/workers.err || { grep -m 1 -E '^error' /var/cache/sy-grade/workers.err; exit 0; }
      for n in 4 1; do
        echo "TOKIO_WORKER_THREADS=$n:"
        TOKIO_WORKER_THREADS=$n timeout 20 ./target/debug/workers 2>&1 | head -5
      done
    expect: |
      TOKIO_WORKER_THREADS=4:
      flavor: MultiThread
      worker threads: 2
      tasks ran on: tokio-rt-worker
      TOKIO_WORKER_THREADS=1:
      flavor: MultiThread
      worker threads: 2
      tasks ran on: tokio-rt-worker
    timeout: 300
solution: |
  cd /home/learner/lab/workers
  sed -i 's/^async fn main() {$/#[tokio::main(worker_threads = 2)]\nasync fn main() {/' src/main.rs
  TOKIO_WORKER_THREADS=4 cargo run
```

```task
id: hand-built-runtime
title: A runtime built by hand
goal: |
  In `~/lab/my-runtime`, `runtime()` in `src/lib.rs` builds the runtime `src/main.rs` runs on. It's meant to have three worker threads named `lab-worker`, with timers and I/O, but `cargo run` panics.

  Fix `runtime()`. `cargo run` prints:

  ```
  worker threads: 3
  tasks ran on: lab-worker, lab-worker, lab-worker
  ```

  A test also checks that a socket works on the runtime.
hints:
  - "The panic says what's missing: timers. A runtime from `Builder` has no timers or I/O until `enable_time()` and `enable_io()`, or `enable_all()` for both."
  - "`worker_threads(3)` sets the count and `thread_name(\"lab-worker\")` the threads' name, both before `build()`."
folder: /home/learner/lab/my-runtime
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/my-runtime/Cargo.toml ]; then
    pkg /home/learner/lab/my-runtime
    cat > /home/learner/lab/my-runtime/src/lib.rs <<'RS'
  use tokio::runtime::{Builder, Runtime};

  /// The runtime the program runs on: three worker threads named lab-worker, with timers and I/O.
  pub fn runtime() -> Runtime {
      Builder::new_multi_thread().build().unwrap()
  }
  RS
    cat > /home/learner/lab/my-runtime/src/main.rs <<'RS'
  use std::time::Duration;

  fn main() {
      let runtime = my_runtime::runtime();
      println!("worker threads: {}", runtime.metrics().num_workers());

      let names = runtime.block_on(async {
          let mut handles = Vec::new();
          for _ in 0..3 {
              handles.push(tokio::spawn(async {
                  tokio::time::sleep(Duration::from_millis(10)).await;
                  std::thread::current().name().unwrap_or("unnamed").to_string()
              }));
          }
          let mut names = Vec::new();
          for handle in handles {
              names.push(handle.await.unwrap());
          }
          names
      });
      println!("tasks ran on: {}", names.join(", "));
  }
  RS
  fi
checks:
  - name: cargo run uses three workers named lab-worker, and sleeps
    run: |
      cd /home/learner/lab/my-runtime || exit 1
      cargo build -q 2>/var/cache/sy-grade/my-runtime.err || { grep -m 1 -E '^error' /var/cache/sy-grade/my-runtime.err; exit 0; }
      timeout 20 ./target/debug/my-runtime 2>/var/cache/sy-grade/my-runtime.run || grep -m 1 -A 1 panicked /var/cache/sy-grade/my-runtime.run | tail -1
    expect: |
      worker threads: 3
      tasks ran on: lab-worker, lab-worker, lab-worker
    timeout: 300
  - name: runtime() has three lab-worker threads, timers and I/O
    run: |
      # a test of the learner's library
      d=/var/cache/sy-grade/my-runtime
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/my-runtime/src /home/learner/lab/my-runtime/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/runtime.rs <<'RS'
      use my_runtime::runtime;
      use std::time::{Duration, Instant};

      #[test]
      fn three_named_workers_with_timers_and_io() {
          let rt = runtime();
          assert_eq!(rt.metrics().num_workers(), 3);
          let (name, slept) = rt.block_on(async {
              tokio::spawn(async {
                  let started = Instant::now();
                  tokio::time::sleep(Duration::from_millis(20)).await;
                  (std::thread::current().name().map(String::from), started.elapsed() >= Duration::from_millis(20))
              })
              .await
              .unwrap()
          });
          assert_eq!(name.as_deref(), Some("lab-worker"));
          assert!(slept);
          // I/O: a socket on any free port
          rt.block_on(async {
              tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
          });
      }
      RS
      if TOKIO_WORKER_THREADS=5 timeout 100 cargo test -q --test runtime >/dev/null 2>&1; then echo "three lab-workers, timers, I/O"; else echo "the test fails"; fi
    expect: "three lab-workers, timers, I/O"
    timeout: 300
solution: |
  cd /home/learner/lab/my-runtime
  cat > src/lib.rs <<'RS'
  use tokio::runtime::{Builder, Runtime};

  /// The runtime the program runs on: three worker threads named lab-worker, with timers and I/O.
  pub fn runtime() -> Runtime {
      Builder::new_multi_thread()
          .worker_threads(3)
          .thread_name("lab-worker")
          .enable_all()
          .build()
          .unwrap()
  }
  RS
  cargo run
```
