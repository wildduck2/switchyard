---
id: concurrency-and-limits
title: "Concurrency and limits"
summary: "A server that accepts whatever arrives is a server somebody can take down with a shell loop. This lesson gives `kvd` the two limits it is still missing: a cap on the connections it serves at once, kept by a `Semaphore` whose permit lives exactly as long as the task that holds it, and a limit on how long a connection may say nothing, kept by `tokio::time::timeout` around the read. Both are told to the client in the protocol's own `ERR` line rather than by a silent close, both are on the command line with a range clap enforces, and the tests that pin them read with a ceiling so a server that says nothing fails instead of hanging."
minutes: 55
objectives:
  - "Cap the work in flight with a semaphore, and answer the client that is over the cap"
  - "Tie a permit to a task's life, so the slot comes back when the task ends"
  - "Put a ceiling on a read with `tokio::time::timeout`, and act on the three things it can say"
  - "Let clap refuse a limit that cannot work, with a range on the value parser"
  - "Keep every read in a socket test bounded, so a failure is a failure and not a hang"
sources:
  - title: "tokio::sync::Semaphore"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Semaphore.html
  - title: "Semaphore::try_acquire_owned"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Semaphore.html#method.try_acquire_owned
  - title: "tokio::time::timeout"
    url: https://docs.rs/tokio/latest/tokio/time/fn.timeout.html
  - title: "std::time::Duration"
    url: https://doc.rust-lang.org/std/time/struct.Duration.html
  - title: "clap: value_parser!"
    url: https://docs.rs/clap/latest/clap/macro.value_parser.html
  - title: "Struct update syntax"
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html#creating-instances-from-other-instances-with-struct-update-syntax
---

## What a limit is for

A server with no limits is not a fast server, it is a server with its failure mode left as an exercise for whoever finds it. Three questions have no answer in `kvd` as the last lesson left it: how long a line may be, how many clients may be served at once, and how long one of them may say nothing at all.

The first already has an answer, and it was the first thing this capstone wrote. `MAX_LINE` in `src/codec.rs` is 4096 bytes, and a client that sends more than that without a newline gets its connection ended rather than a buffer that grows until the machine stops. That limit is the one the protocol can enforce on its own, because the codec sees the bytes.

The other two are the server's, and this lesson is both of them:

- A cap on the connections served at once, which is a `Semaphore` with that many permits, taken when a connection is accepted and given back when its task ends. A client over the cap is told so in the protocol's own words and closed.
- A limit on how long a connection may say nothing, which is `tokio::time::timeout` around the read. A client that has said nothing for that long is told and let go.

Neither of these is about speed. A cap of 128 is not there because the 129th connection would be slow; it is there because ten thousand idle connections are ten thousand sockets, buffers and tasks that the machine pays for whether the clients ever send anything or not, and because the cheapest way to take a server down is to open connections and go away. The idle limit is the other half of the same thing: a connection nobody is using is a connection nobody will close, unless the server does it.

Both limits are told to the client. A silent close is a server that looks broken; `ERR too many connections, the limit is 1` is a server that is working as designed and says so. The protocol already had the line for it — `Response::Err` from lesson 1 — and using it means the refusal goes out through the same encoder as everything else.

## Two more features

```console runnable
$ cargo add tokio -F time,sync
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + bytes
             + fs
             + io-util
             + libc
             + macros
             + net
             + rt
             + rt-multi-thread
             + socket2
             + sync
             + time
             + tokio-macros
             - full
             - io-std
             - io-uring
             - mio
             - parking_lot
             - process
             - schedule-latency
             - signal
             - signal-hook-registry
             - taskdump
             - test-util
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 41 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
clap = { version = "4.6.7", features = ["derive"] }
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "macros", "net", "io-util", "fs", "time", "sync"] }
tokio-util = { version = "0.7.20", features = ["codec"] }
```

- `time` and `sync` in one `cargo add`, and the manifest's `tokio` line now names seven features. `time` is the timers: `tokio::time::timeout`, `sleep`, `interval`, and the clock the runtime drives them with. `sync` is the locks and channels: `Mutex`, `Semaphore`, `mpsc`, `oneshot`, `watch`.
- `+ sync` is interesting, because the last lesson used `tokio::sync::Mutex` and its own output listed `sync` as off. It compiled anyway: `tokio-util`, which this project depends on for `codec`, depends on `tokio` with `sync` on, and cargo unifies features — a dependency enabled for anyone in the graph is enabled for everyone. The code worked because of a choice another crate made.
- That is a bad place to leave a program. Naming `sync` in our own manifest costs nothing, compiles to exactly the same binary, and means the project keeps building the day `tokio-util` stops needing it. A feature your code uses is a feature your manifest asks for.
- `time` is genuinely new, and nothing in the graph had turned it on. It is also what makes a timeout cheap: a timer in tokio is an entry in a hierarchical wheel the runtime already turns once per tick, not a thread and not a syscall per deadline, which is why a hundred thousand connections each with a five-minute idle timer is an affordable thing to ask for.
- Still off after this: `signal`, `process`, `test-util`, `tracing`. Two of those are the next lesson.

## The limits, and the two places they are kept

```console runnable
$ cat src/server.rs
//! The server: a listener, a task for each connection, and the limits on both.

use crate::{
    codec::{Codec, CodecError},
    proto::{Request, Response},
    service::Service,
};
use futures::{SinkExt, StreamExt};
use std::{io, sync::Arc, time::Duration};
use tokio::{
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};
use tokio_util::codec::Framed;

/// How many clients at once, and how long one of them may say nothing
#[derive(Debug, Clone, Copy)]
pub struct Limits {
    /// The most connections served at once; a client over the limit is told so and closed
    pub connections: usize,
    /// How long a connection may say nothing before it is let go
    pub idle: Duration,
}

impl Default for Limits {
    fn default() -> Limits {
        Limits {
            connections: 128,
            idle: Duration::from_secs(300),
        }
    }
}

/// Accept connections for as long as the listener lives, with a task for each one there is room for
///
/// It ends only if accepting fails, which is the listener itself going wrong. A connection that
/// fails is that connection's business: it is reported and the next client is served.
pub async fn serve(listener: TcpListener, service: Arc<Service>, limits: Limits) -> io::Result<()> {
    let connections = Arc::new(Semaphore::new(limits.connections));
    loop {
        let (socket, peer) = listener.accept().await?;
        let permit = match Arc::clone(&connections).try_acquire_owned() {
            Ok(permit) => permit,
            Err(_) => {
                tokio::spawn(refuse(socket, limits.connections));
                continue;
            }
        };
        let service = Arc::clone(&service);
        tokio::spawn(async move {
            if let Err(e) = connection(socket, service, limits.idle).await {
                eprintln!("kvd: {peer}: {e}");
            }
            drop(permit);
        });
    }
}

/// Tell a client there is no room for it, and close
async fn refuse(socket: TcpStream, connections: usize) {
    let mut frames = Framed::new(socket, Codec);
    let answer = Response::Err(format!("too many connections, the limit is {connections}"));
    let _ = frames.send(answer).await;
}

/// Serve one client until it quits, hangs up, says nothing for too long, or sends something that
/// isn't frames
pub async fn connection(
    socket: TcpStream,
    service: Arc<Service>,
    idle: Duration,
) -> Result<(), CodecError> {
    let mut frames = Framed::new(socket, Codec);
    loop {
        let frame = match timeout(idle, frames.next()).await {
            Ok(Some(frame)) => frame,
            Ok(None) => break,
            Err(_elapsed) => {
                frames
                    .send(Response::Err(format!("nothing said for {idle:?}")))
                    .await?;
                break;
            }
        };
        let request = match frame? {
            Ok(request) => request,
            Err(bad) => {
                frames.send(Response::Err(bad.to_string())).await?;
                continue;
            }
        };
        let quit = request == Request::Quit;
        frames.send(service.apply(&request).await).await?;
        if quit {
            break;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{Limits, serve};
    use crate::service::Service;
    use std::{net::SocketAddr, sync::Arc, time::Duration};
    use tokio::{
        io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
        net::{TcpListener, TcpStream},
        time::{sleep, timeout},
    };

    /// How long a test waits for a server that ought to have answered by now
    const PATIENCE: Duration = Duration::from_secs(5);

    /// A server on a port the operating system picked, with the limits it is given
    async fn server_with(limits: Limits) -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(serve(listener, Arc::new(Service::in_memory()), limits));
        addr
    }

    /// A server with the limits the spec sets
    async fn server() -> SocketAddr {
        server_with(Limits::default()).await
    }

    /// A connection that reads its answers a line at a time
    async fn client(addr: SocketAddr) -> BufReader<TcpStream> {
        BufReader::new(TcpStream::connect(addr).await.unwrap())
    }

    /// Read one line of whatever the server says, rather than wait for one for ever
    async fn hear(client: &mut BufReader<TcpStream>) -> String {
        let mut answer = String::new();
        timeout(PATIENCE, client.read_line(&mut answer))
            .await
            .expect("the server said nothing")
            .unwrap();
        answer.trim_end().to_string()
    }

    /// Send one line, read the one line back
    async fn ask(client: &mut BufReader<TcpStream>, line: &str) -> String {
        client
            .write_all(format!("{line}\n").as_bytes())
            .await
            .unwrap();
        hear(client).await
    }

    /// The server has said all it is going to and has closed
    async fn gone(client: &mut BufReader<TcpStream>) {
        let mut after = String::new();
        let read = timeout(PATIENCE, client.read_line(&mut after))
            .await
            .expect("the connection is still open");
        assert_eq!(read.unwrap(), 0, "the server went on to say {after:?}");
    }

    #[tokio::test]
    async fn a_session_over_a_socket() {
        let mut client = client(server().await).await;
        let mut answers = Vec::new();
        for line in [
            "PING",
            "SET greeting hello world",
            "GET greeting",
            "COUNT",
            "NOPE",
            "DEL greeting",
            "GET greeting",
        ] {
            answers.push(ask(&mut client, line).await);
        }
        assert_eq!(
            answers,
            [
                "PONG",
                "OK",
                "VALUE hello world",
                "COUNT 1",
                "ERR unknown command \"NOPE\"",
                "OK",
                "NIL",
            ]
        );
    }

    #[tokio::test]
    async fn two_clients_share_one_store() {
        let addr = server().await;
        let mut first = client(addr).await;
        let mut second = client(addr).await;
        assert_eq!(ask(&mut first, "SET a 1").await, "OK");
        assert_eq!(ask(&mut second, "GET a").await, "VALUE 1");
        assert_eq!(ask(&mut second, "SET a 2").await, "OK");
        assert_eq!(ask(&mut first, "GET a").await, "VALUE 2");
    }

    #[tokio::test]
    async fn quit_is_answered_and_then_the_connection_is_over() {
        let mut client = client(server().await).await;
        assert_eq!(ask(&mut client, "QUIT").await, "BYE");
        gone(&mut client).await;
    }

    #[tokio::test]
    async fn a_line_that_isnt_a_frame_ends_the_connection() {
        let mut client = client(server().await).await;
        client.write_all(&vec![b'k'; 5000]).await.unwrap();
        gone(&mut client).await;
    }

    #[tokio::test]
    async fn a_client_over_the_cap_is_told_so() {
        let addr = server_with(Limits {
            connections: 1,
            ..Limits::default()
        })
        .await;
        let mut first = client(addr).await;
        assert_eq!(ask(&mut first, "PING").await, "PONG");
        let mut second = client(addr).await;
        assert_eq!(
            hear(&mut second).await,
            "ERR too many connections, the limit is 1"
        );
        gone(&mut second).await;
    }

    #[tokio::test]
    async fn a_connection_that_says_nothing_is_let_go() {
        let addr = server_with(Limits {
            idle: Duration::from_millis(200),
            ..Limits::default()
        })
        .await;
        let mut client = client(addr).await;
        assert_eq!(hear(&mut client).await, "ERR nothing said for 200ms");
        gone(&mut client).await;
    }

    #[tokio::test]
    async fn the_slot_comes_back_when_a_client_leaves() {
        let addr = server_with(Limits {
            connections: 1,
            ..Limits::default()
        })
        .await;
        let mut first = client(addr).await;
        assert_eq!(ask(&mut first, "QUIT").await, "BYE");
        for _ in 0..100 {
            let mut next = client(addr).await;
            if ask(&mut next, "PING").await == "PONG" {
                return;
            }
            sleep(Duration::from_millis(10)).await;
        }
        panic!("the slot never came back");
    }
}
```

- `Limits` is the whole configuration of the server in one `Copy` struct: a count and a `Duration`. It is `Copy` because the accept loop needs it in every iteration — a type that moved would be gone after the first connection — and copying sixteen bytes per accept is not a cost worth thinking about.
- `Default` is written out rather than derived, because the defaults are 128 and 300 seconds and a derived default is zero of everything: no connections served and no patience at all. Writing it by hand also puts the spec's two numbers in one place a reader can find.
- `serve` takes the limits by value and makes one `Semaphore` with `limits.connections` permits. A semaphore is a counter with a queue: permits go out, permits come back, and a task that asks when there are none either waits or is told there are none. This one is wrapped in an `Arc` because every connection task needs to hold one of its permits, and tokio's owned permits are the shape that allows it.
- `Arc::clone(&connections).try_acquire_owned()` is the whole cap. `try_acquire_owned` takes `self: Arc<Self>`, which is why the clone is on the calling side rather than inside: the permit it gives back owns a share of the semaphore, so the semaphore cannot be dropped while a permit is out, and the permit can be moved into a task that outlives this iteration of the loop.
- `try_` is the important half of the name. `acquire_owned` would wait for a permit, and a waiting accept loop is a server that stops accepting — the client over the cap would get a connection that goes quiet rather than an answer, and so would the next hundred. `try_acquire_owned` returns straight away, either with a permit or with the news that there are none.
- `Err(_)` covers both of `TryAcquireError`: `NoPermits`, which is the cap, and `Closed`, which is a semaphore somebody closed. Nothing in this program ever closes it, so the two are one case here, and the underscore says that honestly rather than pretending to tell them apart.
- The refusal is spawned, not written inline. Writing it in the accept loop would hold the loop for as long as the write took, which for a client that has stopped reading is as long as the kernel's send buffer takes to fill — the one slow client would stop every other client being accepted. A task costs a few dozen bytes; the loop goes back to accepting.
- `refuse` is three lines and uses the protocol: a `Framed` over the socket, one `Response::Err` sent through the same encoder as every other answer, and then the function ends, which drops the `Framed`, which closes the socket. The `let _ =` is there because a client that has already gone away is not an error worth reporting on the way to dropping its socket.
- Note what `refuse` never does: read. The refusal is written without looking at anything the client sent, because at this point the server has decided not to serve it. That has one consequence worth knowing about: closing a socket while bytes the client sent are still sitting unread in its receive queue resets the connection rather than closing it politely, and a reset throws away whatever the client had not yet read — including, sometimes, the refusal. A client that connects and listens is always told; a client that fires a request and then reads may be reset first. That is why the demo below connects without saying anything, and why the test reads before it writes.
- The permit is moved into the connection's task, and `drop(permit)` is the last line of that task. It would be dropped there anyway, by the end of the block, so the line adds nothing to the program — it adds the sentence a reader needs, which is that the slot comes back here, after the connection is finished with, and nowhere else. An `OwnedSemaphorePermit` returns its permit when it is dropped; a task that panicked still drops it; forgetting one on purpose takes a method called `forget`.
- Tying the permit to the task rather than to a counter you increment and decrement is the point. There is no path out of that block — a clean end, an error, a panic — that leaks a slot, because the compiler is the one that writes the decrement.
- `connection` is the same function as the last lesson's with one thing changed: the read is wrapped. `timeout(idle, frames.next()).await` gives `Result<Option<...>, Elapsed>`, and the three arms of the match are the three things that can happen to a read. `Ok(Some(frame))` is a line. `Ok(None)` is the client hanging up, which ends the connection without a word, because there is nobody to say it to. `Err(_elapsed)` is the limit, which gets the `ERR` line and then ends.
- The message puts the limit in with `{idle:?}`, which leans on `Duration`'s own `Debug`: it prints 300s for five minutes and 200ms for a fifth of a second. The alternative is `as_secs`, which would tell a test with a two-hundred-millisecond limit that it waited zero seconds. A message that is right for both the server and its tests is worth the `:?`.
- Giving up on `frames.next()` does not lose data. The future being dropped holds a borrow of the `Framed`, not the bytes: anything read from the socket is already in the `Framed`'s own buffer, and a half-received line is still there when the next read starts. A timeout around a read whose partial state lived in the future would be a corrupt-stream bug; this one is safe because tokio-util keeps the buffer on the outside.
- The timer runs per read, not per connection. A client that sends something every second is never let go, however long it stays; the limit is on silence.
- `PATIENCE` and the three test helpers are the other half of this lesson. `hear` is a read with a ceiling: a server that ought to have answered and did not makes the test fail in five seconds rather than hang until something kills it. `ask` is a write and a `hear`. `gone` is the assertion that the server has closed, with the same ceiling and a message that prints what it said instead.
- Every read in this module now goes through one of those three, which is what makes the tasks at the end of this lesson safe to grade. A test that hangs is worse than a test that fails: it tells you nothing, and it takes the whole suite with it.
- `a_client_over_the_cap_is_told_so` builds its own limits with `Limits { connections: 1, ..Limits::default() }` — struct update syntax, one field changed and the rest taken from the default. It then takes the only slot with a client that proves it is being served, connects a second, and reads the refusal and the close. The `PING` first matters: without it the test would race the server's accept.
- `a_connection_that_says_nothing_is_let_go` sets the idle limit to two hundred milliseconds and says nothing at all. The message it expects is the `Duration` one, which is how the test also pins the formatting.
- `the_slot_comes_back_when_a_client_leaves` is the one that cannot assert immediately. The permit is dropped when the connection's task ends, which is a moment after the client reads `BYE` — the socket closes first, the task ends after. So the test tries, up to a hundred times, ten milliseconds apart, and panics with what never happened if the slot never comes back. A fixed sleep would be a bet on a loaded machine; a bounded poll is the same test without the bet.

## The binary

```console runnable
$ cat src/main.rs
//! The `kvd` server: read the arguments, replay the log, bind the address, serve until it is stopped.

use clap::Parser;
use kvd::{
    server::{self, Limits},
    service::Service,
};
use std::{net::SocketAddr, path::PathBuf, process::ExitCode, sync::Arc, time::Duration};
use tokio::net::TcpListener;

/// A key-value server with a line protocol
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The address to listen on
    #[arg(long, value_name = "ADDR", default_value = "127.0.0.1:8080")]
    addr: SocketAddr,

    /// The log of changes to replay on start and append to
    #[arg(long, value_name = "PATH", default_value = "kvd.log")]
    log: PathBuf,

    /// The most clients served at once
    #[arg(long, value_name = "N", default_value_t = 128, value_parser = clap::value_parser!(u16).range(1..))]
    max_connections: u16,

    /// How long a connection may say nothing, in seconds
    #[arg(long, value_name = "SECONDS", default_value_t = 300, value_parser = clap::value_parser!(u64).range(1..))]
    idle_timeout: u64,
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
    let limits = Limits {
        connections: usize::from(args.max_connections),
        idle: Duration::from_secs(args.idle_timeout),
    };
    let (service, replay) = match Service::open(&args.log).await {
        Ok(opened) => opened,
        Err(e) => {
            eprintln!("kvd: {}: {e}", args.log.display());
            return ExitCode::from(2);
        }
    };
    println!(
        "replayed {} changes from {}",
        replay.applied,
        args.log.display()
    );
    if replay.skipped > 0 {
        eprintln!(
            "kvd: {}: {} lines were not a change and were skipped",
            args.log.display(),
            replay.skipped
        );
    }
    let listener = match TcpListener::bind(args.addr).await {
        Ok(listener) => listener,
        Err(e) => {
            eprintln!("kvd: {}: {e}", args.addr);
            return ExitCode::from(2);
        }
    };
    let addr = listener.local_addr().unwrap_or(args.addr);
    println!(
        "limits: {} connections, {:?} idle",
        limits.connections, limits.idle
    );
    println!("kvd {} listening on {addr}", env!("CARGO_PKG_VERSION"));
    if let Err(e) = server::serve(listener, Arc::new(service), limits).await {
        eprintln!("kvd: {e}");
        return ExitCode::from(1);
    }
    ExitCode::SUCCESS
}
$ cargo build -q --offline && echo built
built
$ ./target/debug/kvd --help
A key-value server with a line protocol

Usage: kvd [OPTIONS]

Options:
      --addr <ADDR>             The address to listen on [default: 127.0.0.1:8080]
      --log <PATH>              The log of changes to replay on start and append to [default: kvd.log]
      --max-connections <N>     The most clients served at once [default: 128]
      --idle-timeout <SECONDS>  How long a connection may say nothing, in seconds [default: 300]
  -h, --help                    Print help
  -V, --version                 Print version
$ ./target/debug/kvd --max-connections 0; echo "exit $?"
error: invalid value '0' for '--max-connections <N>': 0 is not in 1..=65535

For more information, try '--help'.
exit 2
```

- Two arguments, and the interesting part of both is the `value_parser`. `clap::value_parser!(u16).range(1..)` parses into a `u16` and refuses anything outside 1 to 65535, which is where the error below comes from: clap rejects the value before `main` runs, prints the usage line, and exits 2.
- A cap of zero is a server that refuses everyone, and an idle limit of zero is a server that lets go of every client the moment it connects. Both are configurations with no use, and the cheapest place to say so is the parser — one attribute, no `if` in `main`, and the message names the flag and the range.
- `u16` for a connection cap is a deliberate ceiling of 65535, which is also roughly the number of ports one client address has. A cap above that is a number somebody typed by accident.
- `usize::from(args.max_connections)` rather than `as`: a `u16` fits in a `usize` on every platform Rust supports, so the conversion is infallible and `From` is the way to spell an infallible conversion. `as` would compile just as well and would also compile if the type ever changed to something that truncates.
- `Duration::from_secs(args.idle_timeout)` turns the seconds into the type the server wants, in `main`, which is where the outside world's units are turned into the program's.
- The new `limits:` line is printed before the listening line, because an operator reading a log wants to know what the server will do before being told that it started.
- `--help` has four options now, and each one's description is the doc comment above the field. The default values in brackets come from `default_value_t`, which is clap printing the value rather than a string somebody kept in step by hand.

## A cap of one

```console runnable
$ ./target/debug/kvd --max-connections 1 > /var/tmp/kvd-out1.log 2>&1 &
$ cat /var/tmp/kvd-out1.log
replayed 0 changes from kvd.log
limits: 1 connections, 300s idle
kvd 0.1.0 listening on 127.0.0.1:8080
$ (printf 'PING\n'; sleep 6) | nc 127.0.0.1 8080 > /var/tmp/first.out &
$ cat /var/tmp/first.out
PONG
$ nc -q 2 127.0.0.1 8080 < /dev/null
ERR too many connections, the limit is 1
$ wait   # the first client's six seconds are up
$ printf 'PING\nQUIT\n' | nc -q 2 127.0.0.1 8080
PONG
BYE
```

- A server with `--max-connections 1`, and the `limits:` line says so: one connection, 300 seconds of patience.
- The first client sends `PING`, gets `PONG`, and then holds the connection open for six seconds doing nothing. That is the one slot taken, and the shell waits for the `PONG` to appear in the file rather than sleeping a guessed amount of time.
- The second client connects while the first is still there and is told: `ERR too many connections, the limit is 1`. It sends nothing — as the code above explains, a client that has already pushed a request can be reset before it reads the refusal — and `nc -q 2` is what makes it wait a moment for an answer after its own end of the conversation is finished.
- Then the first client's six seconds are up, its `nc` ends, the connection closes, the task ends, the permit goes back. The third client gets `PONG` and `BYE` from the same server that refused the second one, on the same port, a second later. The cap is on connections at once, not on connections ever.
- What the server does not print is the refusal. A line per refused client would be a log a client can fill at will — which is the next lesson's subject, where the server gets a proper way to say what it is doing.

## Two seconds of silence

```console runnable
$ ./target/debug/kvd --idle-timeout 2 > /var/tmp/kvd-out2.log 2>&1 &
$ sed -n '2p' /var/tmp/kvd-out2.log
limits: 128 connections, 2s idle
$ s=$(date +%s); export s; sleep 5 | nc 127.0.0.1 8080 | while read -r line; do echo "$(($(date +%s) - s)) seconds in: $line"; done
2 seconds in: ERR nothing said for 2s
$ (printf 'PING\n'; sleep 1; printf 'PING\nQUIT\n') | nc -q 5 127.0.0.1 8080
PONG
PONG
BYE
$ (printf 'PING\n'; sleep 3; printf 'PING\nQUIT\n') | nc -q 5 127.0.0.1 8080
PONG
ERR nothing said for 2s
```

- A server with `--idle-timeout 2`, which is the same limit as the default except in units a demo can wait for.
- The client connects and says nothing. The line comes back two seconds later — the shell timestamps each line as it reads it, so the two is measured, not asserted — and it says `ERR nothing said for 2s`, which is `Duration`'s own `Debug` and the number the server was started with.
- `nc` itself does not end there. Its stdin is a `sleep 5`, so it sits for three more seconds with a socket the server has already closed before it notices. That is a client bug and a useful one to see: the server let go at two seconds whatever the client thought, which is the whole point of a server-side limit.
- The client that says `PING`, waits one second, and says `PING` again gets both answers and its `BYE`. One second is under the limit, and the limit is per read: a connection that keeps talking is never let go, however long it lives.
- The client that waits three seconds between the two gets the first `PONG`, then `ERR nothing said for 2s`, and never an answer to its second `PING`. The server had let it go a second before it spoke, and the line it sent after that went to a socket with nobody at the other end.

## The tests

```console runnable
$ cargo test --offline 2>&1 | grep -E 'Running|Doc-tests|^running|^test result|^all doctests'
     Running unittests src/lib.rs (target/debug/deps/kvd-60f36fae75bef485)
running 38 tests
test result: ok. 38 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.21s
     Running unittests src/main.rs (target/debug/deps/kvd-3db82fec78c4ccb5)
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
   Doc-tests kvd
running 1 test
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.24s; merged doctests compilation took 0.24s
$ cargo test --offline --lib server:: 2>&1 | grep -E '^test server'
test server::tests::a_client_over_the_cap_is_told_so ... ok
test server::tests::a_line_that_isnt_a_frame_ends_the_connection ... ok
test server::tests::a_session_over_a_socket ... ok
test server::tests::quit_is_answered_and_then_the_connection_is_over ... ok
test server::tests::the_slot_comes_back_when_a_client_leaves ... ok
test server::tests::two_clients_share_one_store ... ok
test server::tests::a_connection_that_says_nothing_is_let_go ... ok
```

- 38 unit tests and the doc test: eight for the words, eight for the frames, five for the store, five for the log, five for the service, seven for the server. Three more than the last lesson, and all three are about limits.
- The seven server tests are the ones that need a port, and they take a fifth of a second between them because the port is 0 and the clients are tasks. There is still no process, no fixed port and no sleep longer than ten milliseconds in the suite.
- `a_connection_that_says_nothing_is_let_go` is the slowest of them at two hundred milliseconds, which is the price of testing a timer: the only way to prove a limit fires is to wait for it. Keeping that number small is why the limit is a field rather than a constant.

## Clean

```console runnable
$ cargo clippy -q --offline --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs Cargo.toml
  181 src/codec.rs
   13 src/lib.rs
  198 src/log.rs
   76 src/main.rs
  262 src/proto.rs
  263 src/server.rs
  144 src/service.rs
  106 src/store.rs
   11 Cargo.toml
 1254 total
```

- Clippy with warnings as errors over every target, rustfmt agreeing, and 1254 lines of which `src/server.rs` is 263.
- What the service still cannot do: stop on ctrl-c without cutting off whatever was in flight, or say anything about what it is doing beyond the three lines it prints on start. That is the next lesson, and after it the client and the tests that drive the whole binary.
## Check yourself

```quiz
id: the-sync-feature
question: "The last lesson used `tokio::sync::Mutex` while its own `cargo add` output listed `sync` as off, and it compiled. Why, and why name `sync` in the manifest now?"
options:
  - text: "`tokio-util` depends on `tokio` with `sync` on, and cargo unifies features across the graph — so the code was relying on another crate's choice, which naming it ends"
    correct: true
  - text: "`sync` is part of tokio's default features, and the `cargo add` list only shows the ones named explicitly"
    why: "The list shows every feature with a plus or a minus, and `sync` had a minus. Defaults appear as on."
  - text: "`tokio::sync::Mutex` is behind no feature gate; only the channels in that module are"
    why: "The whole module is gated. If nothing in the graph had asked for it, the import would not have resolved."
explain: "Feature unification is a build-wide union, so a feature anyone enables is enabled for everyone. That makes it easy to depend on by accident and cheap to stop depending on."
```

```quiz
id: why-try
question: "`serve` uses `try_acquire_owned` rather than `acquire_owned`. What would waiting for a permit in the accept loop cost?"
options:
  - text: "The loop would stop accepting, so the client over the cap would get a connection that goes silent instead of a refusal — and so would every client after it"
    correct: true
  - text: "It would deadlock, because the permit can only be given back by a task the loop has not spawned yet"
    why: "The tasks already spawned give theirs back, so it would resume eventually. The cost is what happens in the meantime."
  - text: "Nothing, as long as the connection cap is high enough that the wait is rare"
    why: "Rare is not the issue: the whole purpose of a cap is the case where it is reached, and that is exactly when the loop would stop."
explain: "A server at its limit should still be able to say so. That needs an accept loop that keeps accepting, which needs an acquire that does not wait."
```

```quiz
id: the-permit
question: "What does moving an `OwnedSemaphorePermit` into the connection's task buy over incrementing and decrementing a counter?"
options:
  - text: "There is no way out of the task — clean end, error, or panic — that leaks a slot, because the drop is what gives it back"
    correct: true
  - text: "It makes the count atomic, which a counter would not be"
    why: "A counter can be atomic too. The difference is who remembers to decrement it."
  - text: "It lets the task hand the slot to the next client directly, without going through the semaphore"
    why: "The permit goes back to the semaphore when it drops, and the accept loop takes the next one from there."
explain: "The leak this prevents is the one nobody notices: an early return on an error path that forgets the decrement, and a server that refuses everyone an hour later."
```

```quiz
id: three-arms
question: "`timeout(idle, frames.next()).await` is matched in three arms. What is the difference between `Ok(None)` and `Err(_elapsed)`?"
options:
  - text: "`Ok(None)` is the client having hung up, so there is nobody to tell; `Err` is the limit, and the client is still there to be told why it is being let go"
    correct: true
  - text: "`Ok(None)` is a line that was not a frame, and `Err` is a read that failed"
    why: "A line that is not a frame is `Ok(Some(Err(bad)))`, and a failed read is `Ok(Some(Err(..)))` from the codec. Neither is these two."
  - text: "`Ok(None)` is an empty line, and `Err` is the timeout"
    why: "An empty line is a frame: it parses to the empty-request error and is answered with `ERR`."
explain: "Both end the connection, and only one of them gets an answer. Sending to a client that has gone is a write that fails for no reason."
```

```quiz
id: cancelled-read
question: "When the timeout fires, the `frames.next()` future is dropped mid-read. Why can that not leave half a line to corrupt the next one?"
options:
  - text: "The bytes already read live in the `Framed`, not in the future, so a partly received line is still there whenever the next read starts"
    correct: true
  - text: "`timeout` finishes the read before it returns the error, so no read is ever actually cancelled"
    why: "It drops the future. That is what cancelling is, and it is why this question has an answer worth knowing."
  - text: "The connection ends after the timeout, so a corrupt buffer would never be read"
    why: "True here, and it would stop being true the moment the timeout did anything but break — which is why the real reason is the one about where the buffer lives."
explain: "This is what cancel safety means in practice: a future you may stop polling must keep its partial state somewhere that outlives it."
```

```quiz
id: the-poll-loop
question: "`the_slot_comes_back_when_a_client_leaves` connects up to a hundred times instead of asserting once. What race is it avoiding?"
options:
  - text: "The client sees `BYE` and the socket close before the task ends, and the permit is only given back when the task ends"
    correct: true
  - text: "The operating system may hold the port for a moment after a connection closes, so the next connect can fail"
    why: "A listening socket keeps accepting; it is the closed client side that lingers, and it has a fresh port each time."
  - text: "The semaphore gives permits back in a batch, so one connection ending may not free one immediately"
    why: "Each permit goes back on its own, as its own drop. The question is when that drop happens relative to what the client can see."
explain: "A fixed sleep would pass on an idle machine and fail on a loaded one. A bounded poll with a message for the give-up is the same test without the bet."
```

## Your turn

```task
id: the-cap
title: A cap on the clients at once
goal: |
  `~/lab/kvd` has the limits, the idle timeout, `refuse` and all thirty-eight tests, and `serve` accepts and spawns the way the last lesson left it — so the project builds, thirty-seven tests pass, and the one that says a client over the cap is told so does not. Make it pass, without changing the tests.

  - One semaphore for the whole server, with as many permits as the limits ask for.
  - A connection there is room for is served, and the slot it took comes back when its task ends, whatever ends it.
  - A connection there is no room for is handed to `refuse`, in a task of its own, and the loop goes straight back to accepting.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no import left unused.
hints:
  - "`Arc::new(Semaphore::new(limits.connections))` before the loop, not inside it: one semaphore for the server, not one per client."
  - "`try_acquire_owned` takes `self: Arc<Self>`, so it is called on a clone of the `Arc`, and the permit it gives back can be moved into a task."
  - "The `Err` arm is the cap: `tokio::spawn(refuse(socket, limits.connections));` and then `continue`."
  - "Move the permit into the connection's task. `drop(permit)` as its last line changes nothing and tells the next reader where the slot comes back."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_cap_todo
checks:
  - name: the tests are as they were, and all thirty-eight pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_client_over_the_cap_is_told_so' src/server.rs && grep -q 'fn the_slot_comes_back_when_a_client_leaves' src/server.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv7.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv7.test)"
      grep -c -E '^test result: ok\. 38 passed' /var/tmp/kv7.test
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: with a cap of one, the client over it is told so
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv7.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv7.err)"; exit 0; }
      rm -f /var/tmp/kv7.out /var/tmp/kv7.first /var/tmp/kv7.log
      ./target/debug/kvd --addr 127.0.0.1:0 --max-connections 1 --log /var/tmp/kv7.log > /var/tmp/kv7.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv7.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv7.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv7.out)
      (printf 'PING\n'; sleep 4) | nc 127.0.0.1 "$port" > /var/tmp/kv7.first &
      first=$!
      i=0
      until grep -q PONG /var/tmp/kv7.first; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the first client never got its PONG"; cat /var/tmp/kv7.out; kill $pid; exit 0; fi
      done
      cat /var/tmp/kv7.first
      nc -q 2 127.0.0.1 "$port" < /dev/null
      kill $first 2>/dev/null
      kill $pid
    expect: |
      PONG
      ERR too many connections, the limit is 1
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv7.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv7.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/server.rs"
  t = open(p).read()
  t = t.replace("    loop {\n", """    let connections = Arc::new(Semaphore::new(limits.connections));
      loop {
  """, 1)
  t = t.replace("        let service = Arc::clone(&service);\n", """        let permit = match Arc::clone(&connections).try_acquire_owned() {
              Ok(permit) => permit,
              Err(_) => {
                  tokio::spawn(refuse(socket, limits.connections));
                  continue;
              }
          };
          let service = Arc::clone(&service);
  """, 1)
  t = t.replace("        });\n", """            drop(permit);
          });
  """, 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-idle
title: Let go of a client that says nothing
goal: |
  `~/lab/kvd` has the cap, the limits and all thirty-eight tests, and the read in `connection` waits for ever the way the last lesson left it — so the project builds, thirty-seven tests pass, and the one that says a silent client is let go does not. Make it pass, without changing the tests.

  - A read waits no longer than the idle limit the connection was given.
  - A client that has said nothing for that long is told so in the protocol's own words, and then let go.
  - A client that hangs up still ends the connection with nothing said, because there is nobody to say it to.
  - A client that keeps talking is never let go, however long it stays: the limit is on one read, not on the connection.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no import and no argument left unused.
hints:
  - "`timeout(idle, frames.next()).await` gives `Result<Option<..>, Elapsed>`, which is three things that can come back and three arms to write."
  - "The message the test is waiting for prints the `Duration` itself with `:?` — 200ms for the test's limit, 300s for the server's default."
  - "`as_secs` would tell a test with a limit under a second that it waited no time at all."
  - "The timeout belongs around the read inside the loop, which is what makes it a limit on silence rather than on the connection's life."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_idle_todo
checks:
  - name: the tests are as they were, and all thirty-eight pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_connection_that_says_nothing_is_let_go' src/server.rs && grep -q 'async fn gone' src/server.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv8.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv8.test)"
      grep -c -E '^test result: ok\. 38 passed' /var/tmp/kv8.test
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: a second of silence is enough, and a client that talks is left alone
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv8.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv8.err)"; exit 0; }
      rm -f /var/tmp/kv8.out /var/tmp/kv8.log
      ./target/debug/kvd --addr 127.0.0.1:0 --idle-timeout 1 --log /var/tmp/kv8.log > /var/tmp/kv8.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv8.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv8.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv8.out)
      sleep 3 | nc -q 5 127.0.0.1 "$port"
      (printf 'PING\n'; sleep 0.5; printf 'PING\nQUIT\n') | nc -q 5 127.0.0.1 "$port"
      (printf 'PING\n'; sleep 2; printf 'PING\n') | nc -q 5 127.0.0.1 "$port"
      kill $pid
    expect: |
      ERR nothing said for 1s
      PONG
      PONG
      BYE
      PONG
      ERR nothing said for 1s
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv8.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv8.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/server.rs"
  t = open(p).read()
  read = t[t.index("        let frame = match frames.next") : t.index("        let request = match frame? {")]
  t = t.replace(read, """        let frame = match timeout(idle, frames.next()).await {
              Ok(Some(frame)) => frame,
              Ok(None) => break,
              Err(_elapsed) => {
                  frames
                      .send(Response::Err(format!("nothing said for {idle:?}")))
                      .await?;
                  break;
              }
          };
  """, 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
