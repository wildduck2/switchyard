# shared/kv.sh: the `kvd` project as each lesson of this module leaves it. Every function writes
# its files from scratch, so a setup that calls it is also a reset, and a task that broke the
# project starts the next one whole.
L=/home/learner/lab/kvd

# kv_new: the package as lesson 1 made it, with its two dependencies and the thin binary
kv_new() {
  mkdir -p $L/src
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
tokio-util = { version = "0.7.20", features = ["codec"] }
TOML
  cat > $L/src/lib.rs <<'RS'
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: this lesson writes the protocol, and the ones after it the
//! store, the log, the limits and the shutdown. `src/main.rs` only reads arguments and starts it.
#![warn(missing_docs)]

pub mod codec;
pub mod proto;
RS
  cat > $L/src/main.rs <<'RS'
//! The `kvd` server: for now it says who it is, and the next lesson makes it listen.

fn main() {
    println!("kvd {}", env!("CARGO_PKG_VERSION"));
}
RS
}

# kv_proto: lesson 1's end, the protocol's words and its frames, with their tests
kv_proto() {
  kv_new
  cat > $L/src/proto.rs <<'RS'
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
RS
  cat > $L/src/codec.rs <<'RS'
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
RS
}

# kv_parse_todo: lesson 1 with `Request::parse` left to write, the helper it wants gone, and the
# frames not started
kv_parse_todo() {
  kv_proto
  printf '//! The frames of the protocol: where one line ends and the next begins.\n' > $L/src/codec.rs
  python3 - $L/src/proto.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
helper = t[t.index("/// The key `rest` holds") : t.index("impl Request {")]
body = t[t.index("        let line = line.trim_end_matches") : t.index("\n}\n\n#[cfg(test)]")]
t = t.replace(helper, "").replace(body, '        todo!("read the line")\n    }')
open(p, "w").write(t)
PY
}

# kv_decode_todo: lesson 1 with `Decoder::decode` left to write
kv_decode_todo() {
  kv_proto
  python3 - $L/src/codec.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
body = t[t.index("        match src.iter().position") : t.index("\n    }\n}\n\nimpl Encoder")]
t = t.replace(body, '        todo!("find the end of a line")')
open(p, "w").write(t)
PY
}

# kv_server: lesson 2's end, the store behind its one lock and the server that frames a connection
kv_server() {
  kv_proto
  cat > $L/Cargo.toml <<'TOML'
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
TOML
  cat > $L/src/lib.rs <<'RS'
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
RS
  cat > $L/src/main.rs <<'RS'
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
RS
  cat > $L/src/store.rs <<'RS'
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
RS
  cat > $L/src/server.rs <<'RS'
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
RS
}

# kv_store_todo: lesson 2 with `Store::apply` left to write
kv_store_todo() {
  kv_server
  python3 - $L/src/store.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
body = t[t.index("        match request {") : t.index("\n    }\n}\n\n#[cfg(test)]")]
t = t.replace(body, '        todo!("answer the request")')
open(p, "w").write(t)
PY
}

# kv_connection_todo: lesson 2 with the store done and `connection` left to write
kv_connection_todo() {
  kv_server
  python3 - $L/src/server.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
body = t[t.index("    let mut frames = Framed::new") : t.index("\n}\n\n#[cfg(test)]")]
t = t.replace(body, '    todo!("serve one client")')
open(p, "w").write(t)
PY
}

# kv_log: lesson 3's end, the append-only log and the service that has a change on disk before it
# answers, with `is_change` in the protocol and the server holding a service rather than a store
kv_log() {
  kv_server
  python3 - $L/src/proto.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
a = "impl Request {\n"
assert t.count(a) == 1, "the method's place"
t = t.replace(a, a + """    /// Whether this request changes the store, and so belongs in the log
    pub fn is_change(&self) -> bool {
        matches!(self, Request::Set(..) | Request::Del(..))
    }

""", 1)
end = t.rindex("}\n")
t = t[:end] + """
    #[test]
    fn only_set_and_del_change_the_store() {
        assert!(Request::parse("SET a 1").unwrap().is_change());
        assert!(Request::parse("DEL a").unwrap().is_change());
        assert!(!Request::parse("GET a").unwrap().is_change());
        assert!(!Request::parse("PING").unwrap().is_change());
        assert!(!Request::parse("COUNT").unwrap().is_change());
    }
""" + t[end:]
open(p, "w").write(t)
PY
  python3 - $L/src/server.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
for old, new in [
    ('    store::Store,\n};', '    service::Service,\n};'),
    ('pub async fn serve(listener: TcpListener, store: Arc<Store>) -> io::Result<()> {', 'pub async fn serve(listener: TcpListener, service: Arc<Service>) -> io::Result<()> {'),
    ('        let store = Arc::clone(&store);', '        let service = Arc::clone(&service);'),
    ('            if let Err(e) = connection(socket, store).await {', '            if let Err(e) = connection(socket, service).await {'),
    ('pub async fn connection(socket: TcpStream, store: Arc<Store>) -> Result<(), CodecError> {', 'pub async fn connection(socket: TcpStream, service: Arc<Service>) -> Result<(), CodecError> {'),
    ('        frames.send(store.apply(&request)).await?;', '        frames.send(service.apply(&request).await).await?;'),
    ('    use crate::store::Store;', '    use crate::service::Service;'),
    ('        tokio::spawn(serve(listener, Arc::new(Store::new())));', '        tokio::spawn(serve(listener, Arc::new(Service::in_memory())));'),
]:
    assert t.count(old) == 1, old
    t = t.replace(old, new)
open(p, "w").write(t)
PY
  cat > $L/Cargo.toml <<'TOML'
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
clap = { version = "4.6.7", features = ["derive"] }
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "macros", "net", "io-util", "fs"] }
tokio-util = { version = "0.7.20", features = ["codec"] }
TOML
  cat > $L/src/lib.rs <<'RS'
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: the protocol, the store, the log that outlives the process
//! and the server that puts them together, with `src/main.rs` left to read the arguments and
//! start it. The lessons after this one add the limits and the shutdown.
#![warn(missing_docs)]

pub mod codec;
pub mod log;
pub mod proto;
pub mod server;
pub mod service;
pub mod store;
RS
  cat > $L/src/main.rs <<'RS'
//! The `kvd` server: read the arguments, replay the log, bind the address, serve until it is stopped.

use clap::Parser;
use kvd::{server, service::Service};
use std::{net::SocketAddr, path::PathBuf, process::ExitCode, sync::Arc};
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
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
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
    println!("kvd {} listening on {addr}", env!("CARGO_PKG_VERSION"));
    if let Err(e) = server::serve(listener, Arc::new(service)).await {
        eprintln!("kvd: {e}");
        return ExitCode::from(1);
    }
    ExitCode::SUCCESS
}
RS
  cat > $L/src/log.rs <<'RS'
//! The log: every change as the line that made it, on disk before it is answered.

use crate::{proto::Request, store::Store};
use std::{
    io::{self, SeekFrom},
    path::{Path, PathBuf},
};
use tokio::{
    fs::{File, OpenOptions},
    io::{AsyncBufReadExt, AsyncReadExt, AsyncSeekExt, AsyncWriteExt, BufReader},
    sync::Mutex,
};

/// What a replay made of a log
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Replay {
    /// The lines that were a change, and were applied
    pub applied: usize,
    /// The lines that were not a change, and were skipped
    pub skipped: usize,
}

/// An append-only log of the changes to a store
#[derive(Debug)]
pub struct Log {
    path: PathBuf,
    file: Mutex<File>,
}

impl Log {
    /// Open `path` for appending, creating it if it isn't there yet. A log whose last line was
    /// cut short gets its newline, so the next change starts a line of its own.
    pub async fn open(path: impl AsRef<Path>) -> io::Result<Log> {
        let path = path.as_ref().to_path_buf();
        let mut file = OpenOptions::new()
            .create(true)
            .append(true)
            .read(true)
            .open(&path)
            .await?;
        if ends_mid_line(&mut file).await? {
            file.write_all(b"\n").await?;
            file.flush().await?;
        }
        Ok(Log {
            path,
            file: Mutex::new(file),
        })
    }

    /// The file the changes are appended to
    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Append one request, and have it on disk before this returns
    pub async fn append(&self, request: &Request) -> io::Result<()> {
        let line = format!("{request}\n");
        let mut file = self.file.lock().await;
        file.write_all(line.as_bytes()).await?;
        file.sync_data().await
    }

    /// Read `path` back into `store`, a line at a time. A log that isn't there is an empty one.
    pub async fn replay(path: impl AsRef<Path>, store: &Store) -> io::Result<Replay> {
        let file = match File::open(path.as_ref()).await {
            Ok(file) => file,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Replay::default()),
            Err(e) => return Err(e),
        };
        let mut lines = BufReader::new(file).lines();
        let mut replay = Replay::default();
        while let Some(line) = lines.next_line().await? {
            match Request::parse(&line) {
                Ok(request) if request.is_change() => {
                    store.apply(&request);
                    replay.applied += 1;
                }
                _ => replay.skipped += 1,
            }
        }
        Ok(replay)
    }
}

/// Whether the file has bytes in it and the last of them isn't a newline
async fn ends_mid_line(file: &mut File) -> io::Result<bool> {
    if file.seek(SeekFrom::End(0)).await? == 0 {
        return Ok(false);
    }
    file.seek(SeekFrom::End(-1)).await?;
    let mut last = [0];
    file.read_exact(&mut last).await?;
    Ok(last[0] != b'\n')
}

#[cfg(test)]
mod tests {
    use super::{Log, Replay};
    use crate::{
        proto::{Request, Response},
        store::Store,
    };
    use std::path::PathBuf;

    /// A log file of this test's own, gone before the test starts
    fn log_path(name: &str) -> PathBuf {
        let path = std::env::temp_dir().join(format!("kvd-{}-{name}.log", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    fn set(key: &str, value: &str) -> Request {
        Request::Set(key.to_string(), value.to_string())
    }

    #[tokio::test]
    async fn the_log_is_the_request_lines() {
        let path = log_path("lines");
        let log = Log::open(&path).await.unwrap();
        log.append(&set("a", "1")).await.unwrap();
        log.append(&set("greeting", "hello world")).await.unwrap();
        log.append(&Request::Del("a".to_string())).await.unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET a 1\nSET greeting hello world\nDEL a\n"
        );
    }

    #[tokio::test]
    async fn a_replayed_log_is_the_store_it_came_from() {
        let path = log_path("replay");
        let log = Log::open(&path).await.unwrap();
        log.append(&set("a", "1")).await.unwrap();
        log.append(&set("greeting", "hello world")).await.unwrap();
        log.append(&Request::Del("a".to_string())).await.unwrap();
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 3,
                skipped: 0
            }
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
        assert_eq!(store.apply(&Request::Get("a".to_string())), Response::Nil);
        assert_eq!(
            store.apply(&Request::Get("greeting".to_string())),
            Response::Value("hello world".to_string())
        );
    }

    #[tokio::test]
    async fn a_line_that_isnt_a_change_is_skipped() {
        let path = log_path("skipped");
        std::fs::write(&path, "SET a 1\nPING\nSET\n").unwrap();
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 1,
                skipped: 2
            }
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
    }

    #[tokio::test]
    async fn a_log_that_was_cut_short_gets_its_newline() {
        let path = log_path("cut");
        std::fs::write(&path, "SET a 1\nDEL ").unwrap();
        let log = Log::open(&path).await.unwrap();
        log.append(&set("b", "2")).await.unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET a 1\nDEL \nSET b 2\n"
        );
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 2,
                skipped: 1
            }
        );
    }

    #[tokio::test]
    async fn a_log_that_isnt_there_is_an_empty_one() {
        let path = log_path("missing");
        let store = Store::new();
        assert_eq!(Log::replay(&path, &store).await.unwrap(), Replay::default());
        assert_eq!(store.apply(&Request::Count), Response::Count(0));
    }
}
RS
  cat > $L/src/service.rs <<'RS'
//! The service: the store, and the log that makes it outlive the process.

use crate::{
    log::{Log, Replay},
    proto::{Request, Response},
    store::Store,
};
use std::{io, path::Path};

/// A store, and the log behind it if it has one
#[derive(Debug)]
pub struct Service {
    store: Store,
    log: Option<Log>,
}

impl Service {
    /// A service that keeps nothing: a store, and no log at all
    pub fn in_memory() -> Service {
        Service {
            store: Store::new(),
            log: None,
        }
    }

    /// A service whose changes go to `path`, with whatever is in it already replayed first
    pub async fn open(path: impl AsRef<Path>) -> io::Result<(Service, Replay)> {
        let store = Store::new();
        let replay = Log::replay(path.as_ref(), &store).await?;
        let log = Log::open(path).await?;
        Ok((
            Service {
                store,
                log: Some(log),
            },
            replay,
        ))
    }

    /// The log, if this service has one
    pub fn log(&self) -> Option<&Log> {
        self.log.as_ref()
    }

    /// The answer to a request, with a change on disk before the answer goes out
    pub async fn apply(&self, request: &Request) -> Response {
        if request.is_change()
            && let Some(log) = &self.log
            && let Err(e) = log.append(request).await
        {
            return Response::Err(format!("the change could not be logged: {e}"));
        }
        self.store.apply(request)
    }
}

#[cfg(test)]
mod tests {
    use super::Service;
    use crate::{
        log::Replay,
        proto::{Request, Response},
    };
    use std::path::PathBuf;

    fn log_path(name: &str) -> PathBuf {
        let path =
            std::env::temp_dir().join(format!("kvd-service-{}-{name}.log", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    fn set(key: &str, value: &str) -> Request {
        Request::Set(key.to_string(), value.to_string())
    }

    #[tokio::test]
    async fn a_change_is_on_disk_before_it_is_answered() {
        let path = log_path("ahead");
        let (service, replay) = Service::open(&path).await.unwrap();
        assert_eq!(replay, Replay::default());
        assert_eq!(
            service.apply(&set("greeting", "hello world")).await,
            Response::Ok
        );
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET greeting hello world\n"
        );
    }

    #[tokio::test]
    async fn a_restart_reads_the_log_back() {
        let path = log_path("restart");
        let (service, _) = Service::open(&path).await.unwrap();
        service.apply(&set("a", "1")).await;
        service.apply(&set("b", "2")).await;
        service.apply(&Request::Del("a".to_string())).await;
        drop(service);
        let (service, replay) = Service::open(&path).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 3,
                skipped: 0
            }
        );
        assert_eq!(service.apply(&Request::Count).await, Response::Count(1));
        assert_eq!(
            service.apply(&Request::Get("b".to_string())).await,
            Response::Value("2".to_string())
        );
    }

    #[tokio::test]
    async fn what_doesnt_change_the_store_isnt_logged() {
        let path = log_path("reads");
        let (service, _) = Service::open(&path).await.unwrap();
        service.apply(&Request::Ping).await;
        service.apply(&Request::Get("a".to_string())).await;
        service.apply(&Request::Count).await;
        service.apply(&Request::Quit).await;
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "");
    }

    #[tokio::test]
    async fn a_delete_that_deleted_nothing_is_logged_all_the_same() {
        let path = log_path("del");
        let (service, _) = Service::open(&path).await.unwrap();
        assert_eq!(
            service.apply(&Request::Del("a".to_string())).await,
            Response::Nil
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "DEL a\n");
    }

    #[tokio::test]
    async fn a_service_with_no_log_still_answers() {
        let service = Service::in_memory();
        assert!(service.log().is_none());
        assert_eq!(service.apply(&set("a", "1")).await, Response::Ok);
        assert_eq!(service.apply(&Request::Count).await, Response::Count(1));
    }
}
RS
}

# kv_append_todo: lesson 3 with `Log::append` and `Log::replay` left to write
kv_append_todo() {
  kv_log
  python3 - $L/src/log.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
append = t[t.index('        let line = format!') : t.index("\n    }\n\n    /// Read `path` back")]
t = t.replace(append, '        todo!("append the line")')
replay = t[t.index("        let file = match File::open") : t.index("\n    }\n}\n\n/// Whether the file")]
t = t.replace(replay, '        todo!("read the log back")')
open(p, "w").write(t)
PY
}

# kv_apply_todo: lesson 3 with the log done and `Service::apply` left to write
kv_apply_todo() {
  kv_log
  python3 - $L/src/service.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
body = t[t.index("        if request.is_change()") : t.index("\n    }\n}\n\n#[cfg(test)]")]
t = t.replace(body, '        todo!("answer the request, with the change logged first")')
open(p, "w").write(t)
PY
}

# kv_limits: lesson 4's end, a cap on the connections served at once and a limit on how long one of
# them may say nothing, both of them on the command line
kv_limits() {
  kv_log
  cat > $L/Cargo.toml <<'TOML'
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
TOML
  cat > $L/src/server.rs <<'RS'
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
RS
  cat > $L/src/main.rs <<'RS'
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
RS
}

# kv_cap_todo: lesson 4 with the cap left to write. `serve` accepts and spawns the way lesson 3 left
# it, so the project builds and the test that says a client over the limit is told so is the one
# that fails
kv_cap_todo() {
  kv_limits
  python3 - $L/src/server.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
t = t.replace("    let connections = Arc::new(Semaphore::new(limits.connections));\n", "")
permit = t[t.index("        let permit = match Arc::clone") : t.index("        let service = Arc::clone(&service);")]
t = t.replace(permit, "")
t = t.replace("            drop(permit);\n", "")
open(p, "w").write(t)
PY
}

# kv_idle_todo: lesson 4 with the idle limit left to write. The read waits for ever the way lesson 3
# left it, so the project builds and the test that says a silent client is let go is the one that
# fails
kv_idle_todo() {
  kv_limits
  python3 - $L/src/server.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
read = t[t.index("        let frame = match timeout") : t.index("        let request = match frame? {")]
t = t.replace(read, "        let frame = match frames.next().await {\n            Some(frame) => frame,\n            None => break,\n        };\n")
open(p, "w").write(t)
PY
}

# kv_trace: lesson 5's end, the orderly stop on a signal and tracing in place of println
kv_trace() {
  kv_limits
  cat > $L/Cargo.toml <<'TOML'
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
TOML
  cat > $L/src/server.rs <<'RS'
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
RS
  cat > $L/src/main.rs <<'RS'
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
RS
}

# kv_shutdown_todo: lesson 5 with the stop left to write. `serve` accepts the way lesson 4 left it
# and never drains, so the project builds and the two tests about stopping are the ones that fail
kv_shutdown_todo() {
  kv_trace
  python3 - $L/src/server.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
accept = t[t.index("        let (socket, peer) = tokio::select!") : t.index("        let permit = match Arc::clone")]
t = t.replace(accept, "        let (socket, peer) = listener.accept().await?;\n")
t = t.replace("    drain(&connections, limits).await;\n", "")
open(p, "w").write(t)
PY
}

# kv_signal_todo: lesson 5 with the signals left to write, so the server starts and serves but a
# signal kills it where it stands
kv_signal_todo() {
  kv_trace
  python3 - $L/src/main.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
body = t[t.index("    let name = tokio::select!") : t.index("\n}\n\n/// The terminate signal")]
t = t.replace(body, '    todo!("wait for whichever signal comes first, say which, and cancel the token")')
open(p, "w").write(t)
PY
}

# kv_client: lesson 6's end, both ends of the protocol, the `kv` program and the tests that run it
kv_client() {
  kv_trace
  mkdir -p $L/src/bin $L/tests
  cat > $L/Cargo.toml <<'TOML'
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
TOML
  cat > $L/src/proto.rs <<'RS'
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
    /// Whether this request changes the store, and so belongs in the log
    pub fn is_change(&self) -> bool {
        matches!(self, Request::Set(..) | Request::Del(..))
    }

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

    #[test]
    fn only_set_and_del_change_the_store() {
        assert!(Request::parse("SET a 1").unwrap().is_change());
        assert!(Request::parse("DEL a").unwrap().is_change());
        assert!(!Request::parse("GET a").unwrap().is_change());
        assert!(!Request::parse("PING").unwrap().is_change());
        assert!(!Request::parse("COUNT").unwrap().is_change());
    }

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
}
RS
  cat > $L/src/client.rs <<'RS'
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
RS
  cat > $L/src/lib.rs <<'RS'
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
RS
  cat > $L/src/bin/kv.rs <<'RS'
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
RS
  cat > $L/tests/end_to_end.rs <<'RS'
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
RS
}

# kv_answer_todo: lesson 6 with `Response::parse` left to write, so everything that reads an answer
# fails and everything that only writes a request passes
kv_answer_todo() {
  kv_client
  python3 - $L/src/proto.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    pub fn parse(line: &str) -> Result<Response, BadResponse> {"
start = t.index(head)
end = t.index("\n    }\n}\n", start)
t = t[:start] + head + '\n        todo!("read the answer")' + t[end:]
open(p, "w").write(t)
PY
}

# kv_call_todo: lesson 6 with `Client::call` left to write, so the client is there, connects, and
# answers nothing
kv_call_todo() {
  kv_client
  python3 - $L/src/client.rs <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
head = "    pub async fn call(&mut self, request: Request) -> Result<Response, ClientError> {"
start = t.index(head)
end = t.index("\n    }\n", start)
t = t[:start] + head + '\n        todo!("send the request and read the one answer")' + t[end:]
open(p, "w").write(t)
PY
}
