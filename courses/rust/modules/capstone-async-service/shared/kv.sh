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
