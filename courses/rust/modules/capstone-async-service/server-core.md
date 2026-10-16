---
id: server-core
title: "The server core"
summary: "The protocol from the last lesson meets a socket. A store behind a `std::sync::Mutex`, an accept loop that spawns a task for each connection, a `Framed` stream that turns the codec into requests and the responses back into bytes, and a thin `main` with `--addr` and an exit code. By the end a real `kvd` is listening on 127.0.0.1:8080, netcat is having a session with it, two clients are sharing one store, and the four `#[tokio::test]` cases talk to a server on a port the operating system picked."
minutes: 60
objectives:
  - "Hold shared state behind a `std::sync::Mutex` in an async program, and know when that is the wrong lock"
  - "Write an accept loop that gives each connection its own task and survives a connection that fails"
  - "Turn a socket into a stream of requests and a sink of responses with `Framed`"
  - "Answer a bad line and keep the connection, and close it on a stream that can't be framed"
  - "Test a server over a real socket on a port the operating system picked"
sources:
  - title: "Tokio: Spawning"
    url: https://tokio.rs/tokio/tutorial/spawning
  - title: "Tokio: Shared state"
    url: https://tokio.rs/tokio/tutorial/shared-state
  - title: "tokio::net::TcpListener"
    url: https://docs.rs/tokio/latest/tokio/net/struct.TcpListener.html
  - title: "tokio_util::codec::Framed"
    url: https://docs.rs/tokio-util/latest/tokio_util/codec/struct.Framed.html
  - title: "futures::stream::StreamExt"
    url: https://docs.rs/futures/latest/futures/stream/trait.StreamExt.html
  - title: "futures::sink::SinkExt"
    url: https://docs.rs/futures/latest/futures/sink/trait.SinkExt.html
  - title: "std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
  - title: "Attribute macro tokio::main"
    url: https://docs.rs/tokio/latest/tokio/attr.main.html
---
## What this lesson adds

The last lesson settled the protocol with no socket in the project: three enums, a `parse`, a `Codec` whose `Decoder` finds a line and whose `Encoder` writes one, and fifteen tests that run in a hundredth of a second.

This lesson gives it a machine to run on. Three files change and two appear:

- `src/store.rs` is the state: a `HashMap<String, String>` behind a lock, and one method that turns a `Request` into the `Response` the spec's table says.
- `src/server.rs` is the I/O: an accept loop that gives every connection a task of its own, and a per-connection loop that reads frames and writes answers.
- `src/main.rs` grows arguments, a runtime and an exit code; `src/lib.rs` gains the two modules; `Cargo.toml` gains three dependencies.

What it does not add: the log, the connection cap, the idle timeout, the signal handling and the tracing. The server written here loses everything when it stops and will serve as many connections as the operating system hands it. The three lessons after this one are each one of those, and the point of doing them separately is that this one stays small enough to read.

## The dependencies

```console runnable
$ cargo add tokio -F rt-multi-thread,macros,net,io-util
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + bytes
             + io-util
             + libc
             + macros
             + net
             + rt
             + rt-multi-thread
             + socket2
             + tokio-macros
             - fs
             - full
             - io-std
             - io-uring
             - mio
             - parking_lot
             - process
             - schedule-latency
             - signal
             - signal-hook-registry
             - sync
             - taskdump
             - test-util
             - time
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 17 packages to highest Rust 1.99.0 compatible versions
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
     Locking 9 packages to highest Rust 1.99.0 compatible versions
      Adding futures v0.3.34
      Adding futures-channel v0.3.34
      Adding futures-executor v0.3.34
      Adding futures-io v0.3.34
      Adding futures-macro v0.3.34
      Adding futures-task v0.3.34
      Adding futures-util v0.3.34
      Adding memchr v2.8.3
      Adding slab v0.4.12
$ cargo add clap -F derive
    Updating crates.io index
      Adding clap v4.6.7 to dependencies
             Features:
             + color
             + derive
             + error-context
             + help
             + std
             + suggestions
             + usage
             - cargo
             - debug
             - deprecated
             - env
             - string
             - unicode
             - unstable-derive-ui-tests
             - unstable-doc
             - unstable-ext
             - unstable-markdown
             - unstable-styles
             - unstable-v5
             - wrap_help
    Updating crates.io index
     Locking 15 packages to highest Rust 1.99.0 compatible versions
      Adding anstream v1.0.0
      Adding anstyle v1.0.14
      Adding anstyle-parse v1.0.0
      Adding anstyle-query v1.1.5
      Adding anstyle-wincon v3.0.11
      Adding clap v4.6.7
      Adding clap_builder v4.6.7
      Adding clap_derive v4.6.7
      Adding clap_lex v1.1.1
      Adding colorchoice v1.0.5
      Adding heck v0.5.0
      Adding is_terminal_polyfill v1.70.2
      Adding once_cell_polyfill v1.70.2
      Adding strsim v0.11.1
      Adding utf8parse v0.2.2
$ cat Cargo.toml
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
clap = { version = "4.6.7", features = ["derive"] }
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "macros", "net", "io-util"] }
tokio-util = { version = "0.7.20", features = ["codec"] }
```

- `tokio` is the runtime: the executor that polls tasks, and the I/O types that wake them. `-F` is `--features`, and the four asked for are the ones this lesson uses.
- `rt-multi-thread` is the scheduler with a thread per core and work stealing between them, which is what `#[tokio::main]` starts by default. `macros` is `#[tokio::main]` and `#[tokio::test]` themselves — the attribute macros live behind a feature because a program that builds its runtime by hand has no use for them. `net` is `TcpListener` and `TcpStream`. `io-util` is the async read and write extension traits, which `Framed` needs to drive the socket.
- `rt`, `bytes`, `libc`, `socket2` and `tokio-macros` came on as well: a feature turns on the features it needs, and `rt-multi-thread` cannot work without `rt`. The list of what stayed off is worth reading, because three of them are later lessons: `fs` and `signal` in the shutdown lesson, `time` in the timeout lesson, and `full` is the feature that would have saved the argument by turning on everything, at the cost of compiling parts of tokio this service never calls.
- `futures` is the crate the extension traits come from. `tokio` gives the socket, `tokio-util` wraps it in a `Stream` and a `Sink`, and `StreamExt::next` and `SinkExt::send` are the methods that make those usable: nine more packages, all of them small, and 0.3.34 is the version the ecosystem agrees on.
- `clap` with `derive`, exactly as [[capstone-cli]] used it: the argument parser, from a struct with attributes. Fifteen packages, most of them the `anstyle` family that colours the help.
- The manifest is five dependencies and eleven lines. `bytes` and `tokio-util` were lesson 1's and they haven't moved.

## The store

```console runnable
$ cat src/store.rs
//! The store: the keys, their values, and the one lock every connection shares.

use crate::proto::{Request, Response};
use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
};

/// Every key the server holds, behind one lock
#[derive(Debug, Default)]
pub struct Store {
    keys: Mutex<HashMap<String, String>>,
}

impl Store {
    /// A store with nothing in it
    pub fn new() -> Store {
        Store::default()
    }

    /// The keys, locked. A panic while the lock was held poisons it, and the map is still good: a
    /// connection that panicked must not take the service down with it.
    fn keys(&self) -> MutexGuard<'_, HashMap<String, String>> {
        self.keys
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The answer to a request: the spec's table, one arm each
    pub fn apply(&self, request: &Request) -> Response {
        match request {
            Request::Ping => Response::Pong,
            Request::Get(key) => match self.keys().get(key) {
                Some(value) => Response::Value(value.clone()),
                None => Response::Nil,
            },
            Request::Set(key, value) => {
                self.keys().insert(key.clone(), value.clone());
                Response::Ok
            }
            Request::Del(key) => match self.keys().remove(key) {
                Some(_) => Response::Ok,
                None => Response::Nil,
            },
            Request::Count => Response::Count(self.keys().len()),
            Request::Quit => Response::Bye,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::Store;
    use crate::proto::{Request, Response};

    fn set(store: &Store, key: &str, value: &str) -> Response {
        store.apply(&Request::Set(key.to_string(), value.to_string()))
    }

    #[test]
    fn a_key_that_was_set_is_there() {
        let store = Store::new();
        assert_eq!(set(&store, "greeting", "hello world"), Response::Ok);
        assert_eq!(
            store.apply(&Request::Get("greeting".to_string())),
            Response::Value("hello world".to_string())
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
    }

    #[test]
    fn a_key_that_was_never_set_is_nil() {
        let store = Store::new();
        assert_eq!(store.apply(&Request::Get("a".to_string())), Response::Nil);
        assert_eq!(store.apply(&Request::Del("a".to_string())), Response::Nil);
        assert_eq!(store.apply(&Request::Count), Response::Count(0));
    }

    #[test]
    fn setting_a_key_twice_keeps_the_last_value() {
        let store = Store::new();
        set(&store, "a", "1");
        set(&store, "a", "2");
        assert_eq!(
            store.apply(&Request::Get("a".to_string())),
            Response::Value("2".to_string())
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
    }

    #[test]
    fn a_key_that_was_deleted_is_gone_once() {
        let store = Store::new();
        set(&store, "a", "1");
        assert_eq!(store.apply(&Request::Del("a".to_string())), Response::Ok);
        assert_eq!(store.apply(&Request::Del("a".to_string())), Response::Nil);
        assert_eq!(store.apply(&Request::Count), Response::Count(0));
    }

    #[test]
    fn the_commands_that_arent_the_stores_business() {
        let store = Store::new();
        assert_eq!(store.apply(&Request::Ping), Response::Pong);
        assert_eq!(store.apply(&Request::Quit), Response::Bye);
    }
}
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: the protocol, the store and the server, with `src/main.rs`
//! left to read the arguments and start it. The lessons after this one add the log, the limits
//! and the shutdown.
#![warn(missing_docs)]

pub mod codec;
pub mod proto;
pub mod store;
$ cargo test -q --offline --lib store:: 2>&1 | tail -n 10

running 5 tests
.....
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 15 filtered out; finished in 0.00s
```

- `Store` holds one field, and the type of that field is the whole design: `Mutex<HashMap<String, String>>`, not a `Mutex` around each value and not a lock-free map. One lock over the whole table, taken for the length of one command, which for a `GET` is a hash lookup and a clone.
- It is `std::sync::Mutex` and not `tokio::sync::Mutex`, in an async program, on purpose. A tokio mutex is for a lock held across an `await`: it yields the task instead of blocking the thread. Nothing here holds the lock across an `await` — `apply` is not even an `async fn` — so the std lock is the right one, and it is faster and simpler. [[tokio]] made this argument in the abstract; this is what it looks like when the design obeys it. The rule to remember: if you find yourself wanting to `await` with the guard alive, that is the moment for the async lock, and until then it is the wrong tool.
- `#[derive(Debug, Default)]` and a `new` that is `Store::default()`: clippy asks for a `Default` where there is a `new` with no arguments, and the derive writes an empty map for the field.
- `keys` is the only place the lock is taken, and `MutexGuard<'_, HashMap<String, String>>` is what it returns — the guard, with the lifetime tying it to the `&self` it came from, so the caller holds the lock for exactly as long as it holds the guard. The methods below call `self.keys()` inline inside a `match`, and the guard dies at the end of the statement.
- `lock()` returns a `Result` because of poisoning: a thread that panicked while holding the lock leaves it poisoned, and every later `lock()` returns the error. `unwrap_or_else(|poisoned| poisoned.into_inner())` takes the map out of that error and carries on. That is a decision, not a shortcut: this map has no invariant spanning two keys, so a panic in the middle of a command cannot leave it half-updated in a way that matters, and a service that refused every request after one connection panicked would be a denial of service with extra steps. [[concurrency]] has the other side, where the data really can be left inconsistent and `unwrap` is the honest choice.
- `apply` takes `&self` and `&Request` and gives a `Response`, and that signature is the reason the store is testable. No socket, no runtime, no `async`: a hash map and a function. The server calls it; so do five tests.
- The arms are the spec's table read downwards. `Ping` answers `Pong` without touching the map. `Get` clones the value, because the response owns its string and the map keeps its own. `Set` inserts and answers `Ok`, the insert returning the old value which nothing wants. `Del` answers `Ok` when `remove` gave something back and `Nil` when it didn't, which is how the spec tells a key that was there from one that never was. `Count` is `len`. `Quit` answers `Bye` and leaves the connection's end of it to the server.
- `Request::Quit` in the store at all is a judgement call: the store has no business closing sockets, but `apply` is a `match` on a closed enum, and leaving a variant out would mean either a catch-all arm or a second type. Answering it and letting the server act on it keeps one exhaustive match — [[enums-and-patterns]] on why that is worth protecting.
- The tests are the sentences a store has to be right about: a key that was set is there and counted, a key that was never set is `NIL` both for `GET` and for `DEL` with a count of zero, setting twice keeps the second value and still counts one, deleting answers `OK` once and `NIL` after that, and the two commands that aren't the store's business still get their answer. The `set` helper exists because `Request::Set(key.to_string(), value.to_string())` three times in a row is noise.
- `pub mod store;` in `src/lib.rs` is what makes the file part of the crate, and `cargo test --lib store::` runs the five. Twenty filtered out: the fifteen from lesson 1 and the four the server will add, all compiled and skipped by the filter.

## The server

```console runnable
$ cat src/server.rs
//! The server: a listener, a task for each connection, and the frames in between.

use crate::{
    codec::{Codec, CodecError},
    proto::{Request, Response},
    store::Store,
};
use futures::{SinkExt, StreamExt};
use std::{io, sync::Arc};
use tokio::net::{TcpListener, TcpStream};
use tokio_util::codec::Framed;

/// Accept connections for as long as the listener lives, with a task for each one
///
/// It ends only if accepting fails, which is the listener itself going wrong. A connection that
/// fails is that connection's business: it is reported and the next client is served.
pub async fn serve(listener: TcpListener, store: Arc<Store>) -> io::Result<()> {
    loop {
        let (socket, peer) = listener.accept().await?;
        let store = Arc::clone(&store);
        tokio::spawn(async move {
            if let Err(e) = connection(socket, store).await {
                eprintln!("kvd: {peer}: {e}");
            }
        });
    }
}

/// Serve one client until it quits, hangs up, or sends something that isn't frames
pub async fn connection(socket: TcpStream, store: Arc<Store>) -> Result<(), CodecError> {
    let mut frames = Framed::new(socket, Codec);
    while let Some(frame) = frames.next().await {
        let request = match frame? {
            Ok(request) => request,
            Err(bad) => {
                frames.send(Response::Err(bad.to_string())).await?;
                continue;
            }
        };
        let quit = request == Request::Quit;
        frames.send(store.apply(&request)).await?;
        if quit {
            break;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::serve;
    use crate::store::Store;
    use std::{net::SocketAddr, sync::Arc};
    use tokio::{
        io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
        net::{TcpListener, TcpStream},
    };

    /// A server on a port the operating system picked, and the address it is on
    async fn server() -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(serve(listener, Arc::new(Store::new())));
        addr
    }

    /// A connection that reads its answers a line at a time
    async fn client(addr: SocketAddr) -> BufReader<TcpStream> {
        BufReader::new(TcpStream::connect(addr).await.unwrap())
    }

    /// Send one line, read the one line back
    async fn ask(client: &mut BufReader<TcpStream>, line: &str) -> String {
        client
            .write_all(format!("{line}\n").as_bytes())
            .await
            .unwrap();
        let mut answer = String::new();
        client.read_line(&mut answer).await.unwrap();
        answer.trim_end().to_string()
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
        let mut after = String::new();
        assert_eq!(client.read_line(&mut after).await.unwrap(), 0);
    }

    #[tokio::test]
    async fn a_line_that_isnt_a_frame_ends_the_connection() {
        let mut client = client(server().await).await;
        client.write_all(&vec![b'k'; 5000]).await.unwrap();
        let mut after = String::new();
        assert_eq!(client.read_line(&mut after).await.unwrap(), 0);
    }
}
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: the protocol, the store and the server, with `src/main.rs`
//! left to read the arguments and start it. The lessons after this one add the log, the limits
//! and the shutdown.
#![warn(missing_docs)]

pub mod codec;
pub mod proto;
pub mod server;
pub mod store;
$ cargo test -q --offline --lib server:: 2>&1 | tail -n 12

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 20 filtered out; finished in 0.00s
```

- Two functions, and the split between them is the lesson. `serve` owns the listener and does nothing with bytes; `connection` owns one socket and knows nothing about accepting.
- `serve` loops forever on `listener.accept().await`, which gives a `TcpStream` and the peer's address. The `?` on it is the only way out of the loop: a failed `accept` is the listener itself going wrong — the file descriptor is gone, the process is out of them — and there is nothing useful to do with the next iteration. A failed connection is different and never reaches here.
- `Arc::clone(&store)` per connection, written as the associated function rather than `store.clone()`, so the line says a pointer is being copied and not a map. The new task takes the clone by `move`; the original stays in the loop for the next client. One `Arc`, one `Mutex`, one `HashMap`, however many tasks.
- `tokio::spawn` hands the future to the runtime and returns straight away with a handle this code drops. That is the accept loop's whole concurrency model: accept, spawn, accept again, and the scheduler decides which task runs on which thread. A hundred connections are a hundred tasks, each a few hundred bytes of state, which is why this shape scales where a thread per connection would not — [[async-fundamentals]] has the arithmetic.
- The task's body is an `if let Err(e)` around the whole connection, and `eprintln!` with the peer address. The error ends one client's session and nothing else: a connection that sent eight megabytes without a newline is reported, dropped, and the server is still serving. Lesson 5 replaces this `eprintln!` with a tracing event in a span that already knows the peer.
- `connection` returns `Result<(), CodecError>`, so every failure a connection can have is one type: the codec's three variants, one of which is the socket's `io::Error`.
- `Framed::new(socket, Codec)` is the join between the two halves of this capstone. It owns the socket and the codec and a read buffer and a write buffer, and it is a `Stream` of the decoder's items and a `Sink` for the encoder's. Everything the last lesson tested by hand on a `BytesMut` is now driven by a socket, and not one line of the codec changed to make that happen.
- `frames.next().await` is `StreamExt::next`, and it returns `Option<Result<Result<Request, BadRequest>, CodecError>>`. Three layers, each a decision: `None` is the client hanging up, which ends the loop normally; the outer `Result` is the codec's error, which the `?` turns into this connection's end; the inner one is the item, a line that framed but may not have parsed.
- `frame?` is the hang-up rule from the spec: a line over 4096 bytes or one that isn't UTF-8 leaves this function with an error, the task's `if let` prints it, and the socket closes as the `Framed` is dropped. The client is told nothing, because a client that can't frame a line can't be relied on to read an answer.
- `Err(bad)` from the inner result is the other rule: `Response::Err(bad.to_string())` goes back and `continue` reads the next line. The `BadRequest`'s `Display` is the message, written once in lesson 1 and sent here without being touched.
- `let quit = request == Request::Quit;` before the answer, and the `break` after it. The spec says `QUIT` is answered `BYE` and then the connection closes, so the order matters: compute the flag while the request is still there, send the answer, then leave the loop. Breaking first would close the socket on a client that is waiting for its `BYE`.
- `frames.send(store.apply(&request)).await?` is the whole of the service in one line: the store answers, the sink encodes, the socket takes it. `SinkExt::send` also flushes, which for a line protocol is what you want — a request-response client is blocked on that line, so holding it in a buffer for a batch that may never come is a hang.
- `Ok(())` after the loop is the ordinary end: the client quit, or hung up, and nothing went wrong.
- The tests start a real server. `server()` binds `127.0.0.1:0`, asks the listener what it got with `local_addr`, spawns `serve` and returns the address: the operating system picks a free port, so the tests never collide with each other, with the one running on 8080, or with a port some other program on the machine happened to want. [[testing]] called this the difference between a test that fails on a busy machine and one that doesn't.
- `client` wraps a connected `TcpStream` in a `BufReader`, because the answers are lines and `AsyncBufReadExt::read_line` is what reads one. `ask` writes a line, reads a line, and trims the end off it, so a test reads as the session it is.
- Four tests, one per rule the connection loop implements. A session over a socket walks the spec's table and includes the unknown command, so the `ERR` line and the answers after it are both asserted. Two clients prove the store is shared: the second client reads what the first set, and then sets it again for the first to read back. `QUIT` is answered and then `read_line` returns zero bytes, which is how end of file looks. And 5000 bytes with no newline gets no answer and an end of file, which is the hang-up path end to end, from the decoder's cap to the socket being dropped.
- `#[tokio::test]` builds a runtime for each test — the current-thread one by default, because a test rarely needs more and a single thread is easier to reason about. The `serve` task and the connection tasks it spawns are dropped with that runtime when the test ends.

## The thin binary

```console runnable
$ cat src/main.rs
//! The `kvd` server: read the arguments, bind the address, serve until it is stopped.

use clap::Parser;
use kvd::{server, store::Store};
use std::{net::SocketAddr, process::ExitCode, sync::Arc};
use tokio::net::TcpListener;

/// A key-value server with a line protocol
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The address to listen on
    #[arg(long, value_name = "ADDR", default_value = "127.0.0.1:8080")]
    addr: SocketAddr,
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
    let listener = match TcpListener::bind(args.addr).await {
        Ok(listener) => listener,
        Err(e) => {
            eprintln!("kvd: {}: {e}", args.addr);
            return ExitCode::from(2);
        }
    };
    let addr = listener.local_addr().unwrap_or(args.addr);
    println!("kvd {} listening on {addr}", env!("CARGO_PKG_VERSION"));
    if let Err(e) = server::serve(listener, Arc::new(Store::new())).await {
        eprintln!("kvd: {e}");
        return ExitCode::from(1);
    }
    ExitCode::SUCCESS
}
```

- `src/lib.rs` is four modules now, in the order they came: the frames, the words, the server, the store. Nothing else lives there, which is the same discipline [[capstone-cli]] kept.
- `Args` has one field. `#[arg(long, value_name = "ADDR", default_value = "127.0.0.1:8080")]` is the spec's default, and the type is `SocketAddr`: clap parses the string with the type's `FromStr`, so an address with a bad port or a missing colon is a clap error with a usage line, before the runtime starts. Taking a `String` and parsing it in `main` would be the same work done worse.
- `#[tokio::main]` on `async fn main` is the macro that builds the multi-threaded runtime, blocks on the body, and shuts the runtime down after. It is the one place a runtime is created in the whole binary.
- `main` returns `ExitCode`, and there are three of them, which is [[cli-and-io]]'s rule that a program's exit status is part of its interface: 2 when the address can't be bound, 1 when the accept loop fails, 0 when it ends on purpose. The bind error is the one an operator will actually see — the port is in use, or it belongs to root — so it is reported with the address that failed.
- `listener.local_addr().unwrap_or(args.addr)` is there for the port the operating system picks: `--addr 127.0.0.1:0` is a real request, and the line that prints what it is listening on has to print the port that was handed out, not the zero that was asked for. The tests in lesson 6 use exactly that.
- `env!("CARGO_PKG_VERSION")` is the version from the manifest, read at compile time, as the starter binary printed it in lesson 1. The line it prints is now the one thing a script can wait for before it starts sending requests.
- `Arc::new(Store::new())` is created here and nowhere else. The library takes it as an argument, so a test can build its own, and lesson 3 can build one with a log replayed into it.

## Starting it

```console runnable
$ cargo build -q --offline && echo built
built
$ ./target/debug/kvd > /var/tmp/kvd.log 2>&1 &
$ cat /var/tmp/kvd.log
kvd 0.1.0 listening on 127.0.0.1:8080
$ ss -ltn 'sport = :8080'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      128        127.0.0.1:8080      0.0.0.0:*   
```

- The build is quiet and the binary is 34 lines of `main` over a library. The server is started in the background with its output in a file, which is how the rest of this lesson can type at it: it prints the one line and then says nothing until something goes wrong.
- `ss -ltn` with a filter is the socket list: listening sockets only, TCP only, numbers rather than service names. `Local Address:Port` is `127.0.0.1:8080`, which is the spec's default and the reason a store with no authentication is reachable from this machine and nowhere else.
- `Send-Q` on a listening socket is the accept backlog, 128 here: connections the kernel has finished the handshake for and is holding until `accept` takes them. `Recv-Q` is how many are waiting right now, which is zero because the loop is sitting in `accept().await`. That backlog is not the connection cap from lesson 4 — it is the queue in front of this loop, and it fills only if the loop stops accepting.

## A session

```console runnable
$ printf 'PING\nSET greeting hello world\nGET greeting\nCOUNT\nQUIT\n' | nc 127.0.0.1 8080
PONG
OK
VALUE hello world
COUNT 1
BYE
$ printf 'get greeting\nDEL greeting\nGET greeting\nCOUNT\nNOPE now\nGET a b\n\nQUIT\n' | nc 127.0.0.1 8080
VALUE hello world
OK
NIL
COUNT 0
ERR unknown command "NOPE"
ERR expected GET KEY
ERR empty request
BYE
```

- `printf` into `nc` is a session: the lines go into the socket, the answers come back in order, and `nc` exits when the server closes the connection after `BYE`.
- `PONG`, `OK`, `VALUE hello world`, `COUNT 1`, `BYE`: the spec's table, in the order it was asked. The value kept its space, because `SET` splits its rest once and the value is everything after that.
- The second session opens a new connection and the key is still there, which is the store outliving the task that set it. `get greeting` in lower case is answered, because the command word is read without its case — and the key would not have been.
- `DEL greeting` answers `OK`, the `GET` after it `NIL`, and `COUNT 0`. Then the three lines that aren't requests, each answered and each leaving the connection open: an unknown command, quoted back as the word it was; a `GET` with two arguments, told the shape a `GET` takes; and an empty line, which is a line the client sent and so gets an answer of its own.
- `BYE` at the end of a connection that had three errors in it is the point of the whole `Item` decision from lesson 1. A typo costs a line, not a session.

## Two clients

```console runnable
$ printf 'SET a 1\nQUIT\n' | nc 127.0.0.1 8080; printf 'GET a\nCOUNT\nQUIT\n' | nc 127.0.0.1 8080
OK
BYE
VALUE 1
COUNT 1
BYE
```

- Two connections, one after the other, and the second reads what the first wrote. Nothing in `connection` holds state between calls: the state is the `Arc<Store>` both tasks were given.
- Running them at the same time would read the same way, which the `two_clients_share_one_store` test does with two sockets open at once. The lock is what makes that safe, and the clone of the `Arc` is what makes it possible.

## The two that end a connection

```console runnable
$ python3 -c "print('k' * 5000, end='')" | nc -q 1 127.0.0.1 8080; echo "nc said nothing and exited $?"
nc said nothing and exited 0
$ printf 'GET \377\n' | nc -q 1 127.0.0.1 8080; echo "and again, $?"
and again, 0
$ tail -n 2 /var/tmp/kvd.log
kvd: 127.0.0.1:47436: a request line is over 4096 bytes: 5000 so far
kvd: 127.0.0.1:47440: a request line is not utf-8
$ printf 'PING\nQUIT\n' | nc 127.0.0.1 8080
PONG
BYE
```

- 5000 bytes with no newline in them: nothing comes back and `nc` exits 0, which from the client's side is the server hanging up. The decoder hit its cap with no end in sight, `decode` returned the error, `frame?` ended the connection, and the task printed it.
- A line with a byte that isn't valid UTF-8 ends the same way. `nc -q 1` is what makes both visible: it waits a second after its input ends instead of closing straight away, so an answer would have arrived if there were one.
- The log has a line for each, with the peer's address and the codec's own message — the byte count for the line that was too long, which is the number the operator wants when deciding whether a client is broken or hostile. The ephemeral port in each is whatever the kernel gave that connection.
- Then a `PING` on a fresh connection, answered. Two clients ended badly and the service didn't notice: that is the `if let Err` in the spawned task doing its job.

## The tests

```console runnable
$ cargo test --offline 2>&1 | tail -n 24
test server::tests::quit_is_answered_and_then_the_connection_is_over ... ok
test store::tests::a_key_that_was_deleted_is_gone_once ... ok
test store::tests::a_key_that_was_never_set_is_nil ... ok
test server::tests::two_clients_share_one_store ... ok
test store::tests::a_key_that_was_set_is_there ... ok
test store::tests::setting_a_key_twice_keeps_the_last_value ... ok
test store::tests::the_commands_that_arent_the_stores_business ... ok

test result: ok. 24 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/kvd-79d0968edf006f70)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests kvd

running 1 test
test src/proto.rs - proto::Request::parse (line 115) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.41s; merged doctests compilation took 0.41s
```

- Twenty-four unit tests in the library — seven for the words, eight for the frames, five for the store, four for the server — and the doc test on `parse`. The binary target still has none.
- The four server tests each start a server, talk to it over loopback, and finish in under a millisecond. They are integration tests in everything but name, and they live in the module with the code because they test one function. Lesson 6 adds `tests/`, where a test starts the binary instead.

## Clean

```console runnable
$ cargo clippy -q --offline --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs Cargo.toml
  181 src/codec.rs
   11 src/lib.rs
   34 src/main.rs
  248 src/proto.rs
  138 src/server.rs
  106 src/store.rs
   11 Cargo.toml
  729 total
```

- Clippy over every target with warnings as errors, and rustfmt agreeing, which is the gate this course has used since [[tooling]].
- 729 lines: 248 for the words, 181 for the frames, 138 for the server, 106 for the store, 34 for `main`, 11 each for `lib.rs` and the manifest. A key-value service with a wire protocol, shared state and a test suite, in a file you can read in a sitting and five you can read in two.
- What it cannot do yet: survive being restarted, refuse the hundred and twenty-ninth connection, let go of a client that connected and said nothing, or stop on ctrl-c without dropping what was in flight. The next lesson starts with the first of those, because a store that forgets everything when the process ends is a cache, and the spec asked for a server.
## Check yourself

```quiz
id: which-mutex
question: "The store holds its map in a `std::sync::Mutex` inside an async program. When would `tokio::sync::Mutex` have been the right one instead?"
options:
  - text: "If the lock had to be held across an `await`, since the async lock yields the task instead of blocking the thread"
    correct: true
  - text: "Always, in an async program: a blocking lock in a task is a bug"
    why: "A lock taken and released without awaiting blocks for a hash lookup. The async mutex would be slower and buy nothing."
  - text: "If more than one task could take the lock at the same time"
    why: "That is every mutex. The question is what the task does while it holds it."
explain: "`apply` isn't even `async`. The guard is created and dropped inside one statement, so no thread is held for longer than a map operation."
```

```quiz
id: accept-versus-connection
question: "`serve` uses `?` on `accept`, so a failure there ends the loop, but a connection that fails is only printed. Why the difference?"
options:
  - text: "A failed `accept` is the listener itself going wrong, which the next iteration cannot fix; a failed connection is one client's business"
    correct: true
  - text: "Because `accept` can only fail if the client disconnects, which means there is nothing left to serve"
    why: "A client disconnecting is not an accept error. Accept fails when the listener or the process is out of resources."
  - text: "Because the spawned task has no way to return its error to the loop"
    why: "It could, through the `JoinHandle`. The reason it doesn't is that the loop has nothing to do with it."
explain: "Serving the next client after the listener is gone is impossible; serving it after one connection broke is the whole point."
```

```quiz
id: three-layers
question: "`frames.next().await` gives `Option<Result<Result<Request, BadRequest>, CodecError>>`. Which layer is the client hanging up?"
options:
  - text: "The `Option`: `None` is the end of the stream, so the loop ends normally"
    correct: true
  - text: "The outer `Result`, as an `io::Error` wrapped in `CodecError::Io`"
    why: "A clean hang-up is end of file, not an error. The `Io` variant is for a read that actually failed."
  - text: "The inner `Result`, since a client that hangs up has sent nothing the parser can use"
    why: "The inner result is about a line that arrived. No line arrived."
explain: "Three layers, three outcomes: the stream ended, the stream can't be framed, or a line arrived that may not be a request."
```

```quiz
id: quit-order
question: "Why does `connection` compute `let quit = request == Request::Quit;` before sending the answer rather than breaking out of the loop when it sees a `QUIT`?"
options:
  - text: "Because the spec answers `QUIT` with `BYE` and then closes: the answer has to go out before the loop ends"
    correct: true
  - text: "Because `store.apply(&request)` takes ownership of the request, so it can't be compared afterwards"
    why: "It takes a reference. The flag exists for the order of events, not for the borrow checker."
  - text: "Because `Response::Bye` is only produced when the flag is set"
    why: "The store produces it from the request, with no flag involved."
explain: "Breaking first would drop the socket on a client that is blocked reading its `BYE`."
```

```quiz
id: port-zero
question: "The server tests bind `127.0.0.1:0` and ask the listener for `local_addr()`. What does that buy over binding 8080?"
options:
  - text: "The operating system hands out a free port, so the tests can't collide with each other or with anything else on the machine"
    correct: true
  - text: "It binds every interface, so the test can reach the server from outside the machine"
    why: "The address is still loopback. Only the port is left to the kernel."
  - text: "It makes the test faster, since port 0 skips the TCP handshake"
    why: "There is a listener and a real connection. Only the port number is different."
explain: "A test that needs a fixed port is a test that fails when something else wants it, including another copy of itself."
```

```quiz
id: poisoned-lock
question: "`keys()` answers a poisoned lock with `into_inner()` instead of panicking. What makes that the right call for this store?"
options:
  - text: "The map has no invariant spanning keys, so a panic can't leave it half-updated in a way that matters, and refusing every later request would take the service down"
    correct: true
  - text: "A poisoned lock can't be locked again, so there is no other way to read the map"
    why: "Every later `lock()` returns an error carrying the guard. Panicking is available and is sometimes right."
  - text: "`into_inner()` clears the poison, so the next thread sees a healthy lock"
    why: "The lock stays poisoned. Each caller decides again."
explain: "Poisoning is a question, not a verdict: can this data be trusted after a panic? Here, yes."
```

## Your turn

```task
id: the-store
title: The answers to the table
goal: |
  `~/lab/kvd` has the server, the thin binary and all twenty-four tests, and `Store::apply` is a `todo!`. Make them pass, without changing them.

  - One arm for each row of the spec's table, and the `match` stays exhaustive.
  - `GET` and `DEL` tell a key that is there from one that never was: `VALUE`/`NIL` and `OK`/`NIL`.
  - `SET` twice keeps the second value and still counts one key.
  - `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`self.keys()` gives the locked map, and the guard lives until the end of the statement that called it."
  - "`HashMap::get` and `HashMap::remove` both give an `Option`, which is the `VALUE`-or-`NIL` and `OK`-or-`NIL` decision in a `match`."
  - "The response owns its string: `value.clone()` is what goes into `Response::Value`, because the map keeps its own copy."
  - "`Ping` and `Quit` never touch the map. The store answers them because the `match` is on every variant there is."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_store_todo
checks:
  - name: the tests are as they were, and all twenty-four pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_key_that_was_deleted_is_gone_once' src/store.rs && grep -q 'fn setting_a_key_twice_keeps_the_last_value' src/store.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv3.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv3.out)"
      grep -c -E '^test result: ok\. 24 passed' /var/tmp/kv3.out
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: a session over a socket says what the table says
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv3.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv3.err)"; exit 0; }
      rm -f /var/tmp/kv3.log
      ./target/debug/kvd --addr 127.0.0.1:0 > /var/tmp/kv3.log 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv3.log; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv3.log; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv3.log)
      printf 'PING\nSET greeting hello world\nGET greeting\nCOUNT\nDEL greeting\nGET greeting\nNOPE\nQUIT\n' | nc 127.0.0.1 "$port"
      kill $pid
    expect: |
      PONG
      OK
      VALUE hello world
      COUNT 1
      OK
      NIL
      ERR unknown command "NOPE"
      BYE
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv3.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv3.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/store.rs"
  t = open(p).read()
  t = t.replace('        todo!("answer the request")', r"""        match request {
            Request::Ping => Response::Pong,
            Request::Get(key) => match self.keys().get(key) {
                Some(value) => Response::Value(value.clone()),
                None => Response::Nil,
            },
            Request::Set(key, value) => {
                self.keys().insert(key.clone(), value.clone());
                Response::Ok
            }
            Request::Del(key) => match self.keys().remove(key) {
                Some(_) => Response::Ok,
                None => Response::Nil,
            },
            Request::Count => Response::Count(self.keys().len()),
            Request::Quit => Response::Bye,
        }""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-connection
title: One client, until it quits
goal: |
  `~/lab/kvd` has the store, the accept loop, the binary and all twenty-four tests, and the body of `connection` is a `todo!`. Make them pass, without changing them.

  - `Framed::new(socket, Codec)` is the stream of frames and the sink for the answers.
  - A line that framed but didn't parse is answered `ERR MESSAGE` and the connection goes on; a stream the codec can't frame ends the connection with its error.
  - `QUIT` is answered `BYE` and then the connection ends, in that order.
  - A client that hangs up ends the function with `Ok(())`.
hints:
  - "`frames.next().await` is `None` when the client hung up, and the `Option` is the loop's condition."
  - "What is inside is `Result<Result<Request, BadRequest>, CodecError>`: the outer one is the connection's error, the inner one is the line."
  - "`frames.send(response).await?` writes a line and flushes it, which is what a request-response client is waiting for."
  - "Work out whether the request was a `QUIT` before you hand it to the store, then break after the answer has gone out."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_connection_todo
checks:
  - name: the tests are as they were, and all twenty-four pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn quit_is_answered_and_then_the_connection_is_over' src/server.rs && grep -q 'fn a_line_that_isnt_a_frame_ends_the_connection' src/server.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv4.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv4.out)"
      grep -c -E '^test result: ok\. 24 passed' /var/tmp/kv4.out
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: two clients, a typo, and a line that isn't a frame
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv4.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv4.err)"; exit 0; }
      rm -f /var/tmp/kv4.log
      ./target/debug/kvd --addr 127.0.0.1:0 > /var/tmp/kv4.log 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv4.log; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv4.log; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv4.log)
      printf 'SET a 1\nNOPE now\nGET a\nQUIT\n' | nc 127.0.0.1 "$port"
      printf 'GET a\nCOUNT\nQUIT\n' | nc 127.0.0.1 "$port"
      python3 -c "print('k' * 5000, end='')" | nc -q 1 127.0.0.1 "$port"
      i=0
      until grep -q 'over 4096 bytes' /var/tmp/kv4.log; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then break; fi
      done
      grep -c 'over 4096 bytes' /var/tmp/kv4.log
      printf 'PING\nQUIT\n' | nc 127.0.0.1 "$port"
      kill $pid
    expect: |
      OK
      ERR unknown command "NOPE"
      VALUE 1
      BYE
      VALUE 1
      COUNT 1
      BYE
      1
      PONG
      BYE
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv4.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv4.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/server.rs"
  t = open(p).read()
  t = t.replace('    todo!("serve one client")', r"""    let mut frames = Framed::new(socket, Codec);
      while let Some(frame) = frames.next().await {
          let request = match frame? {
              Ok(request) => request,
              Err(bad) => {
                  frames.send(Response::Err(bad.to_string())).await?;
                  continue;
              }
          };
          let quit = request == Request::Quit;
          frames.send(store.apply(&request)).await?;
          if quit {
              break;
          }
      }
      Ok(())""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
