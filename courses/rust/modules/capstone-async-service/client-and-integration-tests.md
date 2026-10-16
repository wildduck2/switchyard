---
id: client-and-integration-tests
title: "Client and integration tests"
summary: "Five lessons have built a server that only `nc` has ever spoken to. This one writes the other half: a strict parser for the answers, a `Client` on `tokio-util`'s `LinesCodec` that keeps a refusal apart from a failure, a second binary that is one request and an exit code, and integration tests that start the real `kvd` on a port the operating system picks, read its own log to find out which port that was, drive it through the client, stop it with `SIGTERM` and check it exited 0 — including the one test the unit tests could never write, that what was set outlives the process."
minutes: 70
objectives:
  - "Parse the answers as strictly as the server parses the requests, with their own error type"
  - "Build a client on `LinesCodec`, and keep `ERR` an answer rather than an error"
  - "Add a second binary whose output is the answer and whose exit code says how it went"
  - "Give the tests a dependency feature the shipped binary does not get"
  - "Test the programs end to end: a real server, a real socket, a real log, an orderly stop"
sources:
  - title: "tokio_util::codec::LinesCodec"
    url: https://docs.rs/tokio-util/latest/tokio_util/codec/struct.LinesCodec.html
  - title: "Cargo: environment variables set for crates"
    url: https://doc.rust-lang.org/cargo/reference/environment-variables.html#environment-variables-cargo-sets-for-crates
  - title: "Cargo: development dependencies"
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#development-dependencies
  - title: "Cargo: the feature resolver"
    url: https://doc.rust-lang.org/cargo/reference/resolver.html#feature-resolver-version-2
  - title: "tokio::process::Command::kill_on_drop"
    url: https://docs.rs/tokio/latest/tokio/process/struct.Command.html#method.kill_on_drop
  - title: "The Book: test organization"
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
  - title: "std::process::ExitCode"
    url: https://doc.rust-lang.org/std/process/struct.ExitCode.html
---

## The half of the protocol nobody wrote

Five lessons have built one direction. The server reads request lines and writes answer lines, and `Request::parse` is the only parser in the crate — the answers have a `Display` and nothing that reads one back. Every session so far has been `nc` and a pair of human eyes.

A client is the mirror image. Sending is already done: `Request` has had a `Display` since lesson 1, and that text is the wire format, the same text the write-ahead log keeps. What is missing is reading an answer: turning `VALUE hello world` back into a `Response` that a program can match on.

Where the symmetry stops is in how forgiving each side is. `Request::parse` takes the command word without its case and drops a trailing carriage return, because a person types requests into a terminal. Answers are written by a machine — this machine, in `src/proto.rs` — so the parser for them is strict: the words are uppercase, the shapes are exact, and anything else is an error rather than a guess. Being strict about input you control is how you find your own bugs instead of papering over them.

## The answers, parsed

```console runnable
# this goes into src/proto.rs, above its tests
/// A line the server sent that isn't an answer this client knows
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BadResponse {
    /// The line had nothing on it
    Empty,
    /// The first word isn't an answer
    Unknown(String),
    /// The answer is one, and this isn't the shape it takes
    Shape(&'static str),
    /// A `COUNT` came back with something that isn't a number
    Count(String),
}

impl fmt::Display for BadResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            BadResponse::Empty => write!(f, "empty answer"),
            BadResponse::Unknown(word) => write!(f, "unknown answer {word:?}"),
            BadResponse::Shape(takes) => write!(f, "expected {takes}"),
            BadResponse::Count(rest) => write!(f, "a count is a number, not {rest:?}"),
        }
    }
}

impl Error for BadResponse {}

/// The answer a word on its own carries, or why the rest of the line shouldn't be there
fn bare(rest: &str, answer: Response, takes: &'static str) -> Result<Response, BadResponse> {
    if rest.is_empty() {
        Ok(answer)
    } else {
        Err(BadResponse::Shape(takes))
    }
}

/// The rest of the line as one piece, for the two answers that carry one, or why it isn't there
fn taking(rest: &str, takes: &'static str) -> Result<String, BadResponse> {
    if rest.is_empty() {
        Err(BadResponse::Shape(takes))
    } else {
        Ok(rest.to_string())
    }
}

impl Response {
    /// The answer a line carries, or why it isn't one
    ///
    /// The server's answers are written by a machine, so this is strict where `Request::parse` is
    /// forgiving: the words are uppercase and the shapes are exact. A trailing carriage return is
    /// dropped all the same, because a line is parsed without knowing what carried it.
    ///
    /// ```
    /// use kvd::proto::Response;
    ///
    /// assert_eq!(Response::parse("PONG"), Ok(Response::Pong));
    /// assert_eq!(
    ///     Response::parse("VALUE hello world"),
    ///     Ok(Response::Value("hello world".to_string()))
    /// );
    /// assert_eq!(Response::parse("pong").unwrap_err().to_string(), "unknown answer \"pong\"");
    /// ```
    pub fn parse(line: &str) -> Result<Response, BadResponse> {
        let line = line.trim_end_matches('\r');
        if line.is_empty() {
            return Err(BadResponse::Empty);
        }
        let (word, rest) = line.split_once(' ').unwrap_or((line, ""));
        match word {
            "PONG" => bare(rest, Response::Pong, "PONG"),
            "OK" => bare(rest, Response::Ok, "OK"),
            "NIL" => bare(rest, Response::Nil, "NIL"),
            "BYE" => bare(rest, Response::Bye, "BYE"),
            "VALUE" => taking(rest, "VALUE VALUE").map(Response::Value),
            "ERR" => taking(rest, "ERR MESSAGE").map(Response::Err),
            "COUNT" => match rest.parse() {
                Ok(count) => Ok(Response::Count(count)),
                Err(_) => Err(BadResponse::Count(rest.to_string())),
            },
            _ => Err(BadResponse::Unknown(word.to_string())),
        }
    }
}
# these go into the test module of src/proto.rs
    #[test]
    fn every_answer_parses_back_from_its_own_line() {
        let answers = [
            Response::Pong,
            Response::Ok,
            Response::Value("hello world".to_string()),
            Response::Nil,
            Response::Count(3),
            Response::Bye,
            Response::Err("empty request".to_string()),
        ];
        for answer in answers {
            assert_eq!(Response::parse(&answer.to_string()), Ok(answer));
        }
    }

    #[test]
    fn what_isnt_an_answer_says_why() {
        let lines = ["", "pong", "PONG now", "VALUE", "ERR", "COUNT many"];
        let messages = lines.map(|line| Response::parse(line).unwrap_err().to_string());
        assert_eq!(
            messages,
            [
                "empty answer",
                "unknown answer \"pong\"",
                "expected PONG",
                "expected VALUE VALUE",
                "expected ERR MESSAGE",
                "a count is a number, not \"many\"",
            ]
        );
    }

    #[test]
    fn an_answer_that_arrived_with_a_carriage_return() {
        assert_eq!(Response::parse("OK\r"), Ok(Response::Ok));
        assert_eq!(
            Response::parse("VALUE 1\r"),
            Ok(Response::Value("1".to_string()))
        );
    }
```

- `BadResponse` is `BadRequest`'s opposite number, and its four shapes are the four ways a line can fail to be an answer: nothing on it, a first word that isn't one, a word that is one with the wrong shape after it, and a `COUNT` whose number isn't.
- `bare` is the helper for the four answers that are a word on their own, and `taking` the helper for the two that carry something: between them the two guards are written once instead of six times, which is six chances to write the wrong error turned into two.
- `taking` gives back a `String`, so the arm is `.map(Response::Value)` — a variant with one field is a function, and the whole arm is the shape of the answer and nothing else.
- `VALUE` and `ERR` take the rest of the line in one piece, which is exactly why a value with spaces in it survives the round trip. Splitting on whitespace here would be a bug the server could never see.
- The strictness is in the arms: there is no `to_ascii_uppercase` on the word, so `pong` is unknown rather than a `PONG`, and `PONG now` is a shape error rather than a `PONG` with something ignored after it.
- The carriage return is dropped all the same, and the test says why: `parse` is public and takes a `&str`, so it has no idea whether the line came off a socket, out of a file or out of a test. The codec in the next section drops the carriage return too; a parser that only works downstream of one particular reader is a parser with a hidden dependency.
- The doc test is the second in the crate, and it is three lines of the most useful kind: what a good line gives, what a line with spaces gives, and what the error says.
- `every_answer_parses_back_from_its_own_line` is the test worth stealing. It builds one of each variant, prints it, parses it back, and asserts it is the same value — one loop that pins `Display` and `parse` as inverses for the whole type. The module on property testing would generate the values instead of listing them; with seven variants, listing them is honest and reads better.

## A client

```console runnable
$ cat src/client.rs
//! The client side of the protocol: a connection that sends a request and reads the answer.

use crate::proto::{BadResponse, Request, Response};
use futures::{SinkExt, StreamExt};
use std::{error::Error, fmt, io, net::SocketAddr};
use tokio::net::TcpStream;
use tokio_util::codec::{Framed, LinesCodec, LinesCodecError};

/// The longest answer line the client reads, in bytes, the newline not counted
pub const MAX_ANSWER: usize = 4096;

/// Why a request got no answer
///
/// A server that answers `ERR` has answered: that is a `Response`, not one of these. These are the
/// three ways there is no answer at all.
#[derive(Debug)]
pub enum ClientError {
    /// The connection went wrong, or the server sent a line too long to read
    Frames(LinesCodecError),
    /// The server closed the connection without answering
    Closed,
    /// The server said something that isn't an answer in this protocol
    Bad(BadResponse),
}

impl fmt::Display for ClientError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ClientError::Frames(e) => write!(f, "{e}"),
            ClientError::Closed => write!(f, "the server closed without answering"),
            ClientError::Bad(bad) => write!(f, "{bad}"),
        }
    }
}

impl Error for ClientError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            ClientError::Frames(e) => Some(e),
            ClientError::Bad(bad) => Some(bad),
            ClientError::Closed => None,
        }
    }
}

impl From<LinesCodecError> for ClientError {
    fn from(e: LinesCodecError) -> ClientError {
        ClientError::Frames(e)
    }
}

impl From<BadResponse> for ClientError {
    fn from(bad: BadResponse) -> ClientError {
        ClientError::Bad(bad)
    }
}

/// A connection to a `kvd` server
///
/// One request at a time, each answered before the next is sent, which is what the protocol
/// promises. A program that wants more at once opens more clients.
pub struct Client {
    frames: Framed<TcpStream, LinesCodec>,
}

impl Client {
    /// Connect to a server
    pub async fn connect(addr: SocketAddr) -> io::Result<Client> {
        let socket = TcpStream::connect(addr).await?;
        Ok(Client {
            frames: Framed::new(socket, LinesCodec::new_with_max_length(MAX_ANSWER)),
        })
    }

    /// Send one request and read the one answer
    pub async fn call(&mut self, request: Request) -> Result<Response, ClientError> {
        self.frames.send(request.to_string()).await?;
        match self.frames.next().await {
            Some(line) => Ok(Response::parse(&line?)?),
            None => Err(ClientError::Closed),
        }
    }

    /// Ask whether the server is there
    pub async fn ping(&mut self) -> Result<Response, ClientError> {
        self.call(Request::Ping).await
    }

    /// What a key holds
    pub async fn get(&mut self, key: &str) -> Result<Response, ClientError> {
        self.call(Request::Get(key.to_string())).await
    }

    /// Give a key a value
    pub async fn set(&mut self, key: &str, value: &str) -> Result<Response, ClientError> {
        self.call(Request::Set(key.to_string(), value.to_string()))
            .await
    }

    /// Take a key away
    pub async fn del(&mut self, key: &str) -> Result<Response, ClientError> {
        self.call(Request::Del(key.to_string())).await
    }

    /// How many keys there are
    pub async fn count(&mut self) -> Result<Response, ClientError> {
        self.call(Request::Count).await
    }

    /// Say goodbye, and read the last line of the connection
    pub async fn quit(&mut self) -> Result<Response, ClientError> {
        self.call(Request::Quit).await
    }
}

#[cfg(test)]
mod tests {
    use super::{Client, ClientError};
    use crate::{
        proto::{Request, Response},
        server::{self, Limits},
        service::Service,
    };
    use std::{net::SocketAddr, sync::Arc};
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
    };
    use tokio_util::sync::CancellationToken;

    /// The real server on a port the operating system picked, and the token that stops it
    async fn server() -> (SocketAddr, CancellationToken) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let shutdown = CancellationToken::new();
        tokio::spawn(server::serve(
            listener,
            Arc::new(Service::in_memory()),
            Limits::default(),
            shutdown.clone(),
        ));
        (addr, shutdown)
    }

    /// Something that is not the server: it reads one request, says this line if there is one,
    /// and closes. Reading first is what makes the close a hang-up rather than a reset.
    async fn answers_with(line: Option<&'static str>) -> SocketAddr {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut read = [0u8; 64];
            let _ = socket.read(&mut read).await;
            if let Some(line) = line {
                let _ = socket.write_all(format!("{line}\n").as_bytes()).await;
            }
        });
        addr
    }

    #[tokio::test]
    async fn a_session_through_the_client() {
        let (addr, _stop) = server().await;
        let mut client = Client::connect(addr).await.unwrap();
        assert_eq!(client.ping().await.unwrap(), Response::Pong);
        assert_eq!(
            client.set("greeting", "hello world").await.unwrap(),
            Response::Ok
        );
        assert_eq!(
            client.get("greeting").await.unwrap(),
            Response::Value("hello world".to_string())
        );
        assert_eq!(client.count().await.unwrap(), Response::Count(1));
        assert_eq!(client.del("greeting").await.unwrap(), Response::Ok);
        assert_eq!(client.get("greeting").await.unwrap(), Response::Nil);
        assert_eq!(client.quit().await.unwrap(), Response::Bye);
    }

    #[tokio::test]
    async fn a_refusal_is_an_answer_and_not_an_error() {
        let (addr, _stop) = server().await;
        let mut client = Client::connect(addr).await.unwrap();
        let long = "k".repeat(65);
        assert_eq!(
            client.get(&long).await.unwrap(),
            Response::Err("a key is 1 to 64 bytes, not 65".to_string())
        );
        assert_eq!(client.ping().await.unwrap(), Response::Pong);
    }

    #[tokio::test]
    async fn a_server_that_hangs_up_without_answering() {
        let mut client = Client::connect(answers_with(None).await).await.unwrap();
        let answer = client.call(Request::Ping).await;
        assert!(matches!(answer, Err(ClientError::Closed)), "{answer:?}");
    }

    #[tokio::test]
    async fn a_line_that_isnt_an_answer_at_all() {
        let mut client = Client::connect(answers_with(Some("WHAT")).await)
            .await
            .unwrap();
        let answer = client.call(Request::Ping).await;
        assert_eq!(answer.unwrap_err().to_string(), "unknown answer \"WHAT\"");
    }
}
```

- `LinesCodec` comes from `tokio-util`, already a dependency since lesson 1, and it does the one thing the client needs: a line in, a line out. The server's codec is hand-written because the server cares about more than lines — its own size limit, its own error type, and an `Item` that carries a bad request through to be answered. The client cares about none of that, so it takes the general one.
- `new_with_max_length(MAX_ANSWER)` is not optional care. The length-free constructor will buffer whatever arrives until a newline does, so a server that never sends one is a client that grows until the machine says no.
- `send(request.to_string())` is the whole of the sending side: `LinesCodec` encodes anything that is `AsRef<str>` and adds the newline, and the `Display` from lesson 1 says what to write.
- `ClientError` has three variants and the interesting thing about it is the fourth one, which does not exist. A server that answers `ERR` has answered: that is a `Response`, and a client that turned it into an error would be throwing away the difference between a key that is too long and a connection that fell over. The test is named for it.
- The three ways there is no answer are exactly the three arms of `call`: the codec's own error from `line?`, a line that is not an answer from `Response::parse(..)?`, and `None` — the connection closed with nothing said. Two `From` impls let `?` do the conversion, which is what keeps the body of `call` to four lines.
- The sugar — `ping`, `get`, `set`, `del`, `count`, `quit` — is one line each and it is what a program actually calls. `call` stays public because a program that has a `Request` in hand, from a parser or a queue, should not have to take it apart to send it.
- The tests use the real server for the two cases the real server can produce: a whole session, and a refusal that is followed by another request on the same connection — which is the part that proves the refusal did not end anything.
- `answers_with` is the stand-in for the two failures a real `kvd` never performs. It reads the request before it closes, and that is deliberate: closing a socket with bytes still unread sends a reset, and a reset would reach the client as a connection error rather than as the clean end-of-file this test is about. One `read` turns a flaky test into a certain one.
- What the client is deliberately not used for is the server's own tests. Those still read their lines by hand, because a server test that went through the client would pass or fail on two things at once. The two ends meet here, and only here.

## The library, and a second program

```console runnable
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service and now both ends of the protocol: the words, the frames, the
//! store, the log that outlives the process, the server with its limits and its orderly stop, and
//! a client that speaks to it. The two binaries are thin: `src/main.rs` is the server, and
//! `src/bin/kv.rs` is one request from a command line.
#![warn(missing_docs)]

pub mod client;
pub mod codec;
pub mod log;
pub mod proto;
pub mod server;
pub mod service;
pub mod store;
```

The crate is now both ends of the protocol and the modules say so. Everything a program needs is public; the programs themselves hold no logic worth testing.

```console runnable
$ cat src/bin/kv.rs
//! The `kv` client: one request from the command line, the answer on standard output.

use clap::{Parser, Subcommand};
use kvd::{
    client::Client,
    proto::{Request, Response},
};
use std::{net::SocketAddr, process::ExitCode};

/// A client for a kvd server
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The server to talk to
    #[arg(long, value_name = "ADDR", default_value = "127.0.0.1:8080")]
    addr: SocketAddr,

    /// What to ask for
    #[command(subcommand)]
    command: Command,
}

/// The requests the protocol has, one subcommand each
#[derive(Debug, Subcommand)]
enum Command {
    /// Ask whether the server is there
    Ping,
    /// What a key holds
    Get {
        /// The key to read
        key: String,
    },
    /// Give a key a value, which may be several words
    Set {
        /// The key to write
        key: String,
        /// The value, taken as the rest of the line
        #[arg(required = true)]
        value: Vec<String>,
    },
    /// Take a key away
    Del {
        /// The key to remove
        key: String,
    },
    /// How many keys there are
    Count,
}

impl From<Command> for Request {
    fn from(command: Command) -> Request {
        match command {
            Command::Ping => Request::Ping,
            Command::Get { key } => Request::Get(key),
            Command::Set { key, value } => Request::Set(key, value.join(" ")),
            Command::Del { key } => Request::Del(key),
            Command::Count => Request::Count,
        }
    }
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
    let mut client = match Client::connect(args.addr).await {
        Ok(client) => client,
        Err(e) => {
            eprintln!("kv: {}: {e}", args.addr);
            return ExitCode::from(2);
        }
    };
    let answer = match client.call(args.command.into()).await {
        Ok(answer) => answer,
        Err(e) => {
            eprintln!("kv: {e}");
            return ExitCode::from(2);
        }
    };
    println!("{answer}");
    if matches!(answer, Response::Err(_)) {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}
```

- `src/bin/kv.rs` needs no manifest entry. Cargo discovers every file in `src/bin` as a binary named after the file, which is why this package now builds `kvd` from `src/main.rs` and `kv` from here.
- The subcommands are clap's shape, not the protocol's, and `From<Command> for Request` is where that is admitted rather than hidden. It is also the only place in the program with a `match`.
- `value: Vec<String>` with `required` is what lets `kv set greeting hello world` work without quotes: clap takes the rest of the line, and `join` puts it back together the way the protocol wants it.
- The answer goes to standard output with `println!` and the troubles go to standard error with `eprintln!`, because this program's output is data: something is going to pipe it into something else. The server is the opposite — every line it writes is a log line, and lesson 5 made them all events.
- Three exit codes, and each one is a different question answered: 0 the server answered, 1 the server refused, 2 there was no answer at all. A script can tell the three apart without reading the text, which is the whole point of an exit code.
- There is no `quit` subcommand. One request and out means the program hangs up, and a hang-up is what lesson 2 taught the server to read as a client going away. A client that stayed — a shell, a REPL — would have something to say `QUIT` for.

## What the unit tests cannot reach

```console runnable
$ cargo add --dev tokio -F process
    Updating crates.io index
      Adding tokio v1.53.3 to dev-dependencies
             Features:
             + bytes
             + libc
             + process
             + signal-hook-registry
             - fs
             - full
             - io-std
             - io-uring
             - io-util
             - macros
             - mio
             - net
             - parking_lot
             - rt
             - rt-multi-thread
             - schedule-latency
             - signal
             - socket2
             - sync
             - taskdump
             - test-util
             - time
             - tokio-macros
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 62 packages to highest Rust 1.99.0 compatible versions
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

[dev-dependencies]
tokio = { version = "1.53.3", features = ["process"] }
$ cargo tree -e features,no-dev -i tokio | grep process || echo 'nothing the server is built from asks for it'
nothing the server is built from asks for it
$ cargo tree -e features -i tokio | grep -c process
5
```

- One feature, no new crates: `process` is already inside `tokio`, and what it switches on is `libc` and `signal-hook-registry`, both of which the `signal` feature from lesson 5 already brought. The add is a line of manifest and a relock.
- The line it adds is a `[dev-dependencies]` entry for a crate that is already a normal dependency — the same crate twice, with different features. That is not a mistake: it is how you ask for something the tests need and the shipped program does not.
- The two trees are the proof. With the dev edges left out, nothing in the graph the server is built from asks for `process`; with them in, it is there five times over. This is the feature resolver that edition 2024 selects: features a dev-dependency turns on are not unified into a normal build, so `cargo build` produces a `kvd` that cannot spawn a process, while `cargo test` produces tests that can.
- The habit worth taking: when something is needed only by the tests, say so in the manifest. A feature added to the normal dependency to make a test compile is a feature every user of the binary carries for ever.

```console runnable
$ cat tests/end_to_end.rs
//! The two programs, a real socket and a real log: what the unit tests cannot reach.

use kvd::{client::Client, proto::Response};
use std::{
    net::SocketAddr,
    path::{Path, PathBuf},
    process::{ExitStatus, Stdio},
    time::Duration,
};
use tokio::{
    io::{AsyncBufReadExt, BufReader},
    process::{Child, ChildStdout, Command},
    time::timeout,
};

/// How long a test waits for a program that ought to have got there by now
const PATIENCE: Duration = Duration::from_secs(10);

/// A log of this test's own, gone before the test starts
fn log_for(test: &str) -> PathBuf {
    let path = std::env::temp_dir().join(format!("kvd-end-to-end-{test}.log"));
    let _ = std::fs::remove_file(&path);
    path
}

/// A `kvd` of this test's own, on a port the operating system picked
struct Server {
    child: Child,
    addr: SocketAddr,
}

impl Server {
    /// Start the server that this crate builds, and wait for it to say where it is listening
    async fn start(log: &Path) -> Server {
        let mut child = Command::new(env!("CARGO_BIN_EXE_kvd"))
            .arg("--addr")
            .arg("127.0.0.1:0")
            .arg("--log")
            .arg(log)
            .stdout(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .expect("kvd did not start");
        let stdout = child.stdout.take().expect("kvd has no standard output");
        let addr = timeout(PATIENCE, listening(stdout))
            .await
            .expect("kvd never said it was listening");
        Server { child, addr }
    }

    /// A client connected to this server
    async fn client(&self) -> Client {
        Client::connect(self.addr)
            .await
            .expect("the server refused a connection")
    }

    /// Ask for an orderly stop, and wait for the exit status
    ///
    /// `Child::kill` sends the one signal the server cannot handle, so a test about stopping
    /// cleanly has to send `SIGTERM` itself. That is either a dependency on `libc` for one call,
    /// or the program every Unix already has.
    async fn stop(mut self) -> ExitStatus {
        let pid = self
            .child
            .id()
            .expect("the server has already gone")
            .to_string();
        let killed = Command::new("kill")
            .arg("-TERM")
            .arg(&pid)
            .status()
            .await
            .unwrap();
        assert!(killed.success(), "kill said no");
        timeout(PATIENCE, self.child.wait())
            .await
            .expect("kvd did not stop")
            .unwrap()
    }
}

/// Read the server's own log until it says the address it is listening on
async fn listening(stdout: ChildStdout) -> SocketAddr {
    let mut lines = BufReader::new(stdout).lines();
    while let Some(line) = lines.next_line().await.unwrap() {
        if let Some(rest) = line.split("addr=").nth(1) {
            let addr = rest.split_whitespace().next().unwrap();
            return addr.parse().expect("that isn't an address");
        }
    }
    panic!("kvd stopped without saying where it was listening")
}

/// Run the client program against a server, and give back what it printed and its exit code
async fn kv(addr: SocketAddr, args: &[&str]) -> (String, Option<i32>) {
    let output = Command::new(env!("CARGO_BIN_EXE_kv"))
        .arg("--addr")
        .arg(addr.to_string())
        .args(args)
        .output()
        .await
        .expect("kv did not start");
    let printed = String::from_utf8(output.stdout).unwrap();
    (printed.trim_end().to_string(), output.status.code())
}

#[tokio::test]
async fn a_session_against_the_server_that_was_built() {
    let server = Server::start(&log_for("session")).await;
    let mut client = server.client().await;
    assert_eq!(client.ping().await.unwrap(), Response::Pong);
    assert_eq!(
        client.set("greeting", "hello world").await.unwrap(),
        Response::Ok
    );
    assert_eq!(
        client.get("greeting").await.unwrap(),
        Response::Value("hello world".to_string())
    );
    assert_eq!(client.quit().await.unwrap(), Response::Bye);
    assert!(server.stop().await.success(), "kvd did not exit 0");
}

#[tokio::test]
async fn what_was_set_outlives_the_server() {
    let log = log_for("restart");
    let first = Server::start(&log).await;
    assert_eq!(
        first.client().await.set("a", "1").await.unwrap(),
        Response::Ok
    );
    assert!(first.stop().await.success(), "kvd did not exit 0");
    let second = Server::start(&log).await;
    assert_eq!(
        second.client().await.get("a").await.unwrap(),
        Response::Value("1".to_string())
    );
    assert!(second.stop().await.success(), "kvd did not exit 0");
}

#[tokio::test]
async fn the_client_program_prints_the_answer_and_says_how_it_went() {
    let server = Server::start(&log_for("program")).await;
    assert_eq!(
        kv(server.addr, &["set", "greeting", "hello", "world"]).await,
        ("OK".to_string(), Some(0))
    );
    assert_eq!(
        kv(server.addr, &["get", "greeting"]).await,
        ("VALUE hello world".to_string(), Some(0))
    );
    assert_eq!(
        kv(server.addr, &["count"]).await,
        ("COUNT 1".to_string(), Some(0))
    );
    assert_eq!(
        kv(server.addr, &["get", &"k".repeat(65)]).await,
        ("ERR a key is 1 to 64 bytes, not 65".to_string(), Some(1))
    );
    assert!(server.stop().await.success(), "kvd did not exit 0");
}
```

- `tests/end_to_end.rs` is a crate of its own. It depends on `kvd` the way anybody else would, so it can only touch what is public — which makes it a second opinion on the API, for free. Everything in it that is a helper is a helper because the tests needed it, not because the library wanted it.
- `env!("CARGO_BIN_EXE_kvd")` is the piece that makes this possible: for an integration test, cargo sets an environment variable per binary in the package, holding the path to the one it just built. No `cargo build` inside a test, no guessing at a target directory, no hoping the right thing is on the PATH.
- `--addr 127.0.0.1:0` and reading the server's own log is the whole of the port problem. Asking the operating system for a port and then telling the test is reliable; picking a number is a race with every other test and every other program on the machine, and binding a port to find a free one and then dropping it is the same race with extra steps.
- `kill_on_drop(true)` is the safety net rather than the plan: a test that panics halfway leaves no server behind. The plan is `stop`, and it is the only way to find out whether lesson 5's work is real.
- `Child::kill` sends `SIGKILL`, which is the one signal the server cannot handle — so a test about stopping cleanly has to send `SIGTERM` itself. That is either a dependency on `libc` for one call behind an `unsafe` block, or the program every Unix already has. This test shells out to `kill`, and asserts on the exit status that comes back, which is the thing lesson 5 promised and nothing has checked until now.
- `what_was_set_outlives_the_server` is the test that could not be written before this file existed. It sets a key, stops the server for real, starts another one on the same log, and reads the key back. No unit test can do that, because the thing under test is a process ending.
- The last test runs the other binary and asserts on what it printed and the code it exited with, refusal included. Between them, the three tests touch both programs, the socket, the log, the signal and the exit status: everything that is true only when the thing that ships is the thing being run.
- `PATIENCE` is ten seconds here against the server tests' five. A test that waits for a process to start deserves more rope than one that waits for a task to be polled.

## The whole suite

```console runnable
$ cargo test 2>&1 | grep -E 'Running|Doc-tests|^running|^test result|^all doctests'
     Running unittests src/lib.rs (target/debug/deps/kvd-ea37d1eefcc423ec)
running 48 tests
test result: ok. 48 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.29s
     Running unittests src/bin/kv.rs (target/debug/deps/kv-2c9b9768a8155502)
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running unittests src/main.rs (target/debug/deps/kvd-2c7aeaa6761d5656)
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
     Running tests/end_to_end.rs (target/debug/deps/end_to_end-c586a5e7a9455a22)
running 3 tests
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
   Doc-tests kvd
running 2 tests
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.44s; merged doctests compilation took 0.43s
$ cargo test --test end_to_end 2>&1 | grep -E '^test |^running|^test result'
running 3 tests
test a_session_against_the_server_that_was_built ... ok
test the_client_program_prints_the_answer_and_says_how_it_went ... ok
test what_was_set_outlives_the_server ... ok
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
$ cargo test --lib client:: 2>&1 | grep -E '^test client'
test client::tests::a_line_that_isnt_an_answer_at_all ... ok
test client::tests::a_refusal_is_an_answer_and_not_an_error ... ok
test client::tests::a_server_that_hangs_up_without_answering ... ok
test client::tests::a_session_through_the_client ... ok
```

- Five test binaries, and `cargo test` runs all of them: the library's 48 unit tests, the two programs with none, the integration crate's 3, and the 2 doc tests. The programs have no tests of their own because there is nothing in them that the integration tests do not run, and nothing that would be easier to check from the inside.
- The whole suite, processes and all, is still well under a second — which is the real reason it gets run. A suite that takes a minute gets run before a commit; a suite that takes a quarter of a second gets run before a thought.
- Naming matters more here than anywhere: in a year, a line that says a session against the server that was built is a line that tells you what broke without you opening the file.

## `kv` by hand

```console runnable
$ cargo build -q && echo built
built
$ ls target/debug/kv target/debug/kvd
target/debug/kv
target/debug/kvd
$ ./target/debug/kvd > /var/tmp/kvd7.log 2>&1 &
$ ./target/debug/kv ping; echo "kv exited $?"
PONG
kv exited 0
$ ./target/debug/kv set greeting hello world; echo "kv exited $?"
OK
kv exited 0
$ ./target/debug/kv get greeting; echo "kv exited $?"
VALUE hello world
kv exited 0
$ ./target/debug/kv count
COUNT 1
$ ./target/debug/kv del greeting; ./target/debug/kv get greeting
OK
NIL
$ ./target/debug/kv get $(python3 -c 'print("k" * 65)'); echo "kv exited $?"
ERR a key is 1 to 64 bytes, not 65
kv exited 1
$ ./target/debug/kv --addr 127.0.0.1:9 ping; echo "kv exited $?"
kv: 127.0.0.1:9: Connection refused (os error 111)
kv exited 2
$ ./target/debug/kv --help
A client for a kvd server

Usage: kv [OPTIONS] <COMMAND>

Commands:
  ping   Ask whether the server is there
  get    What a key holds
  set    Give a key a value, which may be several words
  del    Take a key away
  count  How many keys there are
  help   Print this message or the help of the given subcommand(s)

Options:
      --addr <ADDR>  The server to talk to [default: 127.0.0.1:8080]
  -h, --help         Print help
  -V, --version      Print version
$ kill -TERM $kvd; wait $kvd; echo "kvd exited $?"
kvd exited 0
$ cat /var/tmp/kvd7.log
2026-10-16T15:26:49.670829Z  INFO kvd: replayed the log applied=0 skipped=0 log=kvd.log
2026-10-16T15:26:49.670965Z  INFO kvd: listening addr=127.0.0.1:8080 version="0.1.0" connections=128 idle=300s
2026-10-16T15:26:49.706245Z  INFO kvd: shutting down signal="terminate"
2026-10-16T15:26:49.706325Z  INFO kvd::server: waiting for the connections still in flight grace=10s
2026-10-16T15:26:49.706345Z  INFO kvd::server: every connection is finished
2026-10-16T15:26:49.706371Z  INFO kvd: stopped
```

- The same session as the first lesson's `nc`, with the protocol's words now in the program's own subcommands: no newlines to remember, no reading an `ERR` off the screen, and an exit code at each step.
- `kv get` with a 65-byte key prints the server's refusal and exits 1 — the answer the key-length rule from lesson 1 has been giving all along, now in a form a shell can branch on.
- A server that isn't there is a different thing again: nothing on standard output, the operating system's own words on standard error, and exit 2.
- `--help` is clap's, from the doc comments on the subcommands — the help text and the documentation are the same text, which is why they cannot disagree.
- And the server, stopped with a terminate, logs the four lines lesson 5 built and exits 0.

## Where the capstone ended up

```console runnable
$ cargo clippy -q --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs src/bin/*.rs tests/*.rs Cargo.toml
  207 src/client.rs
  181 src/codec.rs
   15 src/lib.rs
  198 src/log.rs
  115 src/main.rs
  387 src/proto.rs
  358 src/server.rs
  144 src/service.rs
  106 src/store.rs
   85 src/bin/kv.rs
  162 tests/end_to_end.rs
   16 Cargo.toml
 1974 total
```

- Just under two thousand lines, no warnings from clippy with warnings as errors, rustfmt agreeing, 53 tests.
- Six lessons: a protocol with its frames, a store behind a service, a write-ahead log that replays on start, a cap and two timeouts, an orderly stop with tracing, and a client with the tests that drive the real thing. Nothing in it is a toy except the data structure in the middle, and swapping that for something on disk would not change a line of the server.
- The exam next, and it is the capstone's own: a change to make, a test to write, and a reason to give for both.
## Check yourself

```quiz
id: strict-answers
question: "`Request::parse` reads its command word without case, and `Response::parse` does not. Why the difference?"
options:
  - text: "Requests are typed by people, and answers are written by this crate — so accepting a loose answer would hide the crate's own bugs instead of reporting them"
    correct: true
  - text: "Case-insensitive matching is slower, and the client is the side that cares about speed"
    why: "One `to_ascii_uppercase` on a word of at most five letters is nothing. The reason is about what the leniency would be hiding."
  - text: "The protocol's answers are defined as uppercase and its requests are not, so the parsers only follow the spec"
    why: "The spec writes both in uppercase. The requests are read loosely as a kindness to whoever is typing them, which the answers do not need."
explain: "Be forgiving at the edge where humans are, and strict at the edge where your own code is. A client that quietly accepted a lowercase answer would turn a server bug into a mystery."
```

```quiz
id: the-refusal
question: "`client.get` on a key that is too long gives `Ok(Response::Err(..))` rather than `Err(ClientError::..)`. What would be lost by making a refusal an error?"
options:
  - text: "The difference between a server that answered and a server that didn't — and with it the ability to carry on using the connection, which a refusal leaves open"
    correct: true
  - text: "Nothing, as long as `ClientError` keeps the message: either way the caller learns what went wrong"
    why: "The message survives, and the category does not. A caller that retries on a connection failure would then retry a request the server will refuse for ever."
  - text: "The `?` operator, which cannot be used on a `Response`"
    why: "`?` works on the `Result` either way. The question is what belongs on which side of it."
explain: "`ERR` is the protocol working. Three things are the protocol not working: a broken connection, a closed one, and a line that isn't an answer — which is exactly the three variants `ClientError` has."
```

```quiz
id: lines-codec
question: "The client uses `tokio-util`'s `LinesCodec` while the server has a codec of its own. What does the server's codec do that the general one cannot?"
options:
  - text: "It carries a line that didn't parse through as an `Item` the server can answer, and it refuses a line over its own limit with its own error — a decoder for a protocol, not for lines"
    correct: true
  - text: "It is faster, because it avoids allocating a `String` per line"
    why: "Both split a buffer and hand over owned data. The difference is in what the item means."
  - text: "`LinesCodec` cannot be used over a `TcpStream`, only over a file"
    why: "It is a `Decoder` like any other and works on anything framed. The client proves it."
explain: "Reach for the general codec when lines are all you need, and write one when the frame has rules. The client needed lines; the server needed a protocol."
```

```quiz
id: read-then-close
question: "The stand-in server in the client's tests reads the request before it closes, although it does nothing with it. Why does that read have to be there?"
options:
  - text: "A socket closed with bytes still unread sends a reset, which the client would see as a connection error instead of the clean end-of-file the test is about"
    correct: true
  - text: "Without it the client's `send` would block for ever, because nothing is draining the socket"
    why: "One short line fits in the kernel's buffers many times over; the send completes either way. What the unread bytes change is what the close sends."
  - text: "`accept` does not finish until the first read, so the client would never be connected"
    why: "The connection is established by the kernel before `accept` returns it. The test's client is connected whether anybody reads or not."
explain: "This is the lesson-4 fact about resets, used on purpose: the read is what makes the test certain rather than usually right."
```

```quiz
id: dev-features
question: "The manifest now has `tokio` twice: in `[dependencies]` without `process`, and in `[dev-dependencies]` with it. What does the second entry buy?"
options:
  - text: "The tests can spawn processes while the binary that ships is built without that code, because features a dev-dependency turns on are not unified into a normal build"
    correct: true
  - text: "Nothing — cargo unions the features of both entries, so the binary gets `process` too"
    why: "That was the old resolver's behaviour, and the tree with the dev edges left out shows it is not this one's. Edition 2024 selects a resolver that keeps them apart."
  - text: "It pins a second copy of `tokio` for the tests, so a test can use a different version from the library"
    why: "One version is resolved for the whole graph. It is the feature set that differs, not the version."
explain: "When something is needed only by the tests, say so in the manifest. A feature added to the normal dependency to make a test compile is a feature every user of the binary carries for ever."
```

```quiz
id: the-built-binary
question: "`Server::start` runs `env!(\"CARGO_BIN_EXE_kvd\")` and passes `--addr 127.0.0.1:0`, then reads the child's own log to learn the port. What does each half avoid?"
options:
  - text: "The first avoids guessing where the build put the binary, and the second avoids a port number that another test, or another program, may already be using"
    correct: true
  - text: "The first avoids rebuilding the binary inside the test, and the second avoids the server needing an address argument at all"
    why: "Cargo builds the binaries for an integration test either way; the variable only says where they are. And the server is told an address — port zero is a request for whichever one is free."
  - text: "Both are about speed: starting a prebuilt binary is faster, and port zero skips the bind retry loop"
    why: "Neither is about speed. Both are about a test that cannot be made to fail by something else on the machine."
explain: "Asking the operating system for a port and then being told which one is the only version of this with no race in it. Picking a number, or binding one and dropping it, both leave a window."
```
## Your turn

```task
id: the-answers
title: Read what the server says
goal: |
  `~/lab/kvd` has both ends of the protocol, the client, the `kv` program and the tests that run them — except that `Response::parse` is a `todo!`, so everything that reads an answer panics: six tests in the library, all three integration tests, and the doc test on `parse` itself. Write it, without changing the tests.

  - Every answer the server can send parses back from the line the server would write for it.
  - `BadResponse` says which of the four ways a line isn't an answer, and `bare` and `taking` are already there to be used.
  - A word is an answer only in the case the server writes it, and a word with something after it that shouldn't be there is a shape error rather than a word with something ignored after it.
  - A line that arrived with a carriage return still parses.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no argument and no helper left unused.
hints:
  - "`line.split_once(' ').unwrap_or((line, \"\"))` is the same first move `Request::parse` makes: the word, and whatever follows it."
  - "`bare` is for the four answers that are a word on their own, and `taking` for the two that carry the rest of the line."
  - "`taking` gives a `Result<String, _>`, so `.map(Response::Value)` turns it into the answer: a variant with one field is a function."
  - "`COUNT` is the only answer with a number in it, and `rest.parse()` is where it can fail — `BadResponse::Count` is waiting for the text that wasn't one."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_answer_todo
checks:
  - name: the tests are as they were, and the whole suite passes
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn every_answer_parses_back_from_its_own_line' src/proto.rs && grep -q 'fn what_isnt_an_answer_says_why' src/proto.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kva.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kva.test)"
      grep -c -E '^test result: ok\. (48|3|2) passed' /var/tmp/kva.test
    expect: |
      the tests are there
      tests pass
      3
    timeout: 300
  - name: the answers parse, and strictly
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo test --offline --lib proto:: > /var/tmp/kva.proto 2>&1
      grep -c -E '^test proto::tests::(every_answer_parses_back_from_its_own_line|what_isnt_an_answer_says_why|an_answer_that_arrived_with_a_carriage_return) \.\.\. ok$' /var/tmp/kva.proto
      cargo test --offline --doc > /var/tmp/kva.doc 2>&1 && echo "the doc tests pass" || echo "a doc test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kva.doc)"
    expect: |
      3
      the doc tests pass
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kva.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kva.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/proto.rs"
  t = open(p).read()
  head = "    pub fn parse(line: &str) -> Result<Response, BadResponse> {"
  start = t.index(head)
  end = t.index("\n    }\n}\n", start)
  lines = [
      head,
      "        let line = line.trim_end_matches('\\r');",
      "        if line.is_empty() {",
      "            return Err(BadResponse::Empty);",
      "        }",
      '        let (word, rest) = line.split_once(\' \').unwrap_or((line, ""));',
      "        match word {",
      '            "PONG" => bare(rest, Response::Pong, "PONG"),',
      '            "OK" => bare(rest, Response::Ok, "OK"),',
      '            "NIL" => bare(rest, Response::Nil, "NIL"),',
      '            "BYE" => bare(rest, Response::Bye, "BYE"),',
      '            "VALUE" => taking(rest, "VALUE VALUE").map(Response::Value),',
      '            "ERR" => taking(rest, "ERR MESSAGE").map(Response::Err),',
      '            "COUNT" => match rest.parse() {',
      "                Ok(count) => Ok(Response::Count(count)),",
      "                Err(_) => Err(BadResponse::Count(rest.to_string())),",
      "            },",
      "            _ => Err(BadResponse::Unknown(word.to_string())),",
      "        }",
  ]
  t = t[:start] + "\n".join(lines) + t[end:]
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-call
title: One request, one answer
goal: |
  `~/lab/kvd` has the strict answer parser, the `Client` with its connect and all its sugar, the `kv` program and the integration tests — except that `Client::call` is a `todo!`, so forty-four of the library's forty-eight tests pass, the four that talk through the client do not, and `kv` panics the moment it is asked anything. Write it, without changing the tests.

  - One request goes out, and the one answer comes back as a `Response`.
  - A server that refuses has answered: `ERR` comes back as `Ok`, and the connection is still good for the next request.
  - A line that isn't an answer is `ClientError::Bad`; a connection that closed with nothing said is `ClientError::Closed`.
  - The two `From` impls are written already, so `?` is all the converting this needs.
  - `cargo clippy --all-targets -- -D warnings` stays clean, which also means no import left unused.
hints:
  - "`self.frames.send(request.to_string()).await?` is the whole of the sending: `LinesCodec` takes anything that is `AsRef<str>` and adds the newline."
  - "`self.frames.next().await` gives an `Option` of a `Result`, and the `Option` is whether the server said anything at all."
  - "`Response::parse(&line?)?` is both conversions in one expression: the codec's error and the bad answer each have a `From`."
  - "Nothing in here should look at which answer came back. The test that says so is the one that keeps using the connection after a refusal."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_call_todo
checks:
  - name: the tests are as they were, and the whole suite passes
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_refusal_is_an_answer_and_not_an_error' src/client.rs && grep -q 'fn a_server_that_hangs_up_without_answering' src/client.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kvc.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kvc.test)"
      grep -c -E '^test result: ok\. (48|3|2) passed' /var/tmp/kvc.test
    expect: |
      the tests are there
      tests pass
      3
    timeout: 300
  - name: the client's own four tests pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo test --offline --lib client:: > /var/tmp/kvc.client 2>&1
      grep -c -E '^test client::tests::.* \.\.\. ok$' /var/tmp/kvc.client
    expect: "4"
    timeout: 300
  - name: the program speaks to a server that is really running
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kvc.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kvc.err)"; exit 0; }
      rm -f /var/tmp/kvc.out /var/tmp/kvc.log
      : > /var/tmp/kvc.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kvc.log > /var/tmp/kvc.out 2>&1 &
      pid=$!
      i=0
      until grep -q listening /var/tmp/kvc.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kvc.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening addr=127.0.0.1:\([0-9]*\).*/\1/p' /var/tmp/kvc.out)
      [ -n "$port" ] || { echo "the listening line did not say which port"; cat /var/tmp/kvc.out; kill $pid; exit 0; }
      ./target/debug/kv --addr "127.0.0.1:$port" ping; echo "kv exited $?"
      ./target/debug/kv --addr "127.0.0.1:$port" set greeting hello world > /dev/null
      ./target/debug/kv --addr "127.0.0.1:$port" get greeting
      ./target/debug/kv --addr "127.0.0.1:$port" get kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk; echo "kv exited $?"
      kill -TERM $pid
    expect: |
      PONG
      kv exited 0
      VALUE hello world
      ERR a key is 1 to 64 bytes, not 65
      kv exited 1
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kvc.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kvc.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/client.rs"
  t = open(p).read()
  head = "    pub async fn call(&mut self, request: Request) -> Result<Response, ClientError> {"
  start = t.index(head)
  end = t.index("\n    }\n", start)
  lines = [
      head,
      "        self.frames.send(request.to_string()).await?;",
      "        match self.frames.next().await {",
      "            Some(line) => Ok(Response::parse(&line?)?),",
      "            None => Err(ClientError::Closed),",
      "        }",
  ]
  t = t[:start] + "\n".join(lines) + t[end:]
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
