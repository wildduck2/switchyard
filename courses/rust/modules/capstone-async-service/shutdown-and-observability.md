---
id: shutdown-and-observability
title: "Shutdown and observability"
summary: "A server that dies where it stands on ctrl-c, and that says nothing about itself except three lines at start, is a server nobody can operate. This lesson gives `kvd` an orderly stop — a `CancellationToken` through the accept loop and every connection, a drain that waits for the clients still in flight until a grace period runs out, and signal handling for both interrupt and terminate — and replaces every `println!` with `tracing`: a span per connection carrying the client's address, events at the levels an operator would choose, and `RUST_LOG` deciding at run time how much of it to print."
minutes: 60
objectives:
  - "Stop accepting on a cancellation token with `tokio::select!`, and tell the connections still open"
  - "Drain in-flight work by taking every permit back, with a deadline on the waiting"
  - "Handle interrupt and terminate, and exit 0 for a stop that was asked for"
  - "Replace printing with `tracing` events at levels, and a span that puts the client on every line"
  - "Choose what is printed at run time with `RUST_LOG` and an `EnvFilter`"
sources:
  - title: "tokio::select!"
    url: https://docs.rs/tokio/latest/tokio/macro.select.html
  - title: "tokio_util::sync::CancellationToken"
    url: https://docs.rs/tokio-util/latest/tokio_util/sync/struct.CancellationToken.html
  - title: "tokio::signal::ctrl_c"
    url: https://docs.rs/tokio/latest/tokio/signal/fn.ctrl_c.html
  - title: "tokio::signal::unix::signal"
    url: https://docs.rs/tokio/latest/tokio/signal/unix/fn.signal.html
  - title: "Semaphore::acquire_many"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Semaphore.html#method.acquire_many
  - title: "tracing: #[instrument]"
    url: https://docs.rs/tracing/latest/tracing/attr.instrument.html
  - title: "tracing_subscriber::EnvFilter"
    url: https://docs.rs/tracing-subscriber/latest/tracing_subscriber/filter/struct.EnvFilter.html
---

## What an orderly stop is

Press ctrl-c on `kvd` as the last lesson left it and the process dies between one instruction and the next. The log makes that survivable — every change was synced before its answer went out — but the clients are cut off mid-sentence, the connection tasks never finish, and whoever started the server gets exit code 130 as if something had gone wrong.

An orderly stop is two promises, and they are in that order:

- Stop taking new work. The listener is given up, so a client that connects after the stop started is refused by the operating system rather than accepted into a server that is leaving.
- Finish the work in hand. The connections still open are told, allowed to finish the request they are in the middle of, and waited for — but not for ever, because a client that has stopped reading would otherwise hold the server open all night. That wait has a deadline, and this lesson's is ten seconds.

And then exit 0, because the stop was asked for. A process manager reads the exit code: 0 means it did what it was told, and anything else is a service that failed and may want restarting.

What an orderly stop cannot be is universal. `SIGKILL` is not deliverable to the program — the kernel stops it, there is no handler, no drain and no last line in the log — and a power cut is `SIGKILL` for the whole machine. That is exactly why the last lesson's write-ahead log exists: the orderly stop is for the cases where the server gets a say, and the log is for the ones where it does not.

The other half of this lesson is being able to see any of it. Four `println!` lines at start are enough to know the server is up and nothing else: not which client sent what, not why a connection ended, not that a client is being refused every second because the cap is too low. `tracing` replaces those prints with events that have levels and fields, inside spans that say which connection they came from, and `RUST_LOG` decides at run time how much of it is printed — none of which costs anything when the level is off.

## Three dependencies

```console runnable
$ cargo add tokio -F signal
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
             + signal
             + signal-hook-registry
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
             - taskdump
             - test-util
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 43 packages to highest Rust 1.99.0 compatible versions
$ cargo add tracing
    Updating crates.io index
      Adding tracing v0.1.44 to dependencies
             Features:
             + attributes
             + std
             + tracing-attributes
             - async-await
             - log
             - log-always
             - max_level_debug
             - max_level_error
             - max_level_info
             - max_level_off
             - max_level_trace
             - max_level_warn
             - release_max_level_debug
             - release_max_level_error
             - release_max_level_info
             - release_max_level_off
             - release_max_level_trace
             - release_max_level_warn
             - valuable
    Updating crates.io index
     Locking 5 packages to highest Rust 1.99.0 compatible versions
      Adding once_cell v1.21.4
      Adding syn v2.0.119
      Adding tracing v0.1.44
      Adding tracing-attributes v0.1.31
      Adding tracing-core v0.1.36
$ cargo add tracing-subscriber -F env-filter
    Updating crates.io index
      Adding tracing-subscriber v0.3.23 to dependencies
             Features:
             + alloc
             + ansi
             + env-filter
             + fmt
             + matchers
             + nu-ansi-term
             + once_cell
             + registry
             + sharded-slab
             + smallvec
             + std
             + thread_local
             + tracing
             + tracing-log
             - chrono
             - json
             - local-time
             - parking_lot
             - regex
             - serde
             - serde_json
             - time
             - tracing-serde
             - valuable
             - valuable-serde
             - valuable_crate
    Updating crates.io index
     Locking 14 packages to highest Rust 1.99.0 compatible versions
      Adding aho-corasick v1.1.5
      Adding cfg-if v1.0.5
      Adding lazy_static v1.5.1
      Adding log v0.4.34
      Adding matchers v0.2.0
      Adding nu-ansi-term v0.50.3
      Adding regex-automata v0.4.18
      Adding regex-syntax v0.8.11
      Adding sharded-slab v0.1.7
      Adding smallvec v1.16.3
      Adding thread_local v1.1.10
      Adding tracing-log v0.2.0
      Adding tracing-subscriber v0.3.23
      Adding valuable v0.1.1
$ cat Cargo.toml
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
clap = { version = "4.6.7", features = ["derive"] }
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "macros", "net", "io-util", "fs", "time", "sync", "signal"] }
tokio-util = { version = "0.7.20", features = ["codec"] }
tracing = "0.1.44"
tracing-subscriber = { version = "0.3.23", features = ["env-filter"] }
```

- `tokio -F signal` is one more feature on a crate that is already there, and it brings `signal-hook-registry` with it: the signal handler is installed with `sigaction` and a self-pipe, and the registry is the crate that keeps that bookkeeping. Signals are the most awkward thing in Unix to make safe, and this is one line of manifest.
- `tracing` is the facade: the macros, the span machinery, and nothing that decides where the output goes. `+ attributes` is on by default, which is the `#[instrument]` attribute used below, and it brings `syn` because an attribute macro is a compiler plugin that parses Rust.
- `tracing-subscriber` is the implementation: the thing that formats events and decides which ones to keep. `env-filter` is the feature that reads `RUST_LOG`, and it is the expensive one — `matchers`, `regex-automata`, `regex-syntax` and `aho-corasick` are a regular expression engine, because a filter directive is a small language. `nu-ansi-term` is the colour, `tracing-log` catches anything in the graph still using the older `log` crate.
- 43 packages for the first add, then 5, then 14. That is the honest cost of observability in Rust: a server with tracing has three times the dependencies of one with `println!`. What it buys is a server you can ask questions of in production, and the usual trade is that you pay it once, in the binary, not per request.

## The token, the select and the drain

```console runnable
$ cat src/server.rs
//! The server: a listener, a task for each connection, the limits on both, and the orderly stop.

use crate::{
    codec::{Codec, CodecError},
    proto::{Request, Response},
    service::Service,
};
use futures::{SinkExt, StreamExt};
use std::{io, net::SocketAddr, sync::Arc, time::Duration};
use tokio::{
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};
use tokio_util::{codec::Framed, sync::CancellationToken};
use tracing::{debug, error, info, instrument, warn};

/// How many clients at once, how long one of them may say nothing, and how long a stop waits
#[derive(Debug, Clone, Copy)]
pub struct Limits {
    /// The most connections served at once; a client over the limit is told so and closed
    pub connections: usize,
    /// How long a connection may say nothing before it is let go
    pub idle: Duration,
    /// How long a stop waits for the connections still in flight
    pub grace: Duration,
}

impl Default for Limits {
    fn default() -> Limits {
        Limits {
            connections: 128,
            idle: Duration::from_secs(300),
            grace: Duration::from_secs(10),
        }
    }
}

/// Accept connections until the token is cancelled, with a task for each one there is room for
///
/// A cancelled token stops the accepting, tells the connections still open, and waits for them
/// until the grace period runs out. Accepting itself failing is the listener going wrong, and is
/// the one error this returns.
pub async fn serve(
    listener: TcpListener,
    service: Arc<Service>,
    limits: Limits,
    shutdown: CancellationToken,
) -> io::Result<()> {
    let connections = Arc::new(Semaphore::new(limits.connections));
    loop {
        let (socket, peer) = tokio::select! {
            accepted = listener.accept() => accepted?,
            _ = shutdown.cancelled() => break,
        };
        let permit = match Arc::clone(&connections).try_acquire_owned() {
            Ok(permit) => permit,
            Err(_) => {
                warn!(%peer, limit = limits.connections, "no room for another connection");
                tokio::spawn(refuse(socket, limits.connections));
                continue;
            }
        };
        let service = Arc::clone(&service);
        let shutdown = shutdown.clone();
        tokio::spawn(async move {
            if let Err(e) = connection(socket, peer, service, limits.idle, shutdown).await {
                error!(%peer, error = %e, "the connection ended badly");
            }
            drop(permit);
        });
    }
    drain(&connections, limits).await;
    Ok(())
}

/// Wait for the connections still in flight to finish, but not for ever
async fn drain(connections: &Semaphore, limits: Limits) {
    let all = u32::try_from(limits.connections).unwrap_or(u32::MAX);
    info!(grace = ?limits.grace, "waiting for the connections still in flight");
    match timeout(limits.grace, connections.acquire_many(all)).await {
        Ok(_) => info!("every connection is finished"),
        Err(_elapsed) => warn!("the grace period ran out, and some connections were cut off"),
    }
}

/// Tell a client there is no room for it, and close
async fn refuse(socket: TcpStream, connections: usize) {
    let mut frames = Framed::new(socket, Codec);
    let answer = Response::Err(format!("too many connections, the limit is {connections}"));
    let _ = frames.send(answer).await;
}

/// Serve one client until it quits, hangs up, says nothing for too long, sends something that
/// isn't frames, or the server is asked to stop
#[instrument(skip_all, fields(%peer))]
pub async fn connection(
    socket: TcpStream,
    peer: SocketAddr,
    service: Arc<Service>,
    idle: Duration,
    shutdown: CancellationToken,
) -> Result<(), CodecError> {
    debug!("connected");
    let mut frames = Framed::new(socket, Codec);
    loop {
        let read = tokio::select! {
            read = timeout(idle, frames.next()) => read,
            _ = shutdown.cancelled() => {
                debug!("told to stop");
                frames.send(Response::Err("the server is shutting down".to_string())).await?;
                break;
            }
        };
        let frame = match read {
            Ok(Some(frame)) => frame,
            Ok(None) => break,
            Err(_elapsed) => {
                info!(?idle, "nothing said for too long");
                frames
                    .send(Response::Err(format!("nothing said for {idle:?}")))
                    .await?;
                break;
            }
        };
        let request = match frame? {
            Ok(request) => request,
            Err(bad) => {
                debug!(%bad, "not a request");
                frames.send(Response::Err(bad.to_string())).await?;
                continue;
            }
        };
        debug!(%request, "request");
        let quit = request == Request::Quit;
        frames.send(service.apply(&request).await).await?;
        if quit {
            break;
        }
    }
    debug!("disconnected");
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
    use tokio_util::sync::CancellationToken;

    /// How long a test waits for a server that ought to have answered by now
    const PATIENCE: Duration = Duration::from_secs(5);

    /// A server on a port the operating system picked, with the limits it is given and the token
    /// that stops it
    async fn server_with(limits: Limits) -> (SocketAddr, CancellationToken) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let shutdown = CancellationToken::new();
        tokio::spawn(serve(
            listener,
            Arc::new(Service::in_memory()),
            limits,
            shutdown.clone(),
        ));
        (addr, shutdown)
    }

    /// A server with the limits the spec sets, which this test is not going to stop
    async fn server() -> SocketAddr {
        server_with(Limits::default()).await.0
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
        let (addr, _) = server_with(Limits {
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
        let (addr, _) = server_with(Limits {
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
        let (addr, _) = server_with(Limits {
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

    #[tokio::test]
    async fn a_client_is_told_when_the_server_goes_down() {
        let (addr, shutdown) = server_with(Limits::default()).await;
        let mut client = client(addr).await;
        assert_eq!(ask(&mut client, "SET a 1").await, "OK");
        shutdown.cancel();
        assert_eq!(hear(&mut client).await, "ERR the server is shutting down");
        gone(&mut client).await;
    }

    #[tokio::test]
    async fn the_server_stops_once_its_clients_are_finished() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let shutdown = CancellationToken::new();
        let serving = tokio::spawn(serve(
            listener,
            Arc::new(Service::in_memory()),
            Limits::default(),
            shutdown.clone(),
        ));
        let mut client = client(addr).await;
        assert_eq!(ask(&mut client, "PING").await, "PONG");
        shutdown.cancel();
        timeout(PATIENCE, serving)
            .await
            .expect("the server was still draining")
            .unwrap()
            .unwrap();
    }

    #[tokio::test]
    async fn the_port_is_given_up_when_the_server_goes_down() {
        let (addr, shutdown) = server_with(Limits::default()).await;
        shutdown.cancel();
        for _ in 0..100 {
            if TcpStream::connect(addr).await.is_err() {
                return;
            }
            sleep(Duration::from_millis(10)).await;
        }
        panic!("the port is still being served");
    }
}
```

- `CancellationToken` comes from `tokio-util`, which this project has depended on since lesson 1 for the codec, and it needs no feature flag. It is a shared flag with a future attached: `cancel` sets it, `cancelled()` is a future that finishes when it is set, any number of holders can clone it, and a clone cancelled anywhere is cancelled everywhere.
- A `watch` channel of booleans would do the same job, and a bare `AtomicBool` would not — the point is not the flag, it is being able to *wait* on it inside a `select!` without polling.
- `Limits` gains `grace`, so the three numbers that decide how this server behaves under pressure are still one `Copy` struct with one `Default`.
- The accept is now one arm of a `tokio::select!`: either a connection arrives or the token is cancelled, whichever happens first. `select!` polls its branches in a random order and drops the futures of the branches that did not win, which is why cancel safety matters here — and `TcpListener::accept` is documented as cancel safe: a dropped accept loses nothing, because the connection it would have returned is still in the kernel's queue for the next one.
- `accepted?` inside the arm is the error path from lesson 2, unchanged: the arm's body is still the body of this function, so `?` returns from `serve`. The other arm's body is `break`, which leaves the loop and falls into the drain.
- The token is cloned per connection, and the clone is what makes the stop reach the clients. Without it, the loop would stop accepting and then wait for connections that have no idea anything has happened.
- `drain` is the second promise, and it is the semaphore from the last lesson used backwards. Every connection task holds a permit for exactly as long as it runs, so a drain that takes *every* permit can only succeed once every connection has finished. `acquire_many(all)` is that one line, and it needs no list of tasks, no join set and no counter.
- `timeout(limits.grace, …)` is the deadline on that wait, and the two arms are the two outcomes an operator wants told apart: every connection finished, or the grace ran out and some were cut off. The second is a `warn!` because it is the case where somebody loses data, and the exit code stays 0 either way — the stop still happened.
- `u32::try_from(limits.connections)` is the one awkward edge. `acquire_many` counts permits in a `u32` while the cap is a `usize`, and the conversion cannot fail here because the cap comes from a `u16` on the command line — `unwrap_or` is there so the types can say that without a panic. A `Limits` built in code can ask for more connections than a semaphore will hold, and that is the caller's problem: `Semaphore::new` is where it would be refused.
- The connection's loop gains the same shape at the other end: a `select!` whose first arm is the read with its idle timeout and whose second is the token. A cancelled token gets the client one last line — `ERR the server is shutting down` — and then the connection ends.
- What the select deliberately does not wrap is `service.apply`. A request that has already been read runs to completion, log sync and all, before the loop comes back round to the select, so the stop can interrupt a connection between requests but never in the middle of one. That is the difference between a drain and a kill, and it is one line of placement.
- Every `println!` and `eprintln!` in this file is now an event. `warn!` for a refusal, with the peer and the limit as fields; `info!` for a connection let go on the idle limit; `error!` for a connection that ended badly; `debug!` for the things there are one of per request.
- `%peer` is Display and `?limits.grace` is Debug: the sigils choose how a field is recorded, and a field with neither must implement `tracing`'s own `Value`. Numbers do, strings do, a `SocketAddr` and a `Duration` do not — hence the sigil.
- `#[instrument(skip_all, fields(%peer))]` puts a span around the whole of `connection`, so every event inside it — including the ones from functions it calls — carries the client's address without the message having to mention it. `skip_all` is there because the other arguments are a socket, an `Arc` and a token, none of which belong in a log line; `fields(%peer)` adds back the one that does.
- A span is also where the cost of tracing lives: entering one is cheap but not free, and `skip_all` keeps it to the one field that is wanted. This is a server with a few hundred connections, not a few hundred thousand, and at that size the honest answer is that it does not matter.
- The three new tests are the stop from the inside: a client in flight is told and then closed, the server returns once its clients are finished, and the port is given up. The last one connects in a bounded loop until the connect fails, which is the same bet-free poll as the slot test — the listener is dropped when `serve` returns, and that is a moment after the token is cancelled.
- What none of them test is the formatting of a log line, and that is deliberate. A test that asserts on a message string is a test that fails when someone improves the wording; the levels and fields are the interface, and the next lesson's integration tests are where the binary's output gets checked at all.

## The binary

```console runnable
$ cat src/main.rs
//! The `kvd` server: read the arguments, start the logging, replay the log, bind the address,
//! serve until a signal says to stop.

use clap::Parser;
use kvd::{
    server::{self, Limits},
    service::Service,
};
use std::{
    io::IsTerminal, net::SocketAddr, path::PathBuf, process::ExitCode, sync::Arc, time::Duration,
};
use tokio::{net::TcpListener, signal};
use tokio_util::sync::CancellationToken;
use tracing::{error, info};
use tracing_subscriber::EnvFilter;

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

    /// How long a stop waits for the connections still in flight, in seconds
    #[arg(long, value_name = "SECONDS", default_value_t = 10, value_parser = clap::value_parser!(u64).range(1..))]
    shutdown_grace: u64,
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .with_ansi(std::io::stdout().is_terminal())
        .init();
    let limits = Limits {
        connections: usize::from(args.max_connections),
        idle: Duration::from_secs(args.idle_timeout),
        grace: Duration::from_secs(args.shutdown_grace),
    };
    let (service, replay) = match Service::open(&args.log).await {
        Ok(opened) => opened,
        Err(e) => {
            error!(log = %args.log.display(), error = %e, "the log could not be opened");
            return ExitCode::from(2);
        }
    };
    info!(
        applied = replay.applied,
        skipped = replay.skipped,
        log = %args.log.display(),
        "replayed the log"
    );
    let listener = match TcpListener::bind(args.addr).await {
        Ok(listener) => listener,
        Err(e) => {
            error!(addr = %args.addr, error = %e, "the address could not be bound");
            return ExitCode::from(2);
        }
    };
    let addr = listener.local_addr().unwrap_or(args.addr);
    let shutdown = CancellationToken::new();
    tokio::spawn(on_signal(shutdown.clone()));
    info!(
        %addr,
        version = env!("CARGO_PKG_VERSION"),
        connections = limits.connections,
        idle = ?limits.idle,
        "listening"
    );
    if let Err(e) = server::serve(listener, Arc::new(service), limits, shutdown).await {
        error!(error = %e, "the listener failed");
        return ExitCode::from(1);
    }
    info!("stopped");
    ExitCode::SUCCESS
}

/// Cancel the token on the first interrupt or terminate signal, whichever comes
async fn on_signal(shutdown: CancellationToken) {
    let name = tokio::select! {
        _ = signal::ctrl_c() => "interrupt",
        _ = terminate() => "terminate",
    };
    info!(signal = name, "shutting down");
    shutdown.cancel();
}

/// The terminate signal, or a future that never finishes if its handler cannot be installed
async fn terminate() {
    match signal::unix::signal(signal::unix::SignalKind::terminate()) {
        Ok(mut term) => {
            term.recv().await;
        }
        Err(e) => {
            error!(error = %e, "the terminate handler could not be installed");
            std::future::pending::<()>().await;
        }
    }
}
$ cargo build -q --offline && echo built
built
$ ./target/debug/kvd --help
A key-value server with a line protocol

Usage: kvd [OPTIONS]

Options:
      --addr <ADDR>               The address to listen on [default: 127.0.0.1:8080]
      --log <PATH>                The log of changes to replay on start and append to [default: kvd.log]
      --max-connections <N>       The most clients served at once [default: 128]
      --idle-timeout <SECONDS>    How long a connection may say nothing, in seconds [default: 300]
      --shutdown-grace <SECONDS>  How long a stop waits for the connections still in flight, in seconds [default: 10]
  -h, --help                      Print help
  -V, --version                   Print version
```

- `tracing_subscriber::fmt()` is the whole of the output side: a formatter, a filter, and `init` which installs it as the one global subscriber for the process. Everything before that line is unlogged, which is why it is the second line of `main` — after the arguments, because a `--help` should not have to install a subscriber first.
- `EnvFilter::try_from_default_env()` reads `RUST_LOG`, and the `unwrap_or_else` is the default when it is not set or is nonsense: `info`. That is the level an operator gets with no configuration at all, and it is why the lifecycle events are `info!` and the per-request ones are `debug!`.
- `RUST_LOG` is a list of directives, and a directive can name a target: `kvd=debug` is this crate, `kvd::server=debug` is one module of it, and a bare `debug` is everything in the process, dependencies included — which on a tokio server is a great deal of output.
- `with_ansi(std::io::stdout().is_terminal())` is three words of courtesy: colour for a person watching a terminal, no escape codes in a file or a pipe. `IsTerminal` is in `std::io` and has been since Rust 1.70, so this needs no crate.
- The signal watcher is a spawned task holding a clone of the token, and `on_signal` is a `select!` over two futures: `signal::ctrl_c`, which is `SIGINT`, and `terminate`, which is `SIGTERM`. Whichever arrives first names itself, is logged, and cancels the token. Nothing else in the program knows that signals exist.
- `SIGTERM` is the one that matters in production — it is what a process manager, a container runtime and a Kubernetes pod eviction all send — and `ctrl_c` is the one that matters while developing. Handling only the second is the usual mistake, and it means a deployment that cuts every connection.
- `terminate` is a small function because installing that handler can fail, and the honest thing to do with a handler that could not be installed is to log it and never finish: `std::future::pending::<()>().await` is a future that is never ready, which leaves the other arm of the `select!` to do its job. The alternative — returning — would cancel the token instantly and shut the server down at start.
- `signal::unix` is Unix-only, so this binary is now a Unix binary. The portable half is `ctrl_c`, which works on Windows too; a server that had to run on both would put the `terminate` arm behind a `#[cfg(unix)]`.
- The exit codes are unchanged and now mean something next to the log: 2 for a log or an address that could not be opened, 1 for a listener that failed, 0 for a stop that was asked for.
- `--shutdown-grace SECONDS` is the deadline, with the same clap range as the other two, so a grace of zero is refused at the command line rather than becoming a drain that gives up before it starts.

## A server that is asked to stop

```console runnable
$ ./target/debug/kvd > /var/tmp/kvd5.log 2>&1 &
$ cat /var/tmp/kvd5.log
2026-10-16T14:54:57.660954Z  INFO kvd: replayed the log applied=0 skipped=0 log=kvd.log
2026-10-16T14:54:57.661034Z  INFO kvd: listening addr=127.0.0.1:8080 version="0.1.0" connections=128 idle=300s
$ (printf 'SET greeting hello world\n'; sleep 10) | nc 127.0.0.1 8080 > /var/tmp/c1.out &
$ cat /var/tmp/c1.out
OK
$ kill -INT $kvd
$ wait $kvd; echo "kvd exited $?"
kvd exited 0
$ cat /var/tmp/c1.out
OK
ERR the server is shutting down
$ cat /var/tmp/kvd5.log
2026-10-16T14:54:57.660954Z  INFO kvd: replayed the log applied=0 skipped=0 log=kvd.log
2026-10-16T14:54:57.661034Z  INFO kvd: listening addr=127.0.0.1:8080 version="0.1.0" connections=128 idle=300s
2026-10-16T14:54:57.805683Z  INFO kvd: shutting down signal="interrupt"
2026-10-16T14:54:57.805722Z  INFO kvd::server: waiting for the connections still in flight grace=10s
2026-10-16T14:54:57.805812Z  INFO kvd::server: every connection is finished
2026-10-16T14:54:57.805832Z  INFO kvd: stopped
```

- Two lines at `info` on start, and they say everything the three `println!` lines used to, with the numbers as fields rather than prose: the replay's counts and the log it came from, then the address, the version and the two limits.
- The fields are typed in the output: `applied=0` is a number, `log=kvd.log` is a path printed with Display, `version="0.1.0"` is a string, and the quotes are the formatter's way of saying so.
- A client connects, sets a key, and stays. Then `kill -INT` is ctrl-c sent from a script, and the server's own log tells the whole story in four lines: the signal it got, the start of the drain with its grace period, every connection finished, stopped.
- The client's file is the other side of the same four lines: the `OK` it had, and then `ERR the server is shutting down` — which it was told, rather than finding out from a closed socket.
- `kvd exited 0`. Not 130, which is what the shell reports for a process killed by an interrupt it never handled.

## The same server at debug

```console runnable
$ RUST_LOG=kvd=debug ./target/debug/kvd --idle-timeout 2 --max-connections 1 > /var/tmp/kvd6.log 2>&1 &
$ printf 'PING\nSET a 1\nGET a\nNOPE\nQUIT\n' | nc -q 2 127.0.0.1 8080
PONG
OK
VALUE 1
ERR unknown command "NOPE"
BYE
$ sleep 3 | nc -q 1 127.0.0.1 8080
ERR nothing said for 2s
$ kill -TERM $kvd; wait $kvd; echo "kvd exited $?"
kvd exited 0
$ cat /var/tmp/kvd6.log
2026-10-16T14:54:57.809184Z  INFO kvd: replayed the log applied=1 skipped=0 log=kvd.log
2026-10-16T14:54:57.809225Z  INFO kvd: listening addr=127.0.0.1:8080 version="0.1.0" connections=1 idle=2s
2026-10-16T14:54:57.809415Z DEBUG connection{peer=127.0.0.1:35284}: kvd::server: connected
2026-10-16T14:54:57.809431Z DEBUG connection{peer=127.0.0.1:35284}: kvd::server: disconnected
2026-10-16T14:54:57.810340Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: connected
2026-10-16T14:54:57.810354Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: request request=PING
2026-10-16T14:54:57.810373Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: request request=SET a 1
2026-10-16T14:54:57.812023Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: request request=GET a
2026-10-16T14:54:57.812052Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: not a request bad=unknown command "NOPE"
2026-10-16T14:54:57.812068Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: request request=QUIT
2026-10-16T14:54:57.812079Z DEBUG connection{peer=127.0.0.1:35300}: kvd::server: disconnected
2026-10-16T14:54:59.818740Z DEBUG connection{peer=127.0.0.1:35310}: kvd::server: connected
2026-10-16T14:55:01.822293Z  INFO connection{peer=127.0.0.1:35310}: kvd::server: nothing said for too long idle=2s
2026-10-16T14:55:01.822509Z DEBUG connection{peer=127.0.0.1:35310}: kvd::server: disconnected
2026-10-16T14:55:03.833370Z  INFO kvd: shutting down signal="terminate"
2026-10-16T14:55:03.833506Z  INFO kvd::server: waiting for the connections still in flight grace=10s
2026-10-16T14:55:03.833557Z  INFO kvd::server: every connection is finished
2026-10-16T14:55:03.833622Z  INFO kvd: stopped
```

- Same binary, `RUST_LOG=kvd=debug`, and now every connection and every request has a line. The spans are the part worth looking at: `connection{peer=127.0.0.1:35300}` sits between the level and the target on every line that happened inside that connection, and it was never mentioned by any of those messages.
- The first connection in the log says `connected` and then `disconnected` with nothing in between, and it is not a client: it is the shell's own readiness probe, which opens a connection to see whether the port is up and closes it again. A server with debug logging shows you your own tooling.
- `request=PING`, `request=SET a 1`, `request=GET a`: the field is the parsed `Request` printed through the `Display` from lesson 1, which means the log of a request is the same text the client sent and the same text the write-ahead log keeps. One format, three uses.
- The line that is not a request is `debug` and names the error with the same `Display` the client was sent, so the server's log and the client's `ERR` agree without the message being written twice.
- The idle limit is `info`, not `debug`, which is why that line would have appeared with no `RUST_LOG` at all: a limit being hit is something an operator wants to see by default.
- `kill -TERM` this time, and the only difference in the log is the name of the signal. Same drain, same `every connection is finished`, same exit 0.

## The tests

```console runnable
$ cargo test --offline 2>&1 | grep -E 'Running|Doc-tests|^running|^test result|^all doctests'
     Running unittests src/lib.rs (target/debug/deps/kvd-cd912dd1b3ae4552)
running 41 tests
test result: ok. 41 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.24s
     Running unittests src/main.rs (target/debug/deps/kvd-deb53eb9169e3c95)
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
   Doc-tests kvd
running 1 test
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.24s; merged doctests compilation took 0.23s
$ cargo test --offline --lib server:: 2>&1 | grep -E '^test server'
test server::tests::a_client_is_told_when_the_server_goes_down ... ok
test server::tests::a_client_over_the_cap_is_told_so ... ok
test server::tests::a_line_that_isnt_a_frame_ends_the_connection ... ok
test server::tests::a_session_over_a_socket ... ok
test server::tests::quit_is_answered_and_then_the_connection_is_over ... ok
test server::tests::the_port_is_given_up_when_the_server_goes_down ... ok
test server::tests::the_server_stops_once_its_clients_are_finished ... ok
test server::tests::the_slot_comes_back_when_a_client_leaves ... ok
test server::tests::two_clients_share_one_store ... ok
test server::tests::a_connection_that_says_nothing_is_let_go ... ok
```

- 41 unit tests and the doc test: ten of them are the server's, and three of those three are new. The suite still takes a quarter of a second, still binds port 0, and still has no process in it — the binary's own behaviour, signals included, is what the next lesson's integration tests are for.
- The ten server tests run in one process with a subscriber that was never installed, which is exactly what `tracing` does when nothing is listening: the macros expand to a level check against a global that says nothing is interested, and the events go nowhere. A library that logs does not need the tests to care.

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
  115 src/main.rs
  262 src/proto.rs
  358 src/server.rs
  144 src/service.rs
  106 src/store.rs
   13 Cargo.toml
 1390 total
```

- Clippy with warnings as errors over every target, rustfmt agreeing, and 1390 lines of which `src/server.rs` is 358 and `src/main.rs` 115.
- What is left is the client. Everything this capstone has built is driven by `nc` and by tests that call the library; the next lesson adds a second binary that speaks the protocol properly, and the integration tests that start the real server on a port the operating system picks and drive it end to end.
## Check yourself

```quiz
id: the-dropped-accept
question: "When the token wins the accept `select!`, the `listener.accept()` future is dropped mid-flight. Why does that lose no client?"
options:
  - text: "The connection it would have returned is still in the kernel's accept queue, so nothing was taken out of the listener and thrown away — which is what makes `accept` cancel safe"
    correct: true
  - text: "`select!` always polls the accept branch first, so a connection that had arrived is returned before the token is looked at"
    why: "The poll order is random by default. A server that depended on the order would be depending on an implementation detail that the macro explicitly does not promise."
  - text: "The dropped future finishes in the background and the connection is handled by the runtime"
    why: "A dropped future does nothing more at all. Cancel safety is about what was left behind, not about work continuing."
explain: "In this server the loop is leaving anyway, so the queued connection is refused by the operating system when the listener drops. The cancel safety matters because the same pattern is how you add anything else to an accept loop."
```

```quiz
id: the-drain
question: "`drain` waits for `connections.acquire_many(all)`. What has to be true for that to return?"
options:
  - text: "Every permit is back in the semaphore, and a permit only comes back when its connection's task has finished — so every connection is done"
    correct: true
  - text: "Every connection has been told the server is shutting down"
    why: "Being told is the first thing that happens, and it is not the same as being finished. A client in the middle of a request is told after its answer goes out."
  - text: "The accept loop has stopped, which releases the permits it was holding"
    why: "The loop holds no permits; it hands each one to the task it spawns. Stopping the loop is the other promise, not this one."
explain: "The semaphore was built as a limit and is being used as a counter of live work. Taking all of it is a join over tasks nobody kept a handle to."
```

```quiz
id: outside-the-select
question: "The connection's `select!` covers the read, and `service.apply` sits after it. What would change if the apply were inside a branch instead?"
options:
  - text: "A request already read could be cancelled mid-write to the log, so a client would get no answer for something that may or may not have been applied"
    correct: true
  - text: "Nothing, because `apply` holds a lock and a lock cannot be cancelled"
    why: "Holding the mutex makes the cancellation worse, not impossible: dropping the future drops the guard wherever it happened to be."
  - text: "The drain would be faster, because connections would stop at the first chance rather than at the next read"
    why: "Faster, and that is the trade being refused. The grace period exists so the stop does not need to be instant."
explain: "A graceful stop interrupts a connection between requests. Where the cancellation point sits is the whole of that promise, and it is one line of placement."
```

```quiz
id: the-missing-handler
question: "`terminate` awaits `std::future::pending()` when the signal handler cannot be installed. Why not return instead?"
options:
  - text: "Returning would finish that branch of the `select!` at once, which would cancel the token and shut the server down the moment it started"
    correct: true
  - text: "Returning would be a compile error, because the `select!` branches must have the same type"
    why: "Both branches return the unit type either way. The problem is when, not what."
  - text: "The `pending` future retries the handler installation in the background"
    why: "It does nothing for ever. That is its entire job, and it is enough here."
explain: "A branch that is never ready is how you disable one side of a `select!` at run time. The alternative shapes — an `Option` of a future, or a second `cfg` — are more code for the same effect."
```

```quiz
id: the-span
question: "`#[instrument(skip_all, fields(%peer))]` puts the client's address on every line from inside `connection`. What does that buy over writing the address into each message?"
options:
  - text: "The events from functions `connection` calls carry it too, without those functions knowing a client exists — and a tool reading the output can group by the field rather than parsing the text"
    correct: true
  - text: "It is cheaper, because the address is formatted once per span rather than once per event"
    why: "True, and the smaller half. The field surviving into code that never heard of a peer is the part that changes how you write the rest of the server."
  - text: "It makes the events ordered, so a connection's lines are printed together"
    why: "Interleaving is unchanged — two busy connections still take turns. The span is what lets you tell which line belongs to which."
explain: "`skip_all` is the other half: the default would record every argument, and a socket and an `Arc` are neither printable nor anybody's business."
```

```quiz
id: the-levels
question: "The idle line is `info!` while the per-request lines are `debug!`. Why is that a decision rather than a detail?"
options:
  - text: "The default filter is `info`, so the levels decide what an operator sees with no configuration — and a limit being hit is news, while a request is not"
    correct: true
  - text: "`debug!` is removed from release builds, so anything that must appear in production has to be `info!` or above"
    why: "That is C. In Rust the macro is compiled in and checked against the filter at run time, which is why `RUST_LOG` can turn it on without a rebuild."
  - text: "`info!` is written to standard error and `debug!` to standard output, so only one of them is kept by a log collector"
    why: "The subscriber installed here sends every level to the same writer. The level is a filter, not a destination."
explain: "Choosing levels is choosing what the default run says. Get it wrong in one direction and nobody can see anything; wrong in the other and a busy server buries its own news."
```
## Your turn

```task
id: the-shutdown
title: Stop accepting, and wait for the clients in hand
goal: |
  `~/lab/kvd` has the token, the tracing, the connection's own stop, `drain` written out, and all forty-one tests — but `serve` accepts the way the last lesson left it: nothing stops the loop, and nothing waits for the clients. So the project builds, thirty-nine tests pass, and the two about stopping do not. Make them pass, without changing the tests.

  - The accept waits for a connection or for the token, whichever comes first, and a cancelled token leaves the loop.
  - A connection that did arrive is served exactly as before, limit and all.
  - Once the loop has gone, the drain is what waits for the connections still in flight, and then `serve` returns with no error.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no function left uncalled.
hints:
  - "`tokio::select!` takes two arms here: one awaiting `listener.accept()`, one awaiting `shutdown.cancelled()`."
  - "The accept arm's value is a `Result`, and `accepted?` inside the arm still returns from `serve` — the arm's body is this function's body."
  - "An arm does not have to produce a value. `break` is an expression, and that is the whole of the token's arm."
  - "`drain(&connections, limits).await;` goes after the loop, before the `Ok(())`. It is already written; clippy will tell you while it is still uncalled."
  - "Reaching for `is_cancelled` before the accept is the one shape that cannot work: the loop would be asleep in `accept` when the token changed."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_shutdown_todo
checks:
  - name: the tests are as they were, and all forty-one pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn the_server_stops_once_its_clients_are_finished' src/server.rs && grep -q 'fn the_port_is_given_up_when_the_server_goes_down' src/server.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv8.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv8.test)"
      grep -c -E '^test result: ok\. 41 passed' /var/tmp/kv8.test
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: an interrupt tells the client in flight, and the server exits 0
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv8.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv8.err)"; exit 0; }
      rm -f /var/tmp/kv8.out /var/tmp/kv8.client /var/tmp/kv8.log
      : > /var/tmp/kv8.out
      : > /var/tmp/kv8.client
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv8.log > /var/tmp/kv8.out 2>&1 &
      pid=$!
      i=0
      until grep -q listening /var/tmp/kv8.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv8.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening addr=127.0.0.1:\([0-9]*\).*/\1/p' /var/tmp/kv8.out)
      [ -n "$port" ] || { echo "the listening line did not say which port"; cat /var/tmp/kv8.out; kill $pid; exit 0; }
      (printf 'SET a 1\n'; sleep 5) | nc 127.0.0.1 "$port" > /var/tmp/kv8.client &
      client=$!
      i=0
      until grep -q OK /var/tmp/kv8.client; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the client never got its OK"; kill $pid $client 2>/dev/null; exit 0; fi
      done
      kill -INT $pid
      i=0
      until grep -q ERR /var/tmp/kv8.client; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the client in flight was never told"; cat /var/tmp/kv8.out; kill $pid $client 2>/dev/null; exit 0; fi
      done
      cat /var/tmp/kv8.client
      i=0
      until grep -q stopped /var/tmp/kv8.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never stopped"; cat /var/tmp/kv8.out; kill $pid $client 2>/dev/null; exit 0; fi
      done
      kill $client 2>/dev/null
      if wait $pid; then echo "kvd exited 0"; else echo "kvd exited $?"; fi
    expect: |
      OK
      ERR the server is shutting down
      kvd exited 0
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
  accept = "        let (socket, peer) = listener.accept().await?;\n"
  lines = [
      "        let (socket, peer) = tokio::select! {",
      "            accepted = listener.accept() => accepted?,",
      "            _ = shutdown.cancelled() => break,",
      "        };",
      "",
  ]
  t = t.replace(accept, "\n".join(lines), 1)
  end = "    Ok(())\n}\n\n/// Wait for the connections"
  t = t.replace(end, "    drain(&connections, limits).await;\n" + end, 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-signal
title: The first signal that comes
goal: |
  `~/lab/kvd` has the orderly stop, the drain, the tracing and all forty-one tests, `main` already spawns `on_signal` with a clone of the token, and `terminate` is already written — but the body of `on_signal` is a `todo!`, so a signal still kills the server where it stands. Write it, and change nothing else.

  - The first of an interrupt or a terminate, whichever comes, is what starts the stop: not both, and not one after the other.
  - The line it logs names which of the two it was, in those words.
  - Cancelling the token is all it does: nothing else in the program learns that signals exist.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no argument left unused.
hints:
  - "`tokio::select!` is how two futures race, and the arm that wins is the value of the whole macro — so the name can come straight out of it."
  - "The two futures are `signal::ctrl_c()` and `terminate()`. Both are written already; neither needs a handler installed by hand."
  - "Awaiting them one after the other is not racing them: the second `await` is never reached until the first signal has arrived."
  - "`info!(signal = name, \"shutting down\");` is the line the lesson logged, and then `shutdown.cancel();`."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_signal_todo
checks:
  - name: the library is untouched, and all forty-one tests pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo test --offline > /var/tmp/kv9.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv9.test)"
      grep -c -E '^test result: ok\. 41 passed' /var/tmp/kv9.test
    expect: |
      tests pass
      1
    timeout: 300
  - name: an interrupt stops it, and the line says which signal
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv9.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv9.err)"; exit 0; }
      rm -f /var/tmp/kv9a.out /var/tmp/kv9a.log
      : > /var/tmp/kv9a.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv9a.log > /var/tmp/kv9a.out 2>&1 &
      pid=$!
      i=0
      until grep -q listening /var/tmp/kv9a.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv9a.out; kill $pid; exit 0; fi
      done
      kill -INT $pid
      i=0
      until grep -q stopped /var/tmp/kv9a.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "an interrupt did not stop it"; cat /var/tmp/kv9a.out; kill $pid; exit 0; fi
      done
      grep -q -i interrupt /var/tmp/kv9a.out && echo "the interrupt was named" || echo "the signal was not named: $(grep -m 1 -i 'shutting down' /var/tmp/kv9a.out)"
      if wait $pid; then echo "kvd exited 0"; else echo "kvd exited $?"; fi
    expect: |
      the interrupt was named
      kvd exited 0
    timeout: 300
  - name: a terminate stops it too, and the line says so
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv9.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv9.err)"; exit 0; }
      rm -f /var/tmp/kv9b.out /var/tmp/kv9b.log
      : > /var/tmp/kv9b.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv9b.log > /var/tmp/kv9b.out 2>&1 &
      pid=$!
      i=0
      until grep -q listening /var/tmp/kv9b.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv9b.out; kill $pid; exit 0; fi
      done
      kill -TERM $pid
      i=0
      until grep -q stopped /var/tmp/kv9b.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "a terminate did not stop it"; cat /var/tmp/kv9b.out; exit 0; fi
      done
      grep -q -i terminate /var/tmp/kv9b.out && echo "the terminate was named" || echo "the signal was not named: $(grep -m 1 -i 'shutting down' /var/tmp/kv9b.out)"
      if wait $pid; then echo "kvd exited 0"; else echo "kvd exited $?"; fi
    expect: |
      the terminate was named
      kvd exited 0
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv9.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv9.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/main.rs"
  t = open(p).read()
  todo = t[t.index("    todo!(") : t.index("\n}\n\n/// The terminate signal")]
  lines = [
      "    let name = tokio::select! {",
      '        _ = signal::ctrl_c() => "interrupt",',
      '        _ = terminate() => "terminate",',
      "    };",
      '    info!(signal = name, "shutting down");',
      "    shutdown.cancel();",
  ]
  t = t.replace(todo, "\n".join(lines), 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
