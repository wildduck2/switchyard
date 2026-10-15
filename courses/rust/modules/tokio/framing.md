---
id: framing
title: "Framing"
summary: "A byte stream doesn't arrive in frames: one read can bring half a frame, or two. A `Connection` of your own for my-redis: a `BytesMut` buffer that `read_buf` fills, `Frame::check` and `Frame::parse` to take whole frames from its front, and a `BufWriter` that collects a frame's pieces and sends them when you `flush` it. Then the server on it, and what each read brings."
minutes: 50
objectives:
  - "Read the Redis protocol's frames on the wire: simple strings, errors, integers, bulk strings, null and arrays"
  - "Buffer a stream in a `BytesMut` with `read_buf`, and take whole frames from its front with `Frame::check`, `Frame::parse` and `advance`"
  - "Tell a clean end of the stream from an end in the middle of a frame"
  - "Write frames through a `BufWriter`, and `flush` it so they leave"
sources:
  - title: "Tokio tutorial, Framing"
    url: https://tokio.rs/tokio/tutorial/framing
  - title: "bytes, Struct bytes::BytesMut"
    url: https://docs.rs/bytes/latest/bytes/struct.BytesMut.html
  - title: "bytes, Trait bytes::Buf"
    url: https://docs.rs/bytes/latest/bytes/trait.Buf.html
  - title: "tokio, Struct tokio::io::BufWriter"
    url: https://docs.rs/tokio/latest/tokio/io/struct.BufWriter.html
  - title: "tokio, Trait tokio::io::AsyncWriteExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncWriteExt.html
resources:
  - title: "Redis serialization protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
    kind: reference
    note: "The protocol's every frame type, with its bytes."
  - title: "mini-redis 0.4.1, connection.rs"
    url: https://docs.rs/mini-redis/0.4.1/src/mini_redis/connection.rs.html
    kind: reference
    note: "mini-redis's own `Connection`: its `write_frame` writes an array's entries with a `write_value` that writes everything but arrays."
---

## Frames on the wire

"Framing is the process of taking a byte stream and converting it to a stream of frames. A frame is a unit of data transmitted between two peers."

To see what `mini-redis-cli` sends, a fake server: `nc` listening on port 8083, saving what arrives in a file. In `~/lab`:

```console runnable
$ nc -l 127.0.0.1 8083 > set.bin &
$ timeout 2 mini-redis-cli --port 8083 set hello world; echo "exit status: $?"
exit status: 124
$ od -c set.bin
0000000   *   3  \r  \n   $   3  \r  \n   s   e   t  \r  \n   $   5  \r
0000020  \n   h   e   l   l   o  \r  \n   $   5  \r  \n   w   o   r   l
0000040   d  \r  \n
0000043
```

- Nothing answered, so the client waited until `timeout` stopped it: exit status 124. What it sent is in `set.bin`.
- `od -c` prints each byte, with `\r` and `\n` spelled out, 16 to a line; the numbers on the left are offsets, in octal.
- `set hello world` went out as an array of three bulk strings, 35 bytes. `*3\r\n` starts an array of 3. Each string is `$`, its length, `\r\n`, its bytes, and `\r\n`: `$3\r\nset\r\n`, `$5\r\nhello\r\n`, `$5\r\nworld\r\n`.

The replies, from a real server: `mini-redis-server`, running in another terminal on its default port, 6379. Three commands, `set hello world`, `get hello` and `get nope`, in one write:

```console runnable
$ printf '*3\r\n$3\r\nset\r\n$5\r\nhello\r\n$5\r\nworld\r\n*2\r\n$3\r\nget\r\n$5\r\nhello\r\n*2\r\n$3\r\nget\r\n$4\r\nnope\r\n' | timeout 5 nc -N 127.0.0.1 6379 | od -c
0000000   +   O   K  \r  \n   $   5  \r  \n   w   o   r   l   d  \r  \n
0000020   $   -   1  \r  \n
0000025
```

- `+OK\r\n` is a simple string: `+` and a line. `$5\r\nworld\r\n` is a bulk string. `$-1\r\n` is null: `nope` has no value.
- Three commands in one write, and three replies, in order. The server took each frame from what arrived, however the bytes were split.

mini-redis has a type for frames, `mini_redis::Frame`:

```rust
use bytes::Bytes;

enum Frame {
    Simple(String),
    Error(String),
    Integer(u64),
    Bulk(Bytes),
    Null,
    Array(Vec<Frame>),
}
```

- An error is a line that starts with `-`, and an integer one that starts with `:`.
- "Note how the frame only consists of data without any semantics." An array of `set`, `hello` and `world` is a `set` command only once `Command::from_frame`, in the server, reads it.

## Frame::check and Frame::parse

Parsing a frame is "done in two steps":

1. "Ensure a full frame is buffered and find the end index of the frame."
2. "Parse the frame."

mini-redis has a function for each: `Frame::check` and `Frame::parse`. Both take a `std::io::Cursor<&[u8]>`, a byte slice with a position in it, which they move along as they read. In `~/lab/my-redis`, `examples/frames.rs`:

```console runnable
$ cat examples/frames.rs
use mini_redis::frame::{Error, Frame};
use std::io::Cursor;

/// Checks whether bytes start with a whole frame, and parses it if they do.
fn check_and_parse(bytes: &[u8]) {
    let mut buf = Cursor::new(bytes);
    print!("{}: ", bytes.escape_ascii());

    match Frame::check(&mut buf) {
        Ok(()) => {
            // check leaves the cursor at the end of the frame
            let len = buf.position() as usize;
            buf.set_position(0);
            let frame = Frame::parse(&mut buf).unwrap();
            println!("{frame:?}, {len} of {} bytes", bytes.len());
        }
        Err(Error::Incomplete) => println!("Incomplete"),
        Err(e) => println!("error: {e}"),
    }
}

fn main() {
    check_and_parse(b"+OK\r\n");
    check_and_parse(b"$5\r\nworld\r\n");
    check_and_parse(b"$-1\r\n");
    check_and_parse(b":42\r\n");
    check_and_parse(b"*2\r\n$3\r\nget\r\n$5\r\nhello\r\n");
    check_and_parse(b"*2\r\n$3\r\nget\r\n$5\r\nhel");
    check_and_parse(b"+OK\r\n$5\r\nworld\r\n");
    check_and_parse(b"hello\r\n");
}
$ cargo run -q --example frames
+OK\r\n: Simple("OK"), 5 of 5 bytes
$5\r\nworld\r\n: Bulk(b"world"), 11 of 11 bytes
$-1\r\n: Null, 5 of 5 bytes
:42\r\n: Integer(42), 5 of 5 bytes
*2\r\n$3\r\nget\r\n$5\r\nhello\r\n: Array([Bulk(b"get"), Bulk(b"hello")]), 24 of 24 bytes
*2\r\n$3\r\nget\r\n$5\r\nhel: Incomplete
+OK\r\n$5\r\nworld\r\n: Simple("OK"), 5 of 16 bytes
hello\r\n: error: protocol error; invalid frame type byte `104`
```

- `check` returned `Ok` for each whole frame, and left the cursor at its end: `buf.position()` is the frame's length. `set_position(0)` takes the cursor back to the start, and `parse` builds the `Frame`.
- A bulk string holds `Bytes`, which prints as `b"world"`. The array is the command `get hello`.
- `*2\r\n$3\r\nget\r\n$5\r\nhel` is the start of a frame: `check` returned `Incomplete`, which means "not yet". More bytes may complete it.
- `+OK\r\n$5\r\nworld\r\n` holds two frames, and `check` stopped at the end of the first: 5 of 16 bytes. The rest is the next frame's.
- `hello\r\n` isn't a frame at all: 104 is `h`, and no frame type starts with it. That error is final; no more bytes will fix it.
- `escape_ascii()` prints the bytes with `\r` and `\n` spelled out.

## A buffer

"A single call to `TcpStream::read()` may return an arbitrary amount of data. It could contain an entire frame, a partial frame, or multiple frames." Reading frames needs a buffer: bytes go in at the back as they arrive, and whole frames come out at the front.

The buffer is a `BytesMut`, from the `bytes` crate: the mutable version of `Bytes`, which `read_buf` fills. In `examples/bytesmut.rs`, 16 bytes into a buffer made with room for 8:

```console runnable
$ cat examples/bytesmut.rs
use bytes::{Buf, BytesMut};
use tokio::io::AsyncReadExt;

#[tokio::main]
async fn main() {
    // two frames, 16 bytes, to read into a buffer of 8
    let mut reader: &[u8] = b"+OK\r\n$5\r\nworld\r\n";
    let mut buffer = BytesMut::with_capacity(8);
    println!("new: {:?}, capacity {}", buffer, buffer.capacity());

    for _ in 0..3 {
        let n = reader.read_buf(&mut buffer).await.unwrap();
        println!("read {n}: {:?}, capacity {}", buffer, buffer.capacity());
    }

    // the first frame, +OK\r\n, is 5 bytes
    buffer.advance(5);
    println!("advance(5): {:?}, capacity {}", buffer, buffer.capacity());
}
$ cargo run -q --example bytesmut
new: b"", capacity 8
read 8: b"+OK\r\n$5\r", capacity 8
read 8: b"+OK\r\n$5\r\nworld\r\n", capacity 72
read 0: b"+OK\r\n$5\r\nworld\r\n", capacity 72
advance(5): b"$5\r\nworld\r\n", capacity 67
```

- `with_capacity(8)` makes room for 8 bytes, and holds none: `b""`.
- The first `read_buf` filled the 8. The second found no room left, and the `BytesMut` grew, to a capacity of 72, with the other 8 bytes after the first. The third read 0: the reader was at its end.
- `advance(5)`, from the `Buf` trait, dropped the first frame, `+OK\r\n`, from the front. The second frame is at the front now, ready for `Frame::check`. The capacity counts from the new front: 67.
- `read_buf` takes a buffer that implements `BufMut`, and moves the buffer's end itself: "When passing a `T: BufMut` to `read_buf()`, the buffer's internal cursor is automatically updated by `read_buf`."

With `read` and a `Vec<u8>`, all that is yours to do: "We must make sure to pass the empty portion of the buffer to `read()`. Otherwise, we would overwrite buffered data. If our buffer gets filled up, we must grow the buffer in order to keep reading."

- And the `Vec` must be zeroed first, since `read` takes a `&mut [u8]` of initialized bytes: `vec![0; 4096]` "allocates an array of 4096 bytes and writes zero to every entry."
- A `BytesMut` leaves its room as it is, and never lets you read the bytes nobody wrote: "This lets us avoid the initialization step."

## A Connection of your own

The tutorial's `Connection`, in my-redis. It goes in `src/connection.rs`, and `src/lib.rs` makes it a module of the package's library, which the programs in `src/bin` use as `my_redis::connection`:

```console runnable
$ cat src/lib.rs
pub mod connection;
$ cat src/connection.rs
use bytes::{Buf, BytesMut};
use mini_redis::frame::Error::Incomplete;
use mini_redis::{Frame, Result};
use std::io::Cursor;
use tokio::io::{self, AsyncReadExt, AsyncWriteExt, BufWriter};
use tokio::net::TcpStream;

pub struct Connection {
    stream: BufWriter<TcpStream>,
    buffer: BytesMut,
}

impl Connection {
    pub fn new(stream: TcpStream) -> Connection {
        Connection {
            stream: BufWriter::new(stream),
            // Allocate the buffer with 4kb of capacity.
            buffer: BytesMut::with_capacity(4096),
        }
    }

    /// Read a frame from the connection.
    ///
    /// Returns `None` if EOF is reached
    pub async fn read_frame(&mut self) -> Result<Option<Frame>> {
        loop {
            // Attempt to parse a frame from the buffered data. If
            // enough data has been buffered, the frame is
            // returned.
            if let Some(frame) = self.parse_frame()? {
                return Ok(Some(frame));
            }

            // There is not enough buffered data to read a frame.
            // Attempt to read more data from the socket.
            //
            // On success, the number of bytes is returned. `0`
            // indicates "end of stream".
            if 0 == self.stream.read_buf(&mut self.buffer).await? {
                // The remote closed the connection. For this to be
                // a clean shutdown, there should be no data in the
                // read buffer. If there is, this means that the
                // peer closed the socket while sending a frame.
                if self.buffer.is_empty() {
                    return Ok(None);
                } else {
                    return Err("connection reset by peer".into());
                }
            }
        }
    }

    fn parse_frame(&mut self) -> Result<Option<Frame>> {
        // Create the `T: Buf` type.
        let mut buf = Cursor::new(&self.buffer[..]);

        // Check whether a full frame is available
        match Frame::check(&mut buf) {
            Ok(_) => {
                // Get the byte length of the frame
                let len = buf.position() as usize;

                // Reset the internal cursor for the
                // call to `parse`.
                buf.set_position(0);

                // Parse the frame
                let frame = Frame::parse(&mut buf)?;

                // Discard the frame from the buffer
                self.buffer.advance(len);

                // Return the frame to the caller.
                Ok(Some(frame))
            }
            // Not enough data has been buffered
            Err(Incomplete) => Ok(None),
            // An error was encountered
            Err(e) => Err(e.into()),
        }
    }

    /// Write a frame to the connection.
    pub async fn write_frame(&mut self, frame: &Frame) -> io::Result<()> {
        match frame {
            Frame::Simple(val) => {
                self.stream.write_u8(b'+').await?;
                self.stream.write_all(val.as_bytes()).await?;
                self.stream.write_all(b"\r\n").await?;
            }
            Frame::Error(val) => {
                self.stream.write_u8(b'-').await?;
                self.stream.write_all(val.as_bytes()).await?;
                self.stream.write_all(b"\r\n").await?;
            }
            Frame::Integer(val) => {
                self.stream.write_u8(b':').await?;
                self.write_decimal(*val).await?;
            }
            Frame::Null => {
                self.stream.write_all(b"$-1\r\n").await?;
            }
            Frame::Bulk(val) => {
                let len = val.len();

                self.stream.write_u8(b'$').await?;
                self.write_decimal(len as u64).await?;
                self.stream.write_all(val).await?;
                self.stream.write_all(b"\r\n").await?;
            }
            Frame::Array(_val) => unimplemented!(),
        }

        self.stream.flush().await;

        Ok(())
    }

    /// Writes a number in decimal, then \r\n.
    async fn write_decimal(&mut self, val: u64) -> io::Result<()> {
        self.stream.write_all(val.to_string().as_bytes()).await?;
        self.stream.write_all(b"\r\n").await?;
        Ok(())
    }
}
$ cargo build -q
warning: unused `Result` that must be used
   --> src/connection.rs:114:9
    |
114 |         self.stream.flush().await;
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: this `Result` may be an `Err` variant, which should be handled
    = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
    |
114 |         let _ = self.stream.flush().await;
    |         +++++++
```

- `stream` is the socket, inside a `BufWriter`, for writing (below). A `BufWriter` reads too, straight from the socket.
- `read_frame` loops. It tries to take a frame from the buffer first, and reads only when there isn't a whole one there.
- A read of 0 is the end of the stream. With nothing buffered, that's a clean end: `Ok(None)`. With part of a frame buffered, the peer "closed the socket while sending a frame": an error.
- `parse_frame` is `examples/frames.rs` with one more step: `self.buffer.advance(len)` drops the frame from the buffer once it's parsed. `Incomplete` becomes `Ok(None)`, and `read_frame` reads some more.
- `write_frame` writes each kind of frame as the wire showed it. Arrays, which a server never sends, aren't done: `unimplemented!()` panics.
- `write_decimal` writes a number in digits, then `\r\n`: the `5\r\n` of `$5\r\n`.

The build's warning: `flush()` returns a `Result`, and the line throws it away, so a flush that failed would go unseen. `?` passes the error on:

```console runnable
$ grep -n 'flush()' src/connection.rs
114:        self.stream.flush().await?;
$ cargo build -q
```

## The server on it

In `src/bin/server.rs`, `Connection` now comes from the package's library, not from mini-redis:

```console runnable
$ sed -n '1,6p' src/bin/server.rs
use bytes::Bytes;
use mini_redis::Frame;
use my_redis::connection::Connection;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use tokio::net::{TcpListener, TcpStream};
$ sed -n '/^async fn process/,/while let/p' src/bin/server.rs
async fn process(socket: TcpStream, db: Db) {
    use mini_redis::Command::{self, Get, Set};

    // our Connection, from src/connection.rs, reads and writes the frames
    let mut connection = Connection::new(socket);

    while let Some(frame) = connection.read_frame().await.unwrap() {
$ mini-redis-cli --port 8080 set hello world
OK
$ mini-redis-cli --port 8080 get hello
"world"
$ mini-redis-cli --port 8080 get nope
(nil)
```

- Nothing else changed: the server calls `read_frame` and `write_frame`, as it did on mini-redis's `Connection`.
- `cargo run --bin server` in one terminal; the client in another.

## What each read brings

To watch, a line in `read_frame` prints how many bytes each `read_buf` brought, and how many are buffered then. Five clients, one after another:

```console runnable
$ sed -n '/let n = self.stream.read_buf/,/if 0 == n/p' src/connection.rs
            let n = self.stream.read_buf(&mut self.buffer).await?;
            eprintln!("read {n} bytes, {} buffered", self.buffer.len());
            if 0 == n {
$ mini-redis-cli --port 8080 set hello world
OK
$ { printf '*2\r\n$3\r\nget\r\n$5\r\nhel'; sleep 1; printf 'lo\r\n'; } | timeout 5 nc -N 127.0.0.1 8080 | od -c
0000000   $   5  \r  \n   w   o   r   l   d  \r  \n
0000013
$ printf '*2\r\n$3\r\nget\r\n$5\r\nhello\r\n*2\r\n$3\r\nget\r\n$4\r\nnope\r\n' | timeout 5 nc -N 127.0.0.1 8080 | od -c
0000000   $   5  \r  \n   w   o   r   l   d  \r  \n   $   -   1  \r  \n
0000020
$ printf '*2\r\n$3\r\nget\r\n$5\r\nhel' | timeout 5 nc -N 127.0.0.1 8080; echo "exit status: $?"
exit status: 0
$ mini-redis-cli --port 8080 get hello
"world"
```

The server's terminal:

```console runnable
$ cargo run -q --bin server
Listening
Accepted
read 35 bytes, 35 buffered
read 0 bytes, 0 buffered
Accepted
read 20 bytes, 20 buffered
read 4 bytes, 24 buffered
read 0 bytes, 0 buffered
Accepted
read 47 bytes, 47 buffered
read 0 bytes, 0 buffered
Accepted
read 20 bytes, 20 buffered
read 0 bytes, 20 buffered

thread 'tokio-rt-worker' (321640) panicked at src/bin/server.rs:36:59:
called `Result::unwrap()` on an `Err` value: "connection reset by peer"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Accepted
read 24 bytes, 24 buffered
read 0 bytes, 0 buffered
```

- `set hello world`: one read of 35 bytes, a whole frame. After the reply, a read of 0 with nothing buffered: the client had closed, cleanly.
- The `get` sent in two pieces, a second apart: the first read brought 20 bytes, `Incomplete`, so `read_frame` read again. 4 more made the frame's 24.
- Two `get`s in one write: one read of 47 bytes, both frames. The first `read_frame` returned the first frame; the second found the other already buffered, and didn't read. Then the end.
- The frame cut short: 20 bytes, then the end, with the 20 still buffered. `read_frame` returned the error, and `process`'s `.unwrap()` panicked. The task ended, and dropped the connection: `nc` saw it close, with exit status 0.
- The server carried on. A panic in a spawned task ends that task, not the server: the last `get` was answered.

## Writing, and flush

"In order to minimize `write` syscalls, writes will be buffered." `write_frame` writes a bulk string in five pieces: `$`, the digits, `\r\n`, the bytes, `\r\n`. Straight to the socket, each would be a system call of its own: "it would not be advisable to issue single byte writes without the intermediate buffer."

"A BufWriter keeps an in-memory buffer of data and writes it to an underlying writer in large, infrequent batches." A write to it goes into the buffer, and `flush` writes what the buffer holds to the socket. Without the `flush`:

```console runnable
$ grep -n 'flush()' src/connection.rs
114:        // self.stream.flush().await?;
$ timeout 5 mini-redis-cli --port 8080 set hello world; echo "exit status: $?"
exit status: 124
```

- The reply never left the server. It sat in the `BufWriter`'s buffer, which nothing more came to fill, and the client waited for it until `timeout` stopped it.
- "Before returning, we want the frame to be written to the socket. The call to `flush()` writes any data pending in the buffer to the socket."
- A `BufWriter` dropped with bytes in it loses them: "When the BufWriter is dropped, the contents of its buffer will be discarded."

The tutorial weighed the other way: no `flush` in `write_frame`, and a `flush` on `Connection` for the caller, who could queue several frames and send them in one write. "Doing this complicates the `Connection` API."

## Check yourself

```quiz
id: partial-read
question: "In `read_frame`, `read_buf` brought 20 bytes: `*2\\r\\n$3\\r\\nget\\r\\n$5\\r\\nhel`. What happens next?"
options:
  - text: "`parse_frame` finds no whole frame, and returns `Ok(None)`; the 20 bytes stay buffered, and `read_frame` reads again"
    correct: true
  - text: "`read_frame` returns an error: the frame is broken"
    why: "It's only incomplete. The server's log showed 4 more bytes completing it."
  - text: "`read_frame` returns the frame it has, without `hello`"
    why: "A frame comes out whole or not at all: `check` said `Incomplete`."
explain: "\"If a partial frame is received, the data is buffered and more data is read from the socket.\""
```

```quiz
id: two-frames
question: "One read brought two whole frames. What does `read_frame` do with them?"
options:
  - text: "Returns the first; the second stays in the buffer, and the next `read_frame` returns it without reading"
    correct: true
  - text: "Returns both, as an array"
    why: "It returns one `Frame`. The two `get`s came back as two replies."
  - text: "Returns the first, and drops the rest of the read"
    why: "`advance(len)` drops only the first frame's bytes. The second `get` was answered."
explain: "\"If multiple frames are received, the first frame is returned and the rest of the data is buffered until the next call to `read_frame`.\""
```

```quiz
id: check-position
question: "`Frame::check` returned `Ok` on `+OK\\r\\n$5\\r\\nworld\\r\\n`. What is `buf.position()` then?"
options:
  - text: "5: the end of the first frame, and so its length"
    correct: true
  - text: "16: the end of the bytes"
    why: "`check` stops at the end of one frame: \"5 of 16 bytes\"."
  - text: "2: the number of frames"
    why: "It's a position in bytes, which `advance` then drops."
explain: "`check` leaves the cursor at the end of the frame; `parse` starts again from 0."
```

```quiz
id: end-mid-frame
question: "`read_buf` returned 0, with 20 bytes still in the buffer. What does it mean?"
options:
  - text: "The peer closed in the middle of a frame: an error"
    correct: true
  - text: "A clean end of the stream"
    why: "That's a 0 with nothing buffered: `Ok(None)`."
  - text: "Nothing has arrived yet; read again"
    why: "A read with nothing yet waits at its `.await`. 0 is the end: every read from now on returns 0."
explain: "The server's log: `read 0 bytes, 20 buffered`, then \"connection reset by peer\"."
```

```quiz
id: bytesmut-grows
question: "A `BytesMut::with_capacity(8)` holds 8 bytes, and `read_buf` reads into it again. What happens?"
options:
  - text: "The buffer grows, and the read goes into the new room"
    correct: true
  - text: "`read_buf` returns 0"
    why: "That would read as the end of the stream. The second read brought 8 bytes."
  - text: "The read overwrites the front of the buffer"
    why: "The new bytes went after the first 8: `b\"+OK\\r\\n$5\\r\\nworld\\r\\n\"`."
explain: "Capacity 8, then 72. With a `Vec` and `read`, growing it is yours to do."
```

```quiz
id: no-flush
question: "`write_frame` without its `flush()`: what did the client get?"
options:
  - text: "Nothing: the reply stayed in the `BufWriter`'s buffer, and the client waited until `timeout` stopped it"
    correct: true
  - text: "The reply, a little later"
    why: "Exit status 124: it never came."
  - text: "An error from the server"
    why: "Nothing failed. The bytes just never left the buffer."
explain: "\"The call to `flush()` writes any data pending in the buffer to the socket.\""
```

```quiz
id: why-bufwriter
question: "Why does `Connection` write through a `BufWriter`, not straight to the `TcpStream`?"
options:
  - text: "`write_frame` writes a frame in pieces; the `BufWriter` collects them, and the `flush` sends them in one write"
    correct: true
  - text: "A `TcpStream` has no `write_u8`"
    why: "`AsyncWriteExt` gives every writer one: \"They are available on `TcpStream` as well\"."
  - text: "So the replies reach the client sooner"
    why: "It holds them until the `flush`. What it saves is the system calls for each piece."
explain: "\"In order to minimize `write` syscalls, writes will be buffered.\""
```

```command
id: od-bytes
question: "Print the bytes of the file `set.bin` as characters, with `\\r` and `\\n` spelled out."
accept: ["od -c set.bin"]
pattern: '^od -c (\./)?set\.bin$'
placeholder: od …
```

```command
id: run-example
question: "Run the package's example `frames`, from `examples/frames.rs`."
accept: ["cargo run --example frames"]
pattern: '^cargo run( -q| --quiet)? --example( |=)frames$'
placeholder: cargo run …
```

## Practice

```task
id: frame-reader
title: Frames from any reader
goal: |
  `~/lab/frame-reader` has a `FrameReader`, in `src/lib.rs`: the lesson's `read_frame` for any reader, not only a socket. But its `read_frame` reads once, and returns the frame that one read completes, or `None`. `cargo run` sends it a `get hello` frame in two pieces, then a `+OK` frame, and prints what it reads: it stops at the first piece.

  Make `read_frame` return the next whole frame, however many reads that takes; `None` at a clean end of the stream; and an error if the stream ends in the middle of a frame. `cargo run` then prints:

  ```
  Array([Bulk(b"get"), Bulk(b"hello")])
  Simple("OK")
  the end
  ```

  A test also sends two frames in one write, and a frame cut short.
hints:
  - "Loop, and try `parse_frame` before each read: one read can bring two frames, and the second is in the buffer already."
  - "`read_buf` returning 0 is the end of the stream. An empty buffer then is a clean end; bytes in it are a frame cut short: `return Err(\"connection reset by peer\".into());`."
folder: /home/learner/lab/frame-reader
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/frame-reader/Cargo.toml ]; then
    pkg /home/learner/lab/frame-reader 'bytes = "1.12.1"'
    cat > /home/learner/lab/frame-reader/src/lib.rs <<'RS'
  use bytes::{Buf, BytesMut};
  use mini_redis::Frame;
  use mini_redis::frame::Error::Incomplete;
  use std::io::Cursor;
  use tokio::io::{AsyncRead, AsyncReadExt};

  /// Reads Redis frames from any reader: a socket, a file, an in-memory pipe.
  pub struct FrameReader<R> {
      reader: R,
      buffer: BytesMut,
  }

  impl<R: AsyncRead + Unpin> FrameReader<R> {
      pub fn new(reader: R) -> FrameReader<R> {
          FrameReader {
              reader,
              buffer: BytesMut::with_capacity(4096),
          }
      }

      /// Reads the next frame: None at the end of the stream, an error if the stream ends in
      /// the middle of a frame.
      pub async fn read_frame(&mut self) -> mini_redis::Result<Option<Frame>> {
          // one read, and the frame it completes, if any
          self.reader.read_buf(&mut self.buffer).await?;
          self.parse_frame()
      }

      /// Takes a whole frame from the front of the buffer, if there is one.
      fn parse_frame(&mut self) -> mini_redis::Result<Option<Frame>> {
          let mut buf = Cursor::new(&self.buffer[..]);
          match Frame::check(&mut buf) {
              Ok(()) => {
                  let len = buf.position() as usize;
                  buf.set_position(0);
                  let frame = Frame::parse(&mut buf)?;
                  self.buffer.advance(len);
                  Ok(Some(frame))
              }
              Err(Incomplete) => Ok(None),
              Err(e) => Err(e.into()),
          }
      }
  }
  RS
    cat > /home/learner/lab/frame-reader/src/main.rs <<'RS'
  use frame_reader::FrameReader;
  use std::time::Duration;
  use tokio::io::{self, AsyncWriteExt};

  #[tokio::main]
  async fn main() {
      let (mut writer, reader) = io::duplex(64);
      tokio::spawn(async move {
          // a frame in two pieces, a moment apart, then a whole one; then the end
          writer.write_all(b"*2\r\n$3\r\nget\r\n$5\r\nhel").await.unwrap();
          tokio::time::sleep(Duration::from_millis(100)).await;
          writer.write_all(b"lo\r\n+OK\r\n").await.unwrap();
      });

      let mut frames = FrameReader::new(reader);
      loop {
          match frames.read_frame().await {
              Ok(Some(frame)) => println!("{frame:?}"),
              Ok(None) => {
                  println!("the end");
                  break;
              }
              Err(e) => {
                  println!("error: {e}");
                  break;
              }
          }
      }
  }
  RS
  fi
checks:
  - name: cargo run reads both frames, then the end
    run: |
      cd /home/learner/lab/frame-reader || exit 1
      cargo build -q 2>/var/cache/sy-grade/frame-reader.err || { grep -m 1 -E '^error' /var/cache/sy-grade/frame-reader.err; exit 0; }
      timeout 10 ./target/debug/frame-reader 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 10s"
    expect: |
      Array([Bulk(b"get"), Bulk(b"hello")])
      Simple("OK")
      the end
    timeout: 300
  - name: frames in pieces, two in one write, and one cut short
    run: |
      # paused time: a read_frame that waits for bytes that never come fails the timeout at once
      d=/var/cache/sy-grade/frame-reader
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/frame-reader/src /home/learner/lab/frame-reader/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/frames.rs <<'RS'
      use frame_reader::FrameReader;
      use std::time::Duration;
      use tokio::io::{self, AsyncWriteExt};
      use tokio::time::{sleep, timeout};

      async fn next(frames: &mut FrameReader<io::DuplexStream>) -> String {
          let read = timeout(Duration::from_secs(60), frames.read_frame()).await;
          match read.expect("read_frame waited for bytes that never came") {
              Ok(Some(frame)) => format!("{frame:?}"),
              Ok(None) => "the end".to_string(),
              Err(_) => "error".to_string(),
          }
      }

      #[tokio::test(start_paused = true)]
      async fn pieces_two_at_once_and_cut_short() {
          // a frame in three pieces, then the end
          let (mut writer, reader) = io::duplex(64);
          let mut frames = FrameReader::new(reader);
          tokio::spawn(async move {
              for piece in [&b"*2\r\n$3\r"[..], b"\nget\r\n$5\r\nhe", b"llo\r\n"] {
                  writer.write_all(piece).await.unwrap();
                  sleep(Duration::from_millis(10)).await;
              }
          });
          assert_eq!(next(&mut frames).await, r#"Array([Bulk(b"get"), Bulk(b"hello")])"#);
          assert_eq!(next(&mut frames).await, "the end");

          // two frames in one write, with the writer still open
          let (mut writer, reader) = io::duplex(64);
          let mut frames = FrameReader::new(reader);
          writer.write_all(b"+OK\r\n:42\r\n").await.unwrap();
          assert_eq!(next(&mut frames).await, r#"Simple("OK")"#);
          assert_eq!(next(&mut frames).await, "Integer(42)");

          // a frame cut short
          let (mut writer, reader) = io::duplex(64);
          let mut frames = FrameReader::new(reader);
          writer.write_all(b"$5\r\nwor").await.unwrap();
          drop(writer);
          assert_eq!(next(&mut frames).await, "error");
      }
      RS
      if timeout 100 cargo test -q --test frames >/dev/null 2>&1; then echo "every frame, and every end"; else echo "the test fails"; fi
    expect: "every frame, and every end"
    timeout: 300
solution: |
  cd /home/learner/lab/frame-reader
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        // one read, and the frame it completes, if any
          self.reader.read_buf(&mut self.buffer).await?;
          self.parse_frame()""", """        loop {
              // a whole frame in the buffer first: one read can bring several
              if let Some(frame) = self.parse_frame()? {
                  return Ok(Some(frame));
              }
              if 0 == self.reader.read_buf(&mut self.buffer).await? {
                  // the end: clean with nothing buffered, cut short with part of a frame
                  if self.buffer.is_empty() {
                      return Ok(None);
                  } else {
                      return Err("connection reset by peer".into());
                  }
              }
          }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: arrays
title: Commands out
goal: |
  `~/lab/arrays` has the lesson's `Connection`, in `src/lib.rs`, and a client in `src/main.rs` that sends `set framed yes` and `get framed` to a mini-redis server on port 6379, and prints the replies. A command goes out as an array frame, and `write_frame` doesn't write arrays: the client panics, ``not implemented``.

  Make `write_frame` write arrays: `*`, the number of entries, `\r\n`, then each entry, as the frame it is. With `mini-redis-server` running in another terminal, `cargo run` prints:

  ```
  set framed yes: Some(Simple("OK"))
  get framed: Some(Bulk(b"yes"))
  ```

  A test also checks the bytes of an array of a simple string, an integer, a null and a bulk string, and of an empty array.
hints:
  - "The start is like a bulk string's: `write_u8(b'*')`, then `write_decimal` of the number of entries."
  - "For each entry, `write_frame` itself would do, but an `async fn` can't call itself as it is: its future would have to contain itself. `Box::pin(self.write_frame(entry)).await?` puts the inner call's future on the heap."
  - "Or do as mini-redis does: move the arms for single values into a `write_value` without the flush, and call it for each entry."
folder: /home/learner/lab/arrays
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/arrays/Cargo.toml ]; then
    pkg /home/learner/lab/arrays 'bytes = "1.12.1"'
    cat > /home/learner/lab/arrays/src/lib.rs <<'RS'
  use bytes::{Buf, BytesMut};
  use mini_redis::frame::Error::Incomplete;
  use mini_redis::{Frame, Result};
  use std::io::Cursor;
  use tokio::io::{self, AsyncReadExt, AsyncWriteExt, BufWriter};
  use tokio::net::TcpStream;

  pub struct Connection {
      stream: BufWriter<TcpStream>,
      buffer: BytesMut,
  }

  impl Connection {
      pub fn new(stream: TcpStream) -> Connection {
          Connection {
              stream: BufWriter::new(stream),
              buffer: BytesMut::with_capacity(4096),
          }
      }

      /// Reads a frame: None at the end of the stream.
      pub async fn read_frame(&mut self) -> Result<Option<Frame>> {
          loop {
              if let Some(frame) = self.parse_frame()? {
                  return Ok(Some(frame));
              }
              if 0 == self.stream.read_buf(&mut self.buffer).await? {
                  if self.buffer.is_empty() {
                      return Ok(None);
                  } else {
                      return Err("connection reset by peer".into());
                  }
              }
          }
      }

      fn parse_frame(&mut self) -> Result<Option<Frame>> {
          let mut buf = Cursor::new(&self.buffer[..]);
          match Frame::check(&mut buf) {
              Ok(_) => {
                  let len = buf.position() as usize;
                  buf.set_position(0);
                  let frame = Frame::parse(&mut buf)?;
                  self.buffer.advance(len);
                  Ok(Some(frame))
              }
              Err(Incomplete) => Ok(None),
              Err(e) => Err(e.into()),
          }
      }

      /// Writes a frame to the connection.
      pub async fn write_frame(&mut self, frame: &Frame) -> io::Result<()> {
          match frame {
              Frame::Simple(val) => {
                  self.stream.write_u8(b'+').await?;
                  self.stream.write_all(val.as_bytes()).await?;
                  self.stream.write_all(b"\r\n").await?;
              }
              Frame::Error(val) => {
                  self.stream.write_u8(b'-').await?;
                  self.stream.write_all(val.as_bytes()).await?;
                  self.stream.write_all(b"\r\n").await?;
              }
              Frame::Integer(val) => {
                  self.stream.write_u8(b':').await?;
                  self.write_decimal(*val).await?;
              }
              Frame::Null => {
                  self.stream.write_all(b"$-1\r\n").await?;
              }
              Frame::Bulk(val) => {
                  self.stream.write_u8(b'$').await?;
                  self.write_decimal(val.len() as u64).await?;
                  self.stream.write_all(val).await?;
                  self.stream.write_all(b"\r\n").await?;
              }
              Frame::Array(_val) => unimplemented!(),
          }

          self.stream.flush().await?;
          Ok(())
      }

      /// Writes a number in decimal, then \r\n.
      async fn write_decimal(&mut self, val: u64) -> io::Result<()> {
          self.stream.write_all(val.to_string().as_bytes()).await?;
          self.stream.write_all(b"\r\n").await?;
          Ok(())
      }
  }
  RS
    cat > /home/learner/lab/arrays/src/main.rs <<'RS'
  use arrays::Connection;
  use bytes::Bytes;
  use mini_redis::Frame;
  use tokio::net::TcpStream;

  /// A command as a client sends it: an array of bulk strings.
  fn command(words: &[&str]) -> Frame {
      Frame::Array(
          words
              .iter()
              .map(|word| Frame::Bulk(Bytes::copy_from_slice(word.as_bytes())))
              .collect(),
      )
  }

  #[tokio::main]
  async fn main() -> mini_redis::Result<()> {
      let socket = TcpStream::connect("127.0.0.1:6379").await?;
      let mut connection = Connection::new(socket);

      for words in [&["set", "framed", "yes"][..], &["get", "framed"]] {
          connection.write_frame(&command(words)).await?;
          let reply = connection.read_frame().await?;
          println!("{}: {reply:?}", words.join(" "));
      }
      Ok(())
  }
  RS
  fi
checks:
  - name: the commands go out, and the replies come back
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/arrays || exit 1
      cargo build -q 2>/var/cache/sy-grade/arrays.err || { grep -m 1 -E '^error' /var/cache/sy-grade/arrays.err; exit 0; }
      server 6379 || exit 0
      timeout 10 ./target/debug/arrays 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 10s"
      stop_server
    expect: |
      set framed yes: Some(Simple("OK"))
      get framed: Some(Bulk(b"yes"))
    timeout: 300
  - name: an array's bytes, and an empty array's
    run: |
      d=/var/cache/sy-grade/arrays
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/arrays/src /home/learner/lab/arrays/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/arrays.rs <<'RS'
      use arrays::Connection;
      use bytes::Bytes;
      use mini_redis::Frame;
      use tokio::io::AsyncReadExt;
      use tokio::net::{TcpListener, TcpStream};

      /// What write_frame sends for frame, as the other end of a socket reads it.
      async fn bytes_of(frame: Frame) -> String {
          let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
          let addr = listener.local_addr().unwrap();
          let (client, accepted) = tokio::join!(TcpStream::connect(addr), listener.accept());
          let mut connection = Connection::new(client.unwrap());
          connection.write_frame(&frame).await.unwrap();
          drop(connection);
          let (mut socket, _) = accepted.unwrap();
          let mut got = Vec::new();
          socket.read_to_end(&mut got).await.unwrap();
          got.escape_ascii().to_string()
      }

      #[tokio::test]
      async fn array_bytes() {
          let frame = Frame::Array(vec![
              Frame::Simple("OK".to_string()),
              Frame::Integer(42),
              Frame::Null,
              Frame::Bulk(Bytes::from_static(b"x")),
          ]);
          assert_eq!(bytes_of(frame).await, r"*4\r\n+OK\r\n:42\r\n$-1\r\n$1\r\nx\r\n");
          assert_eq!(bytes_of(Frame::Array(vec![])).await, r"*0\r\n");
      }
      RS
      if timeout 100 cargo test -q --test arrays >/dev/null 2>&1; then echo "the bytes are right"; else echo "the test fails"; fi
    expect: "the bytes are right"
    timeout: 300
solution: |
  cd /home/learner/lab/arrays
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""            Frame::Array(_val) => unimplemented!(),""", """            Frame::Array(val) => {
                  self.stream.write_u8(b'*').await?;
                  self.write_decimal(val.len() as u64).await?;
                  for entry in val {
                      // an async fn that calls itself needs the inner call boxed
                      Box::pin(self.write_frame(entry)).await?;
                  }
              }""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: lines
title: A line at a time
goal: |
  `~/lab/lines` has a `LineReader`, in `src/lib.rs`, for a protocol simpler than Redis's: each frame is a line, ended by `\n`. But its `read_line` returns whatever one read brings, as one line. `cargo run` sends it two lines in three pieces, and prints what it reads:

  ```
  line: "hel"
  line: "lo\nwor"
  line: "ld"
  the end
  ```

  Make `read_line` return the next whole line, without its `\n`, however many reads that takes; `None` at a clean end of the stream; and an error if the stream ends in the middle of a line. `cargo run` then prints:

  ```
  line: "hello"
  line: "world"
  the end
  ```

  A test also sends an empty line, two lines in one write, and a line cut short.
hints:
  - "Look for a `\\n` in the buffer before each read: `self.buffer.iter().position(|&b| b == b'\\n')`."
  - "`self.buffer.split_to(end + 1)` takes the line and its `\\n` off the front of the buffer, as a `BytesMut` of its own; `&line[..end]` leaves the `\\n` out."
  - "At a read of 0 with bytes buffered: `return Err(io::ErrorKind::UnexpectedEof.into());`."
folder: /home/learner/lab/lines
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lines/Cargo.toml ]; then
    pkg /home/learner/lab/lines 'bytes = "1.12.1"'
    cat > /home/learner/lab/lines/src/lib.rs <<'RS'
  use bytes::BytesMut;
  use tokio::io::{self, AsyncRead, AsyncReadExt};

  /// Reads lines, each ended by \n, from any reader.
  pub struct LineReader<R> {
      reader: R,
      buffer: BytesMut,
  }

  impl<R: AsyncRead + Unpin> LineReader<R> {
      pub fn new(reader: R) -> LineReader<R> {
          LineReader {
              reader,
              buffer: BytesMut::with_capacity(1024),
          }
      }

      /// Reads the next line, without its \n: None at the end of the stream, an error if the
      /// stream ends in the middle of a line.
      pub async fn read_line(&mut self) -> io::Result<Option<String>> {
          // whatever one read brings, as one line
          let n = self.reader.read_buf(&mut self.buffer).await?;
          if n == 0 {
              return Ok(None);
          }
          let line = self.buffer.split();
          Ok(Some(String::from_utf8_lossy(&line).trim_end_matches('\n').to_string()))
      }
  }
  RS
    cat > /home/learner/lab/lines/src/main.rs <<'RS'
  use lines::LineReader;
  use std::time::Duration;
  use tokio::io::{self, AsyncWriteExt};

  #[tokio::main]
  async fn main() -> io::Result<()> {
      let (mut writer, reader) = io::duplex(64);
      tokio::spawn(async move {
          // two lines, in three pieces, a moment apart; then the end
          for piece in [&b"hel"[..], b"lo\nwor", b"ld\n"] {
              writer.write_all(piece).await.unwrap();
              tokio::time::sleep(Duration::from_millis(100)).await;
          }
      });

      let mut lines = LineReader::new(reader);
      while let Some(line) = lines.read_line().await? {
          println!("line: {line:?}");
      }
      println!("the end");
      Ok(())
  }
  RS
  fi
checks:
  - name: cargo run reads both lines, then the end
    run: |
      cd /home/learner/lab/lines || exit 1
      cargo build -q 2>/var/cache/sy-grade/lines.err || { grep -m 1 -E '^error' /var/cache/sy-grade/lines.err; exit 0; }
      timeout 10 ./target/debug/lines 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 10s"
    expect: |
      line: "hello"
      line: "world"
      the end
    timeout: 300
  - name: lines in pieces, an empty one, two in one write, and one cut short
    run: |
      # paused time: a read_line that waits for bytes that never come fails the timeout at once
      d=/var/cache/sy-grade/lines
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/lines/src /home/learner/lab/lines/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/lines.rs <<'RS'
      use lines::LineReader;
      use std::time::Duration;
      use tokio::io::{self, AsyncWriteExt};
      use tokio::time::{sleep, timeout};

      async fn next(lines: &mut LineReader<io::DuplexStream>) -> String {
          let read = timeout(Duration::from_secs(60), lines.read_line()).await;
          match read.expect("read_line waited for bytes that never came") {
              Ok(Some(line)) => format!("{line:?}"),
              Ok(None) => "the end".to_string(),
              Err(_) => "error".to_string(),
          }
      }

      #[tokio::test(start_paused = true)]
      async fn pieces_two_at_once_and_cut_short() {
          // three lines, one of them empty, in three pieces; then the end
          let (mut writer, reader) = io::duplex(64);
          let mut lines = LineReader::new(reader);
          tokio::spawn(async move {
              for piece in [&b"fi"[..], b"rst\n\nse", b"cond\n"] {
                  writer.write_all(piece).await.unwrap();
                  sleep(Duration::from_millis(10)).await;
              }
          });
          assert_eq!(next(&mut lines).await, r#""first""#);
          assert_eq!(next(&mut lines).await, r#""""#);
          assert_eq!(next(&mut lines).await, r#""second""#);
          assert_eq!(next(&mut lines).await, "the end");

          // two lines in one write, with the writer still open
          let (mut writer, reader) = io::duplex(64);
          let mut lines = LineReader::new(reader);
          writer.write_all(b"a\nb\n").await.unwrap();
          assert_eq!(next(&mut lines).await, r#""a""#);
          assert_eq!(next(&mut lines).await, r#""b""#);

          // a line cut short
          let (mut writer, reader) = io::duplex(64);
          let mut lines = LineReader::new(reader);
          writer.write_all(b"last").await.unwrap();
          drop(writer);
          assert_eq!(next(&mut lines).await, "error");
      }
      RS
      if timeout 100 cargo test -q --test lines >/dev/null 2>&1; then echo "every line, and every end"; else echo "the test fails"; fi
    expect: "every line, and every end"
    timeout: 300
solution: |
  cd /home/learner/lab/lines
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        // whatever one read brings, as one line
          let n = self.reader.read_buf(&mut self.buffer).await?;
          if n == 0 {
              return Ok(None);
          }
          let line = self.buffer.split();
          Ok(Some(String::from_utf8_lossy(&line).trim_end_matches('\\n').to_string()))""", """        loop {
              // a whole line in the buffer first: one read can bring several
              if let Some(end) = self.buffer.iter().position(|&b| b == b'\\n') {
                  let line = self.buffer.split_to(end + 1);
                  return Ok(Some(String::from_utf8_lossy(&line[..end]).into_owned()));
              }
              if 0 == self.reader.read_buf(&mut self.buffer).await? {
                  // the end: clean with nothing buffered, cut short with part of a line
                  if self.buffer.is_empty() {
                      return Ok(None);
                  }
                  return Err(io::ErrorKind::UnexpectedEof.into());
              }
          }""")
  open(p, "w").write(t)
  PY
  cargo run
```
