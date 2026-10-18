---
id: protocol-and-framing
title: "Protocol and framing"
summary: "The spec of this capstone is `kvd`: a key-value server that speaks a line protocol over TCP, appends every change to a log, and shuts down without losing one. This lesson is its protocol. The request and response types, whose `Display` is the wire format; a `parse` that turns a line into a request or says why it isn't one; and a `tokio_util` codec whose decoder cuts a stream of bytes into lines, with the 4 KiB cap, the frame split across two reads and the line that isn't UTF-8 each pinned by a test — before a socket exists anywhere in the project."
minutes: 55
objectives:
  - "Read a service's spec and settle its protocol before any I/O is written"
  - "Model requests and responses as enums whose `Display` is the wire format"
  - "Separate a line the server answers with an error from a stream it has to hang up on"
  - "Implement `Decoder` and `Encoder` over a `BytesMut`, and cap a line before it ends"
  - "Test a codec by hand, a chunk at a time, with no socket and no runtime"
sources:
  - title: "Tokio: Framing"
    url: https://tokio.rs/tokio/tutorial/framing
  - title: "Crate tokio_util: codec"
    url: https://docs.rs/tokio-util/latest/tokio_util/codec/index.html
  - title: "tokio_util::codec::Decoder"
    url: https://docs.rs/tokio-util/latest/tokio_util/codec/trait.Decoder.html
  - title: "tokio_util::codec::Encoder"
    url: https://docs.rs/tokio-util/latest/tokio_util/codec/trait.Encoder.html
  - title: "Crate bytes: BytesMut"
    url: https://docs.rs/bytes/latest/bytes/struct.BytesMut.html
  - title: "std::str::from_utf8"
    url: https://doc.rust-lang.org/std/str/fn.from_utf8.html
  - title: "str::split_once"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split_once
---
## The spec

[[capstone-cli]] built the one kind of program: it starts, reads files, prints and exits. This capstone builds the other: a program that starts and is still there tomorrow, holding state for clients that come and go. The spec below is the whole module — six lessons, a piece of it each, with the tests that prove the piece.

`kvd` is a key-value server. It holds strings in memory, keyed by strings, and answers a line protocol over TCP. One client or a hundred, each on a connection of its own, all reading and writing the same store.

The protocol is text: one request a line, one response a line, UTF-8, ending in a newline. Six commands:

| Request | Answer |
| --- | --- |
| `PING` | `PONG` |
| `SET KEY VALUE` | `OK` |
| `GET KEY` | `VALUE VALUE`, or `NIL` if the key isn't there |
| `DEL KEY` | `OK`, or `NIL` if the key wasn't there |
| `COUNT` | `COUNT N`, how many keys there are |
| `QUIT` | `BYE`, and the server closes the connection |

- The command word is read without its case, so `ping` and `PING` are one request. Keys and values are not: they are the bytes the client sent.
- A key is 1 to 64 bytes with no space in it. A value is at least one byte and may have spaces: `SET greeting hello world` gives `greeting` the value `hello world`. Neither can hold a newline, because the newline is where the line ended.
- A line the server can make nothing of is answered `ERR MESSAGE`, and the connection goes on: an unknown command, a command with the wrong arguments, a key that is too long, an empty line. The client is wrong about that line, not about the protocol.
- A request line over 4096 bytes, or one that isn't UTF-8, is a different thing: the server says so and closes the connection. A client that can't frame its lines can't be answered.

The store is in memory, shared by every connection. The log is how it survives: every `SET` and `DEL` is appended to a log file, as the request line that made it, and the log is replayed on start. A change the server answered `OK` is on disk before the answer goes out, so a restart loses nothing it promised.

The limits are a cap on how many connections are served at once, 128 by default, and a timeout on a connection that says nothing, 300 seconds by default. The shutdown is on ctrl-c or `SIGTERM`: stop accepting, let the requests in flight finish, flush the log, exit 0 — and if a connection won't end, give up on it after a grace period rather than hang forever. The output is `tracing`: a span for each connection, an event for each command, and `RUST_LOG` to choose how much of it to print.

`kvd --addr 127.0.0.1:8080` is the default, and loopback is the default on purpose: a store with no authentication in front of it has no business on an address the rest of the network can reach. `kv` is the second binary, the client, so that `kv set greeting hello world` and `kv get greeting` are a session without a telnet in sight.

And then the tests, which are why it is written in this order: unit tests for the protocol and the store, and integration tests that start a real server on a port the operating system picked and talk to it over a socket.

## What the six lessons do

- **This one** is the protocol: the types, the parsing, the framing, and no I/O at all.
- **The server core** adds the runtime: a listener, a task for each connection, and the store behind a lock.
- **Persistence** adds the log, and the replay that rebuilds the store from it.
- **Concurrency and limits** adds the cap on connections and the timeouts, and what a client is told when it reaches one.
- **Shutdown and observability** adds the signals, the graceful drain and the tracing.
- **The client and the integration tests** adds the second binary and the tests that run a real server.

Each lesson's tasks are a piece the lesson left out, and nothing is thrown away: the file a lesson ends with is the file the next one opens.

## The project

```console runnable
$ cargo new kvd
    Creating binary (application) `kvd` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add bytes
    Updating crates.io index
      Adding bytes v1.12.1 to dependencies
             Features:
             + std
             - extra-platforms
             - serde
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cargo add tokio-util -F codec
    Updating crates.io index
      Adding tokio-util v0.7.20 to dependencies
             Features:
             + codec
             + libc
             - __docs_rs
             - compat
             - full
             - futures-io
             - futures-util
             - hashbrown
             - io
             - io-util
             - join-map
             - net
             - rt
             - slab
             - time
             - tracing
    Updating crates.io index
     Locking 6 packages to highest Rust 1.99.0 compatible versions
      Adding futures-core v0.3.34
      Adding futures-sink v0.3.34
      Adding libc v0.2.190
      Adding pin-project-lite v0.2.17
      Adding tokio v1.53.3
      Adding tokio-util v0.7.20
$ cat Cargo.toml
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
tokio-util = { version = "0.7.20", features = ["codec"] }
```

- `cargo new kvd` makes a binary package, and the service will be a library with a thin binary on top, for the reason [[capstone-cli]] gave: everything that can be tested without starting a process should be.
- `bytes` is the buffer crate: `BytesMut` is a growable byte buffer that can give away its front without copying, which is what a decoder does to a stream all day. 1.12.1 with the `std` feature on and `serde` off.
- `tokio-util` is tokio's workshop of pieces that aren't in tokio itself, and `-F codec` is the one this lesson wants. The feature list is what `codec` turned on — itself and `libc` — against the fourteen it left off, and `io`, `net`, `rt` and `time` are the ones later lessons will have reason to look at.
- Six packages locked for one dependency: `tokio` and the `futures-core`, `futures-sink`, `pin-project-lite` and `libc` that tokio and the codec want. `cargo add` prints the whole list, because a dependency is never only itself.
- The highest Rust 1.99.0 compatible version: cargo reads each candidate's `rust-version` and won't lock one the installed toolchain couldn't build. The `rust-version` written into a manifest in [[capstone-cli]] is the other end of that conversation.
- `tokio` is in the tree and nothing uses it yet. `Decoder` and `Encoder` are plain synchronous traits — given these bytes, where does a frame end — so the protocol can be written, tested and finished before the runtime appears. This whole lesson is `cargo test` and no `async` anywhere.

## The library and the thin binary

```console runnable
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: this lesson writes the protocol, and the ones after it the
//! store, the log, the limits and the shutdown. `src/main.rs` only reads arguments and starts it.
#![warn(missing_docs)]

pub mod codec;
pub mod proto;
$ cat src/main.rs
//! The `kvd` server: for now it says who it is, and the next lesson makes it listen.

fn main() {
    println!("kvd {}", env!("CARGO_PKG_VERSION"));
}
$ cargo run -q
kvd 0.1.0
```

- `src/lib.rs` is the crate's front page and nothing else: the documentation, the lint, and the two modules. `#![warn(missing_docs)]` is the lint that made every item below carry a doc comment, which [[api-design]] argues for and [[capstone-cli]]'s library had.
- `src/main.rs` prints the version and ends. The next lesson gives it arguments and a listener; this one leaves it as proof that the package builds and runs.
- `src/proto.rs` and `src/codec.rs` already exist, holding one `//!` line each. A `pub mod` whose file isn't there is error E0583, and a module that only says what it is for is a reasonable thing to commit: the file is the plan.

## The words

```console runnable
$ cat src/proto.rs
//! The words of the protocol: what a client can ask for, what the server answers, and what it
//! says about a line that asks for nothing it knows.

use std::{error::Error, fmt};

/// The longest key the server takes, in bytes
pub const MAX_KEY: usize = 64;

/// What a client asks for, one request a line
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Request {
    /// `PING`: is the server there
    Ping,
    /// `GET KEY`: what a key holds
    Get(String),
    /// `SET KEY VALUE`: give a key this value, which may have spaces in it
    Set(String, String),
    /// `DEL KEY`: take a key away
    Del(String),
    /// `COUNT`: how many keys there are
    Count,
    /// `QUIT`: the client is done
    Quit,
}

/// What the server answers, one response a line
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Response {
    /// `PONG`, for a `PING`
    Pong,
    /// `OK`, for a `SET`, and for a `DEL` that found the key
    Ok,
    /// `VALUE VALUE`, for a `GET` that found the key
    Value(String),
    /// `NIL`, for a `GET` or a `DEL` whose key isn't there
    Nil,
    /// `COUNT N`, for a `COUNT`
    Count(usize),
    /// `BYE`, for a `QUIT`: the last line of the connection
    Bye,
    /// `ERR MESSAGE`, for a line the server can make nothing of
    Err(String),
}

/// A line that asks for nothing the server knows: it answers `ERR` and reads the next one
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BadRequest {
    /// The line had nothing on it
    Empty,
    /// The first word isn't a command
    Unknown(String),
    /// The command is one, and this isn't the shape it takes
    Arity(&'static str),
    /// The key is empty or longer than `MAX_KEY`, with its length in bytes
    Key(usize),
}

impl fmt::Display for Request {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Request::Ping => write!(f, "PING"),
            Request::Get(key) => write!(f, "GET {key}"),
            Request::Set(key, value) => write!(f, "SET {key} {value}"),
            Request::Del(key) => write!(f, "DEL {key}"),
            Request::Count => write!(f, "COUNT"),
            Request::Quit => write!(f, "QUIT"),
        }
    }
}

impl fmt::Display for Response {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Response::Pong => write!(f, "PONG"),
            Response::Ok => write!(f, "OK"),
            Response::Value(value) => write!(f, "VALUE {value}"),
            Response::Nil => write!(f, "NIL"),
            Response::Count(count) => write!(f, "COUNT {count}"),
            Response::Bye => write!(f, "BYE"),
            Response::Err(message) => write!(f, "ERR {message}"),
        }
    }
}

impl fmt::Display for BadRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            BadRequest::Empty => write!(f, "empty request"),
            BadRequest::Unknown(word) => write!(f, "unknown command {word:?}"),
            BadRequest::Arity(takes) => write!(f, "expected {takes}"),
            BadRequest::Key(size) => write!(f, "a key is 1 to {MAX_KEY} bytes, not {size}"),
        }
    }
}

impl Error for BadRequest {}

/// The key `rest` holds, if it is one key and nothing else
fn key(rest: &str, takes: &'static str) -> Result<String, BadRequest> {
    if rest.is_empty() || rest.contains(' ') {
        return Err(BadRequest::Arity(takes));
    }
    if rest.len() > MAX_KEY {
        return Err(BadRequest::Key(rest.len()));
    }
    Ok(rest.to_string())
}

impl Request {
    /// The request a line asks for, or why it isn't one
    ///
    /// The command word is read without its case, and a trailing carriage return is dropped, so a
    /// client that ends its lines with CRLF is understood.
    ///
    /// ```
    /// use kvd::proto::Request;
    ///
    /// assert_eq!(Request::parse("get a"), Ok(Request::Get("a".to_string())));
    /// assert_eq!(
    ///     Request::parse("SET a hello world"),
    ///     Ok(Request::Set("a".to_string(), "hello world".to_string()))
    /// );
    /// assert_eq!(Request::parse("GET").unwrap_err().to_string(), "expected GET KEY");
    /// ```
    pub fn parse(line: &str) -> Result<Request, BadRequest> {
        let line = line.trim_end_matches('\r');
        if line.is_empty() {
            return Err(BadRequest::Empty);
        }
        let (word, rest) = line.split_once(' ').unwrap_or((line, ""));
        match word.to_ascii_uppercase().as_str() {
            "PING" if rest.is_empty() => Ok(Request::Ping),
            "PING" => Err(BadRequest::Arity("PING")),
            "COUNT" if rest.is_empty() => Ok(Request::Count),
            "COUNT" => Err(BadRequest::Arity("COUNT")),
            "QUIT" if rest.is_empty() => Ok(Request::Quit),
            "QUIT" => Err(BadRequest::Arity("QUIT")),
            "GET" => Ok(Request::Get(key(rest, "GET KEY")?)),
            "DEL" => Ok(Request::Del(key(rest, "DEL KEY")?)),
            "SET" => match rest.split_once(' ') {
                Some((_, "")) => Err(BadRequest::Arity("SET KEY VALUE")),
                Some((name, value)) => {
                    Ok(Request::Set(key(name, "SET KEY VALUE")?, value.to_string()))
                }
                None => Err(BadRequest::Arity("SET KEY VALUE")),
            },
            _ => Err(BadRequest::Unknown(word.to_string())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{BadRequest, Request, Response};

    #[test]
    fn the_commands_that_take_nothing() {
        assert_eq!(Request::parse("PING"), Ok(Request::Ping));
        assert_eq!(Request::parse("COUNT"), Ok(Request::Count));
        assert_eq!(Request::parse("QUIT"), Ok(Request::Quit));
        assert_eq!(Request::parse("PING now"), Err(BadRequest::Arity("PING")));
    }

    #[test]
    fn a_key_and_a_value() {
        assert_eq!(Request::parse("GET a"), Ok(Request::Get("a".to_string())));
        assert_eq!(Request::parse("DEL a"), Ok(Request::Del("a".to_string())));
        assert_eq!(
            Request::parse("SET greeting hello world"),
            Ok(Request::Set(
                "greeting".to_string(),
                "hello world".to_string()
            ))
        );
    }

    #[test]
    fn the_command_word_without_its_case() {
        assert_eq!(Request::parse("ping"), Ok(Request::Ping));
        assert_eq!(Request::parse("Get a"), Ok(Request::Get("a".to_string())));
    }

    #[test]
    fn a_line_a_client_ended_with_crlf() {
        assert_eq!(Request::parse("PING\r"), Ok(Request::Ping));
        assert_eq!(
            Request::parse("SET a 1\r"),
            Ok(Request::Set("a".to_string(), "1".to_string()))
        );
    }

    #[test]
    fn what_isnt_a_request_says_why() {
        let long = format!("GET {}", "k".repeat(65));
        let lines = ["", "NOPE a", "GET", "GET a b", "SET a", long.as_str()];
        let messages = lines.map(|line| Request::parse(line).unwrap_err().to_string());
        assert_eq!(
            messages,
            [
                "empty request",
                "unknown command \"NOPE\"",
                "expected GET KEY",
                "expected GET KEY",
                "expected SET KEY VALUE",
                "a key is 1 to 64 bytes, not 65",
            ]
        );
    }

    #[test]
    fn the_answers_are_lines() {
        let answers = [
            Response::Pong,
            Response::Ok,
            Response::Value("hello world".to_string()),
            Response::Nil,
            Response::Count(3),
            Response::Bye,
            Response::Err("empty request".to_string()),
        ];
        assert_eq!(
            answers.map(|answer| answer.to_string()),
            [
                "PONG",
                "OK",
                "VALUE hello world",
                "NIL",
                "COUNT 3",
                "BYE",
                "ERR empty request",
            ]
        );
    }

    #[test]
    fn a_request_prints_as_the_line_it_was_read_from() {
        for line in [
            "PING",
            "COUNT",
            "QUIT",
            "GET a",
            "DEL a",
            "SET a hello world",
        ] {
            assert_eq!(Request::parse(line).unwrap().to_string(), line);
        }
    }
}
```

- Three enums, and between them they are the protocol. `Request` is everything a client may ask for, `Response` everything the server may answer, `BadRequest` every way a line can fail to be a request. Each is a closed set, which is what makes the server's `match` in the next lesson exhaustive — [[enums-and-patterns]] on why that is worth more than a hash map of handlers.
- The `Display` impls are the wire format, and they are the only place it is written down. The log in lesson 3 appends `request.to_string()`, the client in lesson 6 writes the same line into a socket, and a test asserts that `parse` reads back what `Display` wrote. Change the format and one match arm changes with it.
- `Response::Value` and `Response::Count` carry what they print. `Response::Err(String)` carries the message, which is a `BadRequest`'s `Display` most of the time and the server's own words the rest.
- `BadRequest::Arity` holds the shape the command takes, not a sentence: one `&'static str` per command, and the sentence is in one `write!`. The error for `SET a` is the shape of a `SET`, which is more use to a client than being told the count was wrong.
- `impl Error for BadRequest {}` is empty on purpose. The trait needs `Debug` and `Display`, which are there, and `source` defaults to `None` because nothing is wrapped: this error is the bottom of its own stack. [[error-handling]] has the shapes that aren't.
- `key` is the spec's key rules in one function: not empty, no space in it, at most `MAX_KEY` bytes. `rest.len()` is bytes and not characters, as the spec says — a key of 30 emoji is 120 bytes and too long — and `contains` catches `GET a b`, which is a `GET` with two arguments and so not a `GET` at all.
- `parse` reads the line in the order the protocol is written. Drop a trailing carriage return, so a client that ends its lines with CRLF is understood. An empty line is `Empty` rather than an unknown command called nothing. Then `split_once(' ')` cuts the first word from the rest, and `unwrap_or((line, ""))` handles the line that is one word.
- `word.to_ascii_uppercase()` and not `to_uppercase`: the commands are ASCII, and Unicode case folding has opinions about letters that aren't — a dotless i uppercases to a different letter in Turkish locales, and a protocol that changed meaning with the locale would be a bug with a long tail.
- The arms for `PING`, `COUNT` and `QUIT` are doubled: one for the command alone, one for the command with something after it, which is an arity error rather than a different command. `GET` and `DEL` go through `key`. `SET` splits the rest once more, so the key is up to the first space and the value is everything after it, spaces and all.
- `Some((_, ""))` is the value that isn't there, in a pattern rather than a guard — clippy's `redundant_guards` asked for exactly that when the arm read `if value.is_empty()`, and it is the better line.
- `{word:?}` in `Unknown`'s `Display` quotes and escapes the word. An unknown command made of control characters comes back as escapes instead of going into the client's terminal as control characters, and the 4096-byte cap on a line is also the cap on how much of it can be quoted back.
- The doc comment on `parse` carries three examples, and they are a test: `cargo test` compiles and runs them, so the documentation can't drift from the parser.
- The tests are the spec's sentences, one test each: the commands that take nothing, a key and a value, the word without its case, a line a client ended with CRLF, and the six lines that aren't requests with the message each one gets. The last one asserts the messages themselves — a test on `Display` and on the parser at once, because the message is what a client sees.

## The tests the spec asked for

```console runnable
$ cargo test --lib proto:: 2>&1 | tail -n 12

running 7 tests
test proto::tests::a_line_a_client_ended_with_crlf ... ok
test proto::tests::a_key_and_a_value ... ok
test proto::tests::a_request_prints_as_the_line_it_was_read_from ... ok
test proto::tests::the_answers_are_lines ... ok
test proto::tests::the_command_word_without_its_case ... ok
test proto::tests::the_commands_that_take_nothing ... ok
test proto::tests::what_isnt_a_request_says_why ... ok

test result: ok. 7 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `cargo test --lib proto::` runs the tests in the library whose path starts with that, which is the seven in this module: a filter is a substring match on the test's full name, and `proto::` is how to say in this module and nowhere else.
- Seven tests over a file with no I/O in it, run in a hundredth of a second. The rest of the service will be harder to test than this; the protocol never will be, and that is the argument for having it alone in a file.

## The frames

```console runnable
$ cat src/codec.rs
//! The frames of the protocol: where one line ends, the next begins, and what a client may not do.

use crate::proto::{BadRequest, Request, Response};
use bytes::{BufMut, BytesMut};
use std::{error::Error, fmt, io, str};
use tokio_util::codec::{Decoder, Encoder};

/// The longest request line the server reads, in bytes, the newline not counted
pub const MAX_LINE: usize = 4096;

/// Request lines in, response lines out
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Codec;

/// Why a connection has to end: what came in isn't frames at all
#[derive(Debug)]
pub enum CodecError {
    /// A line went over `MAX_LINE` bytes before it ended, with what had arrived
    TooLong(usize),
    /// A line isn't UTF-8
    NotUtf8,
    /// Reading or writing the connection failed
    Io(io::Error),
}

impl fmt::Display for CodecError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            CodecError::TooLong(size) => {
                write!(f, "a request line is over {MAX_LINE} bytes: {size} so far")
            }
            CodecError::NotUtf8 => write!(f, "a request line is not utf-8"),
            CodecError::Io(e) => write!(f, "{e}"),
        }
    }
}

impl Error for CodecError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            CodecError::Io(e) => Some(e),
            _ => None,
        }
    }
}

impl From<io::Error> for CodecError {
    fn from(e: io::Error) -> CodecError {
        CodecError::Io(e)
    }
}

impl Decoder for Codec {
    /// A line that parsed, or one that didn't: both are the server's to answer
    type Item = Result<Request, BadRequest>;
    type Error = CodecError;

    fn decode(&mut self, src: &mut BytesMut) -> Result<Option<Self::Item>, CodecError> {
        match src.iter().position(|byte| *byte == b'\n') {
            Some(end) if end > MAX_LINE => Err(CodecError::TooLong(end)),
            Some(end) => {
                let frame = src.split_to(end + 1);
                let line = str::from_utf8(&frame[..end]).map_err(|_| CodecError::NotUtf8)?;
                Ok(Some(Request::parse(line)))
            }
            None if src.len() > MAX_LINE => Err(CodecError::TooLong(src.len())),
            None => Ok(None),
        }
    }
}

impl Encoder<Response> for Codec {
    type Error = CodecError;

    fn encode(&mut self, response: Response, dst: &mut BytesMut) -> Result<(), CodecError> {
        let line = response.to_string();
        dst.reserve(line.len() + 1);
        dst.put_slice(line.as_bytes());
        dst.put_u8(b'\n');
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{Codec, CodecError, MAX_LINE};
    use crate::proto::{BadRequest, Request, Response};
    use bytes::BytesMut;
    use tokio_util::codec::{Decoder, Encoder};

    fn buf(bytes: &[u8]) -> BytesMut {
        let mut buf = BytesMut::new();
        buf.extend_from_slice(bytes);
        buf
    }

    #[test]
    fn a_frame_is_a_line() {
        let mut bytes = buf(b"PING\nGET a\n");
        let mut codec = Codec;
        assert_eq!(codec.decode(&mut bytes).unwrap(), Some(Ok(Request::Ping)));
        assert_eq!(
            codec.decode(&mut bytes).unwrap(),
            Some(Ok(Request::Get("a".to_string())))
        );
        assert_eq!(codec.decode(&mut bytes).unwrap(), None);
        assert!(bytes.is_empty());
    }

    #[test]
    fn a_frame_split_across_two_reads() {
        let mut bytes = buf(b"SET greeting hel");
        assert_eq!(Codec.decode(&mut bytes).unwrap(), None);
        bytes.extend_from_slice(b"lo world\n");
        assert_eq!(
            Codec.decode(&mut bytes).unwrap(),
            Some(Ok(Request::Set(
                "greeting".to_string(),
                "hello world".to_string()
            )))
        );
    }

    #[test]
    fn a_line_that_isnt_a_request_is_a_frame_like_any_other() {
        let mut bytes = buf(b"NOPE\nPING\n");
        assert_eq!(
            Codec.decode(&mut bytes).unwrap(),
            Some(Err(BadRequest::Unknown("NOPE".to_string())))
        );
        assert_eq!(Codec.decode(&mut bytes).unwrap(), Some(Ok(Request::Ping)));
    }

    #[test]
    fn a_line_right_at_the_cap() {
        let value = "v".repeat(MAX_LINE - "SET k ".len());
        let mut bytes = buf(format!("SET k {value}\n").as_bytes());
        assert_eq!(
            Codec.decode(&mut bytes).unwrap(),
            Some(Ok(Request::Set("k".to_string(), value)))
        );
    }

    #[test]
    fn a_line_over_the_cap_that_did_end() {
        let mut bytes = buf(format!("SET k {}\n", "v".repeat(MAX_LINE)).as_bytes());
        assert!(Codec.decode(&mut bytes).is_err());
    }

    #[test]
    fn a_line_that_never_ends() {
        let mut bytes = buf(&vec![b'k'; MAX_LINE + 1]);
        let error = Codec.decode(&mut bytes).unwrap_err();
        assert!(matches!(error, CodecError::TooLong(4097)), "{error}");
        assert_eq!(
            error.to_string(),
            "a request line is over 4096 bytes: 4097 so far"
        );
    }

    #[test]
    fn a_line_that_isnt_utf8() {
        let mut bytes = buf(b"GET \xff\n");
        let error = Codec.decode(&mut bytes).unwrap_err();
        assert_eq!(error.to_string(), "a request line is not utf-8");
    }

    #[test]
    fn the_answers_go_out_as_lines() {
        let mut bytes = BytesMut::new();
        let mut codec = Codec;
        codec.encode(Response::Pong, &mut bytes).unwrap();
        codec
            .encode(Response::Value("hello world".to_string()), &mut bytes)
            .unwrap();
        codec
            .encode(Response::Err("empty request".to_string()), &mut bytes)
            .unwrap();
        assert_eq!(&bytes[..], b"PONG\nVALUE hello world\nERR empty request\n");
    }
}
```

- `MAX_LINE` is the spec's 4096, and it lives with the framing rather than with the words: the limit is about the stream, not about any request.
- `Codec` is a unit struct, because a line protocol's decoder has nothing to remember between frames. A length-delimited codec would hold the length it had read; this one re-reads the buffer each time and that is cheap enough.
- `type Item = Result<Request, BadRequest>` is the decision this lesson is about. There are two ways a client can be wrong, and the spec treats them differently: a line that framed but didn't parse is answered `ERR` and the connection goes on, so it is an item — the decoder's job was to find a line, and it found one. Bytes that aren't frames at all end the connection, so they are the decoder's error. Putting both in `Error` would have made the server hang up on a typo; putting both in `Item` would have made it keep reading a stream it can't frame.
- `decode` is handed everything that has arrived so far and returns one frame at most. `Ok(None)` means there isn't a whole one yet and to call again when more bytes come; `Ok(Some(…))` takes exactly one frame off the front, and `split_to(end + 1)` is what takes it — the line and its newline leave the buffer, the rest stays for the next call.
- The cap is checked in two arms. One for a newline that is there but further in than the cap allows, which is the line that did end and was too long. One for no newline at all with the buffer already over the cap, which is the one that matters: without it a client could send four gigabytes without a newline and the buffer would faithfully grow to hold all of it. A server with no cap on what it buffers has a memory limit set by whoever connects to it.
- `str::from_utf8` reads the frame's bytes, and the error it gives is dropped: it says where the bad byte was, which would be worth printing if this were a file. The connection is going away either way.
- `Encoder<Response>` is generic in the item, and that is why the client in lesson 6 can add `Encoder<Request>` to the same `Codec` and keep one description of the protocol. `reserve` then `put_slice` and `put_u8` writes the line and its newline into the buffer `Framed` will flush.
- `From<io::Error>` for `CodecError` is not politeness: `Decoder::Error: From<io::Error>` is a bound on the trait, because `Framed` has to turn a failed read into the codec's own error type. The trait asked, so the impl exists.
- The eight tests walk the stream: two frames in one buffer and the buffer empty after them, a frame split across two reads, a line that isn't a request arriving as an item with the next line still readable behind it, a line exactly at the cap, a line one byte over it that did end, a buffer over the cap with no end in sight, and a line that isn't UTF-8. The two error tests assert the messages, because an operator reading a log is the only user those have.

## All of it

```console runnable
$ cargo test 2>&1 | tail -n 22
test proto::tests::a_request_prints_as_the_line_it_was_read_from ... ok
test proto::tests::the_answers_are_lines ... ok
test proto::tests::the_command_word_without_its_case ... ok
test proto::tests::what_isnt_a_request_says_why ... ok
test proto::tests::the_commands_that_take_nothing ... ok

test result: ok. 15 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/kvd-28d78639468f7078)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests kvd

running 1 test
test src/proto.rs - proto::Request::parse (line 115) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.29s; merged doctests compilation took 0.29s
```

- Fifteen unit tests in the library and one doc test, and `src/main.rs` with no tests at all: a binary target gets its own test binary, and this one runs zero, which is what a thin `main` should have to say for itself.

## A chunk at a time

```console runnable
$ cat examples/frames.rs
//! Push bytes into the decoder, a chunk at a time, and print what comes out of it.

use bytes::BytesMut;
use kvd::codec::Codec;
use tokio_util::codec::Decoder;

fn main() {
    let mut codec = Codec;
    let mut bytes = BytesMut::new();
    for chunk in [
        "PING\nGET ",
        "a\nSET greeting hello wo",
        "rld\nNOPE\n",
        "COUNT",
    ] {
        println!("+ {chunk:?}");
        bytes.extend_from_slice(chunk.as_bytes());
        while let Some(frame) = codec.decode(&mut bytes).unwrap() {
            match frame {
                Ok(request) => println!("  {request:?}"),
                Err(bad) => println!("  ERR {bad}"),
            }
        }
        println!("  {} bytes left over", bytes.len());
    }
}
$ cargo run -q --example frames
+ "PING\nGET "
  Ping
  4 bytes left over
+ "a\nSET greeting hello wo"
  Get("a")
  21 bytes left over
+ "rld\nNOPE\n"
  Set("greeting", "hello world")
  ERR unknown command "NOPE"
  0 bytes left over
+ "COUNT"
  5 bytes left over
```

- The tests say what the decoder does; the example shows it. An `examples/` program is a target the library has to be usable from, as [[capstone-cli]] used one to try its library before it had a command, and it costs nothing to keep.
- Four chunks, as a socket might deliver them. The first carries `PING` and the start of a `GET`, so one request comes out and four bytes stay. The second finishes the `GET` and starts a `SET` in the middle of its value: 21 bytes left over, which is the `SET` so far. The third finishes the value and brings `NOPE` with it, so a `Set` and an `ERR` come out of the same chunk and the buffer is empty.
- The last chunk is `COUNT` with no newline. Nothing comes out and five bytes wait: a client that forgot the newline is a client the server is still waiting for, and the only thing that saves the server from waiting forever is the idle timeout in lesson 4.

The four chunks, the frames they yielded and the bytes they left behind, with the two kinds of refusal underneath:

```diagram line-framing
A byte stream cut into request lines: what each chunk yields, what waits for the next one, and which refusals end the connection.
```

## Clean

```console runnable
$ cargo clippy --all-targets -- -D warnings
    Checking pin-project-lite v0.2.17
    Checking libc v0.2.190
    Checking tokio v1.53.3
    Checking futures-sink v0.3.34
    Checking futures-core v0.3.34
    Checking bytes v1.12.1
    Checking tokio-util v0.7.20
    Checking kvd v0.1.0 (/home/learner/lab/kvd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.05s
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs examples/frames.rs Cargo.toml
  181 src/codec.rs
    8 src/lib.rs
    5 src/main.rs
  248 src/proto.rs
   26 examples/frames.rs
    8 Cargo.toml
  476 total
```

- Clippy with `-D warnings` over every target, including the tests and the example, and rustfmt agreeing. The project is 476 lines, of which 248 are the words, 181 the frames and 26 the example.
- There is no socket in it yet, no runtime, no `async`. Everything about the protocol is settled, every rule the spec stated is a test, and the next lesson gets to spend its whole length on tokio.

## Check yourself

```quiz
id: item-or-error
question: "Why is the decoder's `Item` a `Result<Request, BadRequest>` rather than `BadRequest` being the decoder's `Error`?"
options:
  - text: "Because the spec answers a line that didn't parse and goes on reading, and ends the connection only for bytes it can't frame: one is an item, the other is an error"
    correct: true
  - text: "Because `Decoder::Error` has to implement `From<io::Error>`, and `BadRequest` can't"
    why: "It could, with one more variant. The reason is what the server does next, not what the trait needs."
  - text: "Because a `Decoder` may only fail once, so recoverable errors have to be items"
    why: "True of how it is used — a stream that errored is finished — which is exactly why a typo must not be an error."
explain: "The decoder's job is to find a line. It found one; whether the line made sense is the next layer's business."
```

```quiz
id: the-cap-with-no-newline
question: "The decoder has an arm for a buffer that is over 4096 bytes with no newline in it at all. What does that arm prevent?"
options:
  - text: "A client that sends bytes and no newline making the server's buffer grow until the machine is out of memory"
    correct: true
  - text: "A request longer than 4096 bytes being answered"
    why: "That is the other arm, for a line that did end too far in. This one fires before any line has ended."
  - text: "The decoder being called with a buffer it has already read"
    why: "`Framed` hands it the same buffer every time, with whatever has arrived added. Reading it again is normal."
explain: "Every server that buffers until a delimiter needs this check. Without it, how much memory the process uses is up to whoever connects to it."
```

```quiz
id: split-to
question: "`decode` takes a frame with `src.split_to(end + 1)`. What is in the buffer afterwards?"
options:
  - text: "Everything after that newline, waiting for the next call"
    correct: true
  - text: "Nothing: the buffer is cleared once a frame is taken"
    why: "A read can bring two requests, or one and a half. Clearing it would throw away the rest."
  - text: "The same bytes, since `split_to` copies"
    why: "`split_to` takes the front off and gives it to you. The two halves share one allocation and neither copies."
explain: "The `+ 1` is the newline: taken off the buffer with the line, and not given to the parser."
```

```quiz
id: ascii-case
question: "The command word goes through `to_ascii_uppercase` rather than `to_uppercase`. What would the Unicode one risk?"
options:
  - text: "Case folding that depends on the alphabet: letters outside ASCII that uppercase to something a protocol didn't mean"
    correct: true
  - text: "A panic on a word that isn't valid UTF-8"
    why: "The word is already a `&str`, so it is UTF-8 by then — the codec made sure of that."
  - text: "An allocation, which `to_ascii_uppercase` avoids"
    why: "Both allocate a `String`. The difference is which letters they map."
explain: "The commands are six ASCII words. Saying so in the call is cheaper than a protocol that reads differently for a client in another alphabet."
```

```quiz
id: from_io_error
question: "`impl From<io::Error> for CodecError` is in the file although nothing in the lesson calls it. What asked for it?"
options:
  - text: "`Decoder::Error: From<io::Error>`, a bound on the trait, because the reader turns a failed read into the codec's error type"
    correct: true
  - text: "`Encoder`, which needs it to report a failed write"
    why: "`Encoder::Error` has the same bound, and for the same reason: both ends of a `Framed` can fail to do I/O."
  - text: "Nothing: it is there for the server in the next lesson, which will need it"
    why: "The next lesson does benefit, but the file wouldn't compile without it: the bound is checked where the impl is written."
explain: "A trait bound is a question the trait asks of your type, and it has to be answered before anything uses it."
```

```quiz
id: display-and-parse
question: "One test asserts that `Request::parse(line).unwrap().to_string()` is the line it started from. Which two parts of the service does that protect?"
options:
  - text: "The log, which appends a request's `Display` and replays it through `parse` on start, and the client, which writes the same text into a socket"
    correct: true
  - text: "Only the client, since the log stores the store's contents rather than requests"
    why: "The spec's log is the request lines themselves — a `SET` as it arrived — so it is the round trip too."
  - text: "Neither: it tests `Display` against `parse`, so it only proves the two agree with each other"
    why: "That is what it proves, and that agreement is what the log and the client both rely on."
explain: "It is a round-trip test, and the cheapest kind of insurance for a format that is written in one place and read in another."
```

## Your turn

```task
id: the-parsing
title: The words of the protocol
goal: |
  `~/lab/kvd` has the three enums, their `Display` impls and the seven tests this lesson wrote, and `Request::parse` is a `todo!`. Make the tests pass, without changing them.

  - Every command in the spec's table, with the word read without its case and a trailing carriage return dropped.
  - `GET a b` and `SET a` are arity errors, an empty line is its own error, and a key over 64 bytes is told its length.
  - The doc example on `parse` is one of the tests: `cargo test` runs it too.
  - `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`line.split_once(' ')` gives the first word and the rest, and `unwrap_or((line, \"\"))` is the line that has no space in it."
  - "Match on `word.to_ascii_uppercase().as_str()`: the commands that take nothing need two arms each, one for the command alone and one for the command with something after it."
  - "A helper that takes the rest of the line and the shape the command has, and gives back the key or the arity error, is the whole of `GET` and `DEL` and half of `SET`."
  - "`SET` splits the rest once more. The value is everything after that space, spaces included, and an empty one is an arity error."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_parse_todo
checks:
  - name: the tests are as they were, and all seven pass, with the doc example
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn what_isnt_a_request_says_why' src/proto.rs && grep -q '"a key is 1 to 64 bytes, not 65"' src/proto.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv1.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv1.out)"
      grep -c -E '^test result: ok\. 7 passed' /var/tmp/kv1.out
      grep -c -E '^test src/proto.rs - proto::Request::parse' /var/tmp/kv1.out
    expect: |
      the tests are there
      tests pass
      1
      1
    timeout: 300
  - name: every line in the spec parses, or says why it doesn't
    run: |
      rm -rf /var/tmp/kv-probe && mkdir -p /var/tmp/kv-probe/examples
      cp -R /home/learner/lab/kvd/Cargo.toml /home/learner/lab/kvd/src /var/tmp/kv-probe/ 2>/dev/null
      cat > /var/tmp/kv-probe/examples/words.rs <<'RS'
      use kvd::proto::Request;

      fn main() {
          let long = format!("SET {} v", "k".repeat(70));
          let lines = [
              "PING", "ping", "COUNT", "quit", "GET a", "DEL a", "SET a 1",
              "SET greeting hello world", "SET a 1\r", "", "NOPE", "COUNT 1", "GET",
              "GET a b", "SET a", long.as_str(),
          ];
          for line in lines {
              match Request::parse(line) {
                  Ok(request) => println!("{line:?} -> {request}"),
                  Err(bad) => println!("{line:?} -> ERR {bad}"),
              }
          }
      }
      RS
      cd /var/tmp/kv-probe && cargo run -q --offline --example words --target-dir /var/tmp/kv-target 2>/var/tmp/kv.err || echo "the library can't be used: $(grep -m 1 -E '^(error|thread)' /var/tmp/kv.err)"
    expect: |
      "PING" -> PING
      "ping" -> PING
      "COUNT" -> COUNT
      "quit" -> QUIT
      "GET a" -> GET a
      "DEL a" -> DEL a
      "SET a 1" -> SET a 1
      "SET greeting hello world" -> SET greeting hello world
      "SET a 1\r" -> SET a 1
      "" -> ERR empty request
      "NOPE" -> ERR unknown command "NOPE"
      "COUNT 1" -> ERR expected COUNT
      "GET" -> ERR expected GET KEY
      "GET a b" -> ERR expected GET KEY
      "SET a" -> ERR expected SET KEY VALUE
      "SET kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk v" -> ERR a key is 1 to 64 bytes, not 70
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv1.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv1.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/proto.rs"
  t = open(p).read()
  t = t.replace("impl Request {", r"""/// The key `rest` holds, if it is one key and nothing else
  fn key(rest: &str, takes: &'static str) -> Result<String, BadRequest> {
      if rest.is_empty() || rest.contains(' ') {
          return Err(BadRequest::Arity(takes));
      }
      if rest.len() > MAX_KEY {
          return Err(BadRequest::Key(rest.len()));
      }
      Ok(rest.to_string())
  }

  impl Request {""", 1)
  t = t.replace('        todo!("read the line")\n    }', r"""        let line = line.trim_end_matches('\r');
          if line.is_empty() {
              return Err(BadRequest::Empty);
          }
          let (word, rest) = line.split_once(' ').unwrap_or((line, ""));
          match word.to_ascii_uppercase().as_str() {
              "PING" if rest.is_empty() => Ok(Request::Ping),
              "PING" => Err(BadRequest::Arity("PING")),
              "COUNT" if rest.is_empty() => Ok(Request::Count),
              "COUNT" => Err(BadRequest::Arity("COUNT")),
              "QUIT" if rest.is_empty() => Ok(Request::Quit),
              "QUIT" => Err(BadRequest::Arity("QUIT")),
              "GET" => Ok(Request::Get(key(rest, "GET KEY")?)),
              "DEL" => Ok(Request::Del(key(rest, "DEL KEY")?)),
              "SET" => match rest.split_once(' ') {
                  Some((_, "")) => Err(BadRequest::Arity("SET KEY VALUE")),
                  Some((name, value)) => {
                      Ok(Request::Set(key(name, "SET KEY VALUE")?, value.to_string()))
                  }
                  None => Err(BadRequest::Arity("SET KEY VALUE")),
              },
              _ => Err(BadRequest::Unknown(word.to_string())),
          }
      }""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-frames
title: Where a line ends
goal: |
  `~/lab/kvd` has the finished protocol, and `src/codec.rs` with its types, its `Encoder` and its eight tests, but `Decoder::decode` is a `todo!`. Make them pass, without changing them.

  - A frame is a line: one request at most for each call, the newline off the buffer with it, and whatever came after it left where it is.
  - `Ok(None)` while there isn't a whole line yet, so the caller reads more and asks again.
  - The spec's 4096-byte cap, both for a line that did end too far in and for a buffer with no newline in it at all.
  - A line that isn't UTF-8 is the decoder's error; a line that isn't a request is an item like any other.
hints:
  - "`src.iter().position(|byte| *byte == b'\n')` is where the line ends, or `None` if it hasn't."
  - "`src.split_to(n)` takes the first `n` bytes off the front of the buffer and gives them to you, leaving the rest."
  - "`str::from_utf8` on the frame without its newline, and `Request::parse` on what that gives: the parse result is the item."
  - "Four arms: the line that ended too far in, the line that ended, the buffer that is already over the cap, and the buffer that isn't."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_decode_todo
checks:
  - name: the tests are as they were, and all fifteen pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_frame_split_across_two_reads' src/codec.rs && grep -q 'fn a_line_that_never_ends' src/codec.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv2.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv2.out)"
      grep -c -E '^test result: ok\. 15 passed' /var/tmp/kv2.out
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: a stream in chunks comes out as frames
    run: |
      rm -rf /var/tmp/kv-probe && mkdir -p /var/tmp/kv-probe/examples
      cp -R /home/learner/lab/kvd/Cargo.toml /home/learner/lab/kvd/src /var/tmp/kv-probe/ 2>/dev/null
      cat > /var/tmp/kv-probe/examples/stream.rs <<'RS'
      use bytes::BytesMut;
      use kvd::codec::{Codec, MAX_LINE};
      use tokio_util::codec::Decoder;

      fn main() {
          let mut codec = Codec;
          let mut bytes = BytesMut::new();
          for chunk in ["PING\nGE", "T a\nSET a hello wo", "rld\nNOPE\n", "COUNT"] {
              bytes.extend_from_slice(chunk.as_bytes());
              print!("{chunk:?} ->");
              for _ in 0..6 {
                  match codec.decode(&mut bytes) {
                      Ok(Some(Ok(request))) => print!(" [{request}]"),
                      Ok(Some(Err(bad))) => print!(" [ERR {bad}]"),
                      Ok(None) => break,
                      Err(e) => {
                          print!(" [stop: {e}]");
                          break;
                      }
                  }
              }
              println!(" {} left", bytes.len());
          }
          let mut bytes = BytesMut::new();
          bytes.extend_from_slice(&vec![b'k'; MAX_LINE + 1]);
          println!("no newline -> {}", codec.decode(&mut bytes).unwrap_err());
          let mut bytes = BytesMut::new();
          bytes.extend_from_slice(b"GET \xff\n");
          println!("not utf-8 -> {}", codec.decode(&mut bytes).unwrap_err());
          let mut bytes = BytesMut::new();
          let value = "v".repeat(MAX_LINE - "SET k ".len());
          bytes.extend_from_slice(format!("SET k {value}\n").as_bytes());
          match codec.decode(&mut bytes) {
              Ok(Some(Ok(_))) => println!("at the cap -> a request of {MAX_LINE} bytes"),
              other => println!("at the cap -> {other:?}"),
          }
      }
      RS
      cd /var/tmp/kv-probe && cargo run -q --offline --example stream --target-dir /var/tmp/kv-target 2>/var/tmp/kv.err || echo "the codec can't be used: $(grep -m 1 -E '^(error|thread)' /var/tmp/kv.err)"
    expect: |
      "PING\nGE" -> [PING] 2 left
      "T a\nSET a hello wo" -> [GET a] 14 left
      "rld\nNOPE\n" -> [SET a hello world] [ERR unknown command "NOPE"] 0 left
      "COUNT" -> 5 left
      no newline -> a request line is over 4096 bytes: 4097 so far
      not utf-8 -> a request line is not utf-8
      at the cap -> a request of 4096 bytes
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv2.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv2.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/codec.rs"
  t = open(p).read()
  t = t.replace('        todo!("find the end of a line")', r"""        match src.iter().position(|byte| *byte == b'\n') {
              Some(end) if end > MAX_LINE => Err(CodecError::TooLong(end)),
              Some(end) => {
                  let frame = src.split_to(end + 1);
                  let line = str::from_utf8(&frame[..end]).map_err(|_| CodecError::NotUtf8)?;
                  Ok(Some(Request::parse(line)))
              }
              None if src.len() > MAX_LINE => Err(CodecError::TooLong(src.len())),
              None => Ok(None),
          }""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
