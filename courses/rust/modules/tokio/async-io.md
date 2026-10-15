---
id: async-io
title: "Async I/O"
summary: "Reading and writing bytes with Tokio: `read`, `read_to_end`, `write`, `write_all` and `io::copy`, on files, in-memory pipes and sockets. Then an echo server, twice: with `io::copy` and a split socket, and by hand with `read` and `write_all`. On the way: the three ways to split a socket, why the write half needs a `shutdown`, why a task's buffer goes on the heap, and the loop that spins at full CPU when it misses `Ok(0)`."
minutes: 50
objectives:
  - "Read and write with `AsyncReadExt` and `AsyncWriteExt`, and tell `write` from `write_all`"
  - "Recognise `Ok(0)` from `read` as the end of the stream, and stop reading there"
  - "Split a socket with `TcpStream::split`, `into_split` or `io::split`, and copy between the halves with `io::copy`"
  - "Signal the end of what you send with `shutdown`, and explain what a peer waits for without it"
  - "Explain why a buffer held across an `.await` should be a `Vec`, not an array"
sources:
  - title: "Tokio tutorial, I/O"
    url: https://tokio.rs/tokio/tutorial/io
  - title: "tokio, Module tokio::io"
    url: https://docs.rs/tokio/latest/tokio/io/index.html
  - title: "tokio, Trait tokio::io::AsyncWriteExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncWriteExt.html
  - title: "tokio, Function tokio::io::copy"
    url: https://docs.rs/tokio/latest/tokio/io/fn.copy.html
  - title: "tokio, Function tokio::io::split"
    url: https://docs.rs/tokio/latest/tokio/io/fn.split.html
  - title: "tokio, Struct tokio::net::TcpStream"
    url: https://docs.rs/tokio/latest/tokio/net/struct.TcpStream.html
resources:
  - title: "tokio, Function tokio::io::copy_bidirectional"
    url: https://docs.rs/tokio/latest/tokio/io/fn.copy_bidirectional.html
    kind: reference
    note: "Copies both ways between two streams at once, and shuts each write side down when its read side ends: a proxy in one call."
  - title: "tokio, Function tokio::io::duplex"
    url: https://docs.rs/tokio/latest/tokio/io/fn.duplex.html
    kind: reference
    note: "An in-memory pipe with both ends, for tests of code that reads or writes streams."
  - title: "Tokio tutorial, the I/O code"
    url: https://github.com/tokio-rs/website/tree/master/tutorial-code/io/src
    kind: reference
    note: "The tutorial's echo servers, with `io::copy` and by hand."
---

## AsyncRead and AsyncWrite

"I/O in Tokio operates in much the same way as in `std`, but asynchronously." Two traits, `AsyncRead` and `AsyncWrite`, are implemented by files, sockets, standard input and output, and by `&[u8]` and `Vec<u8>`.

- You rarely call their own methods, any more than you call `poll`. You call the `async` methods of their extension traits, `AsyncReadExt` and `AsyncWriteExt`, and `.await` them.
- The extension traits have to be in scope: `use tokio::io::{AsyncReadExt, AsyncWriteExt};`.

The file examples run in `~/lab/tasks`, the scratch package.

## read

`read` fills as much of a buffer as it can, and returns how many bytes it read. A 16-byte file, read into a buffer of 10:

```console runnable
$ printf 'hello, async io\n' > foo.txt
$ cat src/main.rs
use tokio::fs::File;
use tokio::io::{self, AsyncReadExt};

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut f = File::open("foo.txt").await?;
    let mut buffer = [0; 10];

    // read up to 10 bytes
    let n = f.read(&mut buffer[..]).await?;

    println!("The bytes: {:?}", &buffer[..n]);
    Ok(())
}
$ cargo run -q
The bytes: [104, 101, 108, 108, 111, 44, 32, 97, 115, 121]
```

- `n` is 10: `read` returns at most the buffer's length. `&buffer[..n]` is the part it filled.
- `File::open` and `read` are Tokio's: `tokio::fs::File`, and `read` from `AsyncReadExt`. They hand the file work to a thread kept for blocking work, and the task waits at the `.await`.

Reading on, until it returns 0:

```console runnable
$ cat src/main.rs
use tokio::fs::File;
use tokio::io::{self, AsyncReadExt};

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut f = File::open("foo.txt").await?;
    let mut buffer = [0; 10];

    loop {
        let n = f.read(&mut buffer).await?;
        println!(
            "read {n} bytes: {:?}",
            String::from_utf8_lossy(&buffer[..n])
        );
        if n == 0 {
            break;
        }
    }
    // the end of the file stays the end
    println!("again: {} bytes", f.read(&mut buffer).await?);
    Ok(())
}
$ cargo run -q
read 10 bytes: "hello, asy"
read 6 bytes: "nc io\n"
read 0 bytes: ""
again: 0 bytes
```

- 10 bytes, then the last 6, then 0: "when `read()` returns `Ok(0)`, this signifies that the stream is closed."
- And it stays closed: "Any further calls to `read()` will complete immediately with `Ok(0)`."

## read_to_end

`read_to_end` reads until the end, appending to a `Vec<u8>`:

```console runnable
$ cat src/main.rs
use tokio::fs::File;
use tokio::io::{self, AsyncReadExt};

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut f = File::open("foo.txt").await?;
    let mut buffer = Vec::new();

    // read the whole file
    let n = f.read_to_end(&mut buffer).await?;
    println!("{n} bytes: {:?}", String::from_utf8_lossy(&buffer));
    Ok(())
}
$ cargo run -q
16 bytes: "hello, async io\n"
```

- It returned 16, the bytes it read. `read_to_string` is the same for a `String`, and fails if the bytes aren't UTF-8.

## write and write_all

`write` writes a buffer, and returns how many bytes it wrote:

```console runnable
$ cat src/main.rs
use tokio::fs::File;
use tokio::io::{self, AsyncWriteExt};

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut file = File::create("foo.txt").await?;

    // Writes some prefix of the byte string, but not necessarily all of it.
    let n = file.write(b"some bytes").await?;

    println!("Wrote the first {} bytes of 'some bytes'.", n);
    Ok(())
}
$ cargo run -q
Wrote the first 10 bytes of 'some bytes'.
$ cat foo.txt; echo
some bytes
```

- All 10 here. A file usually takes all of a small write, but `write` makes no promise: "Writes some prefix of the byte string, but not necessarily all of it."

A writer that can't take it all shows the difference. `io::duplex(4)` is an in-memory pipe that holds 4 bytes:

```console runnable
$ cat src/main.rs
use tokio::io::{self, AsyncReadExt, AsyncWriteExt};

#[tokio::main]
async fn main() -> io::Result<()> {
    // an in-memory pipe that holds at most 4 bytes at a time
    let (mut writer, mut reader) = io::duplex(4);

    let n = writer.write(b"some bytes").await?;
    println!("write: {n} of 10 bytes");

    // read in the background, so the pipe keeps emptying
    let read_all = tokio::spawn(async move {
        let mut got = Vec::new();
        reader.read_to_end(&mut got).await.unwrap();
        got
    });
    writer.write_all(b"| all of them").await?;
    drop(writer);
    let got = read_all.await.unwrap();
    println!("the reader got {:?}", String::from_utf8_lossy(&got));
    Ok(())
}
$ cargo run -q
write: 4 of 10 bytes
the reader got "some| all of them"
```

- `write` wrote 4 of the 10 bytes, and returned 4. The other 6 were never written; the code that ignores the count loses them.
- `write_all` writes the whole buffer, waiting while the pipe is full and writing again as the reader empties it. The reader got `some` and all of `| all of them`.
- Dropping `writer` ended the stream: the reader's `read_to_end` returned.

## io::copy

`tokio::io::copy` copies everything from a reader to a writer, until the reader's end:

```console runnable
$ cat src/main.rs
use tokio::fs::File;
use tokio::io;

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut reader: &[u8] = b"hello";
    let mut file = File::create("foo.txt").await?;

    let n = io::copy(&mut reader, &mut file).await?;
    println!("copied {n} bytes");
    Ok(())
}
$ cargo run -q
copied 5 bytes
$ cat foo.txt; echo
hello
```

- The reader is a `&[u8]`, `b"hello"`: "Note that this uses the fact that byte arrays also implement `AsyncRead`."
- It returns the number of bytes copied, 5.

## An echo server

An echo server sends back whatever it receives. "The client sends data to the server and receives the exact same data back." It goes in `~/lab/my-redis`, as `src/bin/echo-server-copy.rs`, on port 8082. A first try:

```console runnable
$ cat src/bin/echo-server-copy.rs
use tokio::io;
use tokio::net::TcpListener;

#[tokio::main]
async fn main() -> io::Result<()> {
    let listener = TcpListener::bind("127.0.0.1:8082").await?;

    loop {
        let (mut socket, _) = listener.accept().await?;

        tokio::spawn(async move {
            // This fails to compile
            io::copy(&mut socket, &mut socket).await
        });
    }
}
$ cargo build -q --bin echo-server-copy
error[E0499]: cannot borrow `socket` as mutable more than once at a time
  --> src/bin/echo-server-copy.rs:13:35
   |
13 |             io::copy(&mut socket, &mut socket).await
   |             -------- -----------  ^^^^^^^^^^^ second mutable borrow occurs here
   |             |        |
   |             |        first mutable borrow occurs here
   |             first borrow later used by call
```

- E0499: `io::copy` takes the reader and the writer as `&mut`, and they're the same `socket`. "This single value implements **both** `AsyncRead` and `AsyncWrite`." It can't be borrowed mutably twice at once.

The socket has to be split into a read half and a write half:

```console runnable
$ sed -n '/tokio::spawn/,/});/p' src/bin/echo-server-copy.rs
        tokio::spawn(async move {
            let (mut rd, mut wr) = socket.split();

            if io::copy(&mut rd, &mut wr).await.is_err() {
                eprintln!("failed to copy");
            }
        });
$ printf 'hello\nworld\n' | timeout 5 nc -N 127.0.0.1 8082
hello
world
```

- `socket.split()` borrows the socket and returns a reader and a writer, `rd` and `wr`. `io::copy` reads from one and writes to the other.
- `nc -N` sent `hello` and `world`, then shut down its sending side; the server copied both back. Its `io::copy` then read the end of the stream and returned, the task ended and dropped the socket, and `nc` saw the server close.
- To try it: `cargo run --bin echo-server-copy` in one terminal, and `nc 127.0.0.1 8082` in another, where each line you type comes back.

## Splitting

There are three ways to split, which differ in what the halves can do:

- `TcpStream::split` borrows the stream: "Because a reference is used, both handles must stay on the **same** task that `split()` was called from." It costs nothing, which is why the echo task uses it.
- `TcpStream::into_split` takes the stream and returns owned halves, which can go to different tasks, "at the cost of only an `Arc`."
- `io::split` works for any type that's both `AsyncRead` and `AsyncWrite`, and its halves can go to different tasks too: "internally `io::split` uses an `Arc` and a `Mutex`."

The tutorial's client uses `io::split`, and writes from a task of its own while `main` reads. In `src/bin/echo-client.rs`:

```console runnable
$ cat src/bin/echo-client.rs
use tokio::io::{self, AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

#[tokio::main]
async fn main() -> io::Result<()> {
    let socket = TcpStream::connect("127.0.0.1:8082").await?;
    let (mut rd, mut wr) = io::split(socket);

    // Write data in the background
    tokio::spawn(async move {
        wr.write_all(b"hello\r\n").await?;
        wr.write_all(b"world\r\n").await?;

        // Explicitly shut down the write half to signal EOF to the peer;
        // `io::split` does not close the connection on drop.
        wr.shutdown().await?;

        // Sometimes, the rust type inferencer needs
        // a little help
        Ok::<_, io::Error>(())
    });

    let mut buf = vec![0; 128];

    loop {
        let n = rd.read(&mut buf).await?;

        if n == 0 {
            break;
        }

        println!("GOT {:?}", &buf[..n]);
    }

    Ok(())
}
$ cargo run -q --bin echo-client
GOT [104, 101, 108, 108, 111, 13, 10, 119, 111, 114, 108, 100, 13, 10]
```

- The writing task sends two lines, then `wr.shutdown()`: the end of what this side sends. The server's `io::copy` sees it as the end of the stream.
- `main` reads until `read` returns 0. The 14 bytes came back in one read here; TCP doesn't keep the writes apart, so another run may read them in two.
- `Ok::<_, io::Error>(())` names the error type of the block, which the `?`s can't decide alone.

Without the `shutdown`:

```console runnable
$ grep -n 'shutdown()' src/bin/echo-client.rs
16:        // wr.shutdown().await?;
$ timeout 5 cargo run -q --bin echo-client; echo "exit status: $?"
GOT [104, 101, 108, 108, 111, 13, 10, 119, 111, 114, 108, 100, 13, 10]
exit status: 124
```

- The echo came back, and then nothing: the server never saw the end of the stream, so it never stopped copying, and the client's `read` waited for a 0 that never came.
- "`io::split` does not close the connection on drop." The writing task ended and dropped `wr`, and the connection stayed open: `rd` still holds it.

## By hand: read and write_all

The second echo server copies by hand, in `src/bin/echo-server.rs`:

```console runnable
$ cat src/bin/echo-server.rs
use tokio::io::{self, AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

#[tokio::main]
async fn main() -> io::Result<()> {
    let listener = TcpListener::bind("127.0.0.1:8082").await?;

    loop {
        let (mut socket, _) = listener.accept().await?;

        tokio::spawn(async move {
            let mut buf = vec![0; 1024];

            loop {
                match socket.read(&mut buf).await {
                    // Return value of `Ok(0)` signifies that the remote has
                    // closed
                    Ok(0) => return,
                    Ok(n) => {
                        // Copy the data back to socket
                        if socket.write_all(&buf[..n]).await.is_err() {
                            // Unexpected socket error. There isn't much we can
                            // do here so just stop processing.
                            return;
                        }
                    }
                    Err(_) => {
                        // Unexpected socket error. There isn't much we can do
                        // here so just stop processing.
                        return;
                    }
                }
            }
        });
    }
}
$ cargo run -q --bin echo-client
GOT [104, 101, 108, 108, 111, 13, 10, 119, 111, 114, 108, 100, 13, 10]
$ printf 'hello\nworld\n' | timeout 5 nc -N 127.0.0.1 8082
hello
world
```

- A loop of `read` into `buf`, then `write_all` of the `n` bytes read. `Ok(0)`, the end of the stream, ends the task.
- A read or write error ends it too: there's nothing else the task can do with that socket.
- With the client's connection done, the server sits idle:

```console runnable
$ top -b -n 2 -d 1 -p 290924 | grep -A 1 PID | tail -n 2
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
 290924 learner   20   0  140064   6852   2512 S   0.0   0.3   0:00.00 echo-se+
```

- `%CPU` 0.0: the task is gone, and the accept loop waits at its `.await`.

## A buffer on the heap

The buffer is `vec![0; 1024]`, not an array. "A stack buffer is explicitly avoided." `buf` lives across the `.await`s, so it's part of the task's future, and an array is stored inside it. The sizes of two futures that differ only in their buffer:

```console runnable
$ cat src/main.rs
use tokio::io::AsyncReadExt;

async fn with_array(mut reader: &[u8]) -> usize {
    let mut buf = [0u8; 4096];
    reader.read(&mut buf).await.unwrap()
}

async fn with_vec(mut reader: &[u8]) -> usize {
    let mut buf = vec![0u8; 4096];
    reader.read(&mut buf).await.unwrap()
}

fn main() {
    // a future's size, without running it
    let a = with_array(b"hi");
    let v = with_vec(b"hi");
    println!("with a [u8; 4096]: {} bytes", std::mem::size_of_val(&a));
    println!("with a Vec<u8>:    {} bytes", std::mem::size_of_val(&v));
}
$ cargo run -q
with a [u8; 4096]: 4160 bytes
with a Vec<u8>:    88 bytes
```

- With a `[u8; 4096]`, the future is 4160 bytes: the array is inside it. With a `Vec<u8>`, it's 88: the `Vec`'s pointer, length and capacity, with its bytes elsewhere.
- Every task spawned with that future carries its size: "the task struct size is at least as big as the largest variable."
- "Because of this, it is usually more efficient to use a dedicated allocation for the buffer."

## Ending at EOF

"Forgetting to break from the read loop on EOF is a common source of bugs." The manual server without its `Ok(0)` arm:

```console runnable
$ grep -n 'Ok(0)' src/bin/echo-server.rs
16:                    // Return value of `Ok(0)` signifies that the remote has
18:                    // Ok(0) => return,
$ printf 'hello\n' | timeout 3 nc -N 127.0.0.1 8082; echo "exit status: $?"
hello
exit status: 124
$ top -b -n 2 -d 1 -p 291033 | grep -A 1 PID | tail -n 2
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
 291033 learner   20   0  140628   6852   2512 S 110.9   0.3   0:04.71 echo-se+
```

- `nc` got its echo, and then hung until `timeout` killed it: without the `Ok(0)` arm, `Ok(n)` matches 0, the server writes 0 bytes, and reads again. It never ends the task, so it never closes the connection.
- `%CPU` 110.9: after `nc` was gone, the task kept reading. "As the socket is closed, `socket.read()` returns immediately. The loop then repeats forever."
- The `Ok(0)` arm is the fix.

## Check yourself

```quiz
id: read-zero
question: "`socket.read(&mut buf).await` returned `Ok(0)`. What does it mean?"
options:
  - text: "The other side closed its sending side: the stream is at its end, and every read from now on returns 0"
    correct: true
  - text: "No data has arrived yet"
    why: "Then `read` waits at its `.await`; it doesn't return 0."
  - text: "`buf` is empty, so nothing fit"
    why: "`buf` was `vec![0; 1024]`: 1024 bytes of room. `Ok(0)` means end of stream."
explain: "Leave the read loop at `Ok(0)`, or it spins: `%CPU` 110.9 with no client."
```

```quiz
id: write-vs-write-all
question: "`writer.write(b\"some bytes\")` returned `Ok(4)`. What happened to the other 6 bytes?"
options:
  - text: "They weren't written; `write` wrote a prefix. `write_all` keeps writing until all are"
    correct: true
  - text: "They're buffered and written later"
    why: "`write` took 4 and returned. The reader got only what was written."
  - text: "`write` failed"
    why: "It returned `Ok(4)`: a short write is a success."
explain: "\"Writes some prefix of the byte string, but not necessarily all of it.\""
```

```quiz
id: copy-same-socket
question: "Why doesn't `io::copy(&mut socket, &mut socket)` compile?"
options:
  - text: "It needs two `&mut` borrows of the same `socket` at once"
    correct: true
  - text: "A `TcpStream` doesn't implement `AsyncWrite`"
    why: "It implements both `AsyncRead` and `AsyncWrite`, which is why it was tempting."
  - text: "`io::copy` only copies files"
    why: "It copied `b\"hello\"` into a file, and socket to socket once split."
explain: "E0499: split the socket into a read half and a write half."
```

```quiz
id: which-split
question: "A server reads a socket in one task and writes it from another. Which split fits best?"
options:
  - text: "`socket.into_split()`: owned halves that can go to different tasks, for the cost of an `Arc`"
    correct: true
  - text: "`socket.split()`"
    why: "Its halves borrow the socket, so \"both handles must stay on the **same** task\"."
  - text: "`io::split(socket)`"
    why: "It works, but it's the general one, with an `Arc` and a `Mutex`. A `TcpStream` has its own."
explain: "`split()` is free but stays in one task; `into_split()` moves; `io::split` works for any type."
```

```quiz
id: shutdown
question: "The echo client without `wr.shutdown()` got its echo and then hung. Why?"
options:
  - text: "The server never saw the end of the stream, so it never stopped copying or closed, and the client's `read` never got 0"
    correct: true
  - text: "The server didn't echo"
    why: "The `GOT` line printed: the echo came back."
  - text: "`shutdown` flushes the writes"
    why: "The writes arrived without it. `shutdown` ends the sending side."
explain: "\"`io::split` does not close the connection on drop.\""
```

```quiz
id: heap-buffer
question: "Why is the echo task's buffer `vec![0; 1024]` and not `[0u8; 1024]`?"
options:
  - text: "The buffer lives across `.await`s, so it's stored in the task's future; an array makes every task that much bigger"
    correct: true
  - text: "`read` only takes a `Vec`"
    why: "It takes any `&mut [u8]`: the file example read into `[0; 10]`."
  - text: "Arrays can't be sent between threads"
    why: "`[u8; N]` is `Send`. The cost is size: 4160 bytes against 88."
explain: "With the array, the future was 4160 bytes; with a `Vec`, whose bytes are on the heap, 88."
```

```quiz
id: spin-cpu
question: "The echo server without its `Ok(0)` arm sat at over 100% CPU with no clients. Why?"
options:
  - text: "A task whose client had gone kept calling `read`, which returned 0 at once, every time"
    correct: true
  - text: "The accept loop spins"
    why: "With the arm back, the same accept loop sat at 0.0%."
  - text: "`write_all` of 0 bytes blocks the thread"
    why: "It returns at once, which is the trouble: nothing in the loop ever waits."
explain: "\"Forgetting to break from the read loop usually results in a 100% CPU infinite loop situation.\""
```

```command
id: nc-shutdown
question: "Send the line `hello` to port 8082 on this machine with netcat, so that it shuts its sending side down at the end of its input."
accept: ["printf 'hello\\n' | nc -N 127.0.0.1 8082", "echo hello | nc -N 127.0.0.1 8082"]
pattern: '^(printf ''hello\\n''|echo hello|echo ''hello''|echo "hello") \| nc -N (127\.0\.0\.1|localhost) 8082$'
placeholder: echo hello | nc …
```

```command
id: run-echo
question: "Run the package's program `echo-server`, from `src/bin/echo-server.rs`."
accept: ["cargo run --bin echo-server"]
pattern: '^cargo run( -q| --quiet)? --bin( |=)echo-server$'
placeholder: cargo run …
```

## Practice

```task
id: shout
title: An echo that shouts
goal: |
  `~/lab/shout` is the lesson's echo server by hand, on port 8081, with two differences to make. It should send back what it reads in upper case, and it misses the end of the stream: when a client is done, its task reads 0 bytes forever, at full CPU, and never closes the connection.

  Make it answer in upper case (ASCII is enough), and end a connection's task at the end of its stream. To try it: `cargo run` in one terminal, and in another:

  ```
  $ printf 'hello\nworld\n' | nc -N 127.0.0.1 8081
  HELLO
  WORLD
  ```
hints:
  - "`buf[..n].make_ascii_uppercase();` before the `write_all` changes the bytes in place."
  - "Add an `Ok(0) => return,` arm before `Ok(n)`: the arms are tried in order."
folder: /home/learner/lab/shout
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shout/Cargo.toml ]; then
    pkg /home/learner/lab/shout
    cat > /home/learner/lab/shout/src/main.rs <<'RS'
  use tokio::io::{self, AsyncReadExt, AsyncWriteExt};
  use tokio::net::TcpListener;

  #[tokio::main]
  async fn main() -> io::Result<()> {
      let listener = TcpListener::bind("127.0.0.1:8081").await?;

      loop {
          let (mut socket, _) = listener.accept().await?;

          tokio::spawn(async move {
              let mut buf = vec![0; 1024];

              loop {
                  match socket.read(&mut buf).await {
                      Ok(n) => {
                          if socket.write_all(&buf[..n]).await.is_err() {
                              return;
                          }
                      }
                      Err(_) => return,
                  }
              }
          });
      }
  }
  RS
  fi
checks:
  - name: it answers in upper case, and closes when the client is done
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/shout || exit 1
      cargo build -q 2>/var/cache/sy-grade/shout.err || { grep -m 1 -E '^error' /var/cache/sy-grade/shout.err; exit 0; }
      start_bin ./target/debug/shout 8081 || exit 0
      printf 'hello\nworld\n' | timeout 5 nc -N 127.0.0.1 8081 2>&1 || echo "the server didn't close the connection within 5s"
      stop_bin
    expect: |
      HELLO
      WORLD
    timeout: 300
  - name: with the client gone, the server sits idle
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/shout || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/shout 8081 || exit 0
      printf 'bye\n' | timeout 5 nc -N 127.0.0.1 8081 >/dev/null 2>&1
      sleep 1
      # CPU time, user and system, in 10ms ticks, over 2 seconds with no client
      before=$(awk '{ print $14 + $15 }' /proc/$bin/stat)
      sleep 2
      after=$(awk '{ print $14 + $15 }' /proc/$bin/stat)
      if [ $((after - before)) -gt 60 ]; then
        echo "with no client, the server used $((after - before))0ms of CPU in 2s: a read loop that never stops"
      else
        echo "idle"
      fi
      stop_bin
    expect: "idle"
    timeout: 300
solution: |
  cd /home/learner/lab/shout
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""                    Ok(n) => {
                          if socket.write_all""", """                    // the end of the stream: the client is done
                      Ok(0) => return,
                      Ok(n) => {
                          buf[..n].make_ascii_uppercase();
                          if socket.write_all""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: relay
title: A relay, both ways
goal: |
  `~/lab/relay` listens on port 8081, and for each client connects to a mini-redis server on port 6379, its default, to relay the client's bytes to it. It relays one way only: the server's answers never come back, so a client waits forever.

  Make `relay` copy both ways at once, and pass the end of each side's stream on, so that:

  - `mini-redis-cli --port 8081 set relayed yes`, then `get relayed`, answers `"yes"`;
  - a client that sends a command and shuts down its sending side, as `nc -N` does, gets the answer, and then the end of the connection.

  To try it: `mini-redis-server` in one terminal, `cargo run` in a second, `mini-redis-cli --port 8081 ...` in a third.
hints:
  - "`client.split()` and `server.split()` give a read and a write half of each. Copy client to server and server to client, each with `io::copy`, at once: `tokio::try_join!(a, b)` awaits two futures together, and stops at the first error."
  - "When a copy returns, its reader has ended: call `shutdown().await` on the write half it was writing to, so the other side sees the end too."
  - "`io::copy_bidirectional(&mut client, &mut server)` does all of this in one call."
folder: /home/learner/lab/relay
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/relay/Cargo.toml ]; then
    pkg /home/learner/lab/relay
    cat > /home/learner/lab/relay/src/main.rs <<'RS'
  use tokio::io;
  use tokio::net::{TcpListener, TcpStream};

  #[tokio::main]
  async fn main() -> io::Result<()> {
      let listener = TcpListener::bind("127.0.0.1:8081").await?;

      loop {
          let (client, _) = listener.accept().await?;
          tokio::spawn(async move {
              if let Err(err) = relay(client).await {
                  eprintln!("relay: {err}");
              }
          });
      }
  }

  /// Connects to the mini-redis server on port 6379, and copies bytes between it and the
  /// client, both ways, until both are done.
  async fn relay(mut client: TcpStream) -> io::Result<()> {
      let mut server = TcpStream::connect("127.0.0.1:6379").await?;
      // the client's bytes go to the server; the server's answers don't come back
      io::copy(&mut client, &mut server).await?;
      Ok(())
  }
  RS
  fi
checks:
  - name: a value set through the relay comes back through it
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/relay || exit 1
      cargo build -q 2>/var/cache/sy-grade/relay.err || { grep -m 1 -E '^error' /var/cache/sy-grade/relay.err; exit 0; }
      server 6379 || exit 0
      start_bin ./target/debug/relay 8081 || { stop_server; exit 0; }
      timeout 5 mini-redis-cli --port 8081 set relayed yes >/dev/null 2>&1
      timeout 5 mini-redis-cli --port 8081 get relayed 2>&1 || echo "no answer through the relay within 5s"
      stop_bin
      stop_server
    expect: '"yes"'
    timeout: 300
  - name: a client that shuts down its side gets the answer, then the end
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/relay || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      server 6379 || exit 0
      mini-redis-cli --port 6379 set relayed yes >/dev/null 2>&1
      start_bin ./target/debug/relay 8081 || { stop_server; exit 0; }
      # GET relayed as a Redis frame; nc -N shuts down its side after it
      out=$({ printf '*2\r\n$3\r\nget\r\n$7\r\nrelayed\r\n' | timeout 5 nc -N 127.0.0.1 8081 || echo "the connection didn't end within 5s"; } | tr -d '\r')
      echo "${out:-the relay ended the connection with no answer}"
      stop_bin
      stop_server
    expect: |
      $3
      yes
    timeout: 300
solution: |
  cd /home/learner/lab/relay
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("use tokio::io;", "use tokio::io::{self, AsyncWriteExt};")
  t = t.replace("""    // the client's bytes go to the server; the server's answers don't come back
      io::copy(&mut client, &mut server).await?;
      Ok(())""", """    let (mut client_rd, mut client_wr) = client.split();
      let (mut server_rd, mut server_wr) = server.split();
      // each copy ends at its reader's end, and passes the end on with a shutdown
      let to_server = async {
          io::copy(&mut client_rd, &mut server_wr).await?;
          server_wr.shutdown().await
      };
      let to_client = async {
          io::copy(&mut server_rd, &mut client_wr).await?;
          client_wr.shutdown().await
      };
      tokio::try_join!(to_server, to_client)?;
      Ok(())""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: whole-message
title: All of the message
goal: |
  In `~/lab/whole-message`, `send_message(w, message)` in `src/lib.rs` should write all of `message` to `w`, then shut `w` down, so the reader sees the end. `main` sends a 30-byte message into a pipe that holds 8 bytes, with a reader emptying it, and prints what the reader got: only the first 8 bytes arrive.

  Make `send_message` send all of the message. `cargo run` prints:

  ```
  received: a message longer than the pipe
  ```

  A test also sends a 10,000-byte message, and an empty one, through a small pipe.
hints:
  - "`write` returns how many bytes it wrote, which can be fewer than you gave it. `write_all` writes them all."
  - "Keep the `shutdown`: without it, the reader never sees the end, and `read_to_string` waits forever."
folder: /home/learner/lab/whole-message
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/whole-message/Cargo.toml ]; then
    pkg /home/learner/lab/whole-message
    cat > /home/learner/lab/whole-message/src/lib.rs <<'RS'
  use tokio::io::{self, AsyncWrite, AsyncWriteExt};

  /// Writes all of message to w, then shuts w down, so the reader sees the end.
  pub async fn send_message<W: AsyncWrite + Unpin>(w: &mut W, message: &str) -> io::Result<()> {
      w.write(message.as_bytes()).await?;
      w.shutdown().await?;
      Ok(())
  }
  RS
    cat > /home/learner/lab/whole-message/src/main.rs <<'RS'
  use tokio::io::{self, AsyncReadExt};

  #[tokio::main]
  async fn main() -> io::Result<()> {
      // a pipe that holds 8 bytes at a time, and a reader that empties it
      let (mut writer, mut reader) = io::duplex(8);
      let reading = tokio::spawn(async move {
          let mut got = String::new();
          reader.read_to_string(&mut got).await.map(|_| got)
      });

      whole_message::send_message(&mut writer, "a message longer than the pipe").await?;
      println!("received: {}", reading.await.unwrap()?);
      Ok(())
  }
  RS
  fi
checks:
  - name: cargo run receives the whole message
    run: |
      cd /home/learner/lab/whole-message || exit 1
      cargo build -q 2>/var/cache/sy-grade/whole-message.err || { grep -m 1 -E '^error' /var/cache/sy-grade/whole-message.err; exit 0; }
      timeout 10 ./target/debug/whole-message 2>&1 || echo "it didn't finish within 10s"
    expect: "received: a message longer than the pipe"
    timeout: 300
  - name: a long message and an empty one arrive whole, and end
    run: |
      # paused time: a reader that never sees the end fails the timeout at once
      d=/var/cache/sy-grade/whole-message
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/whole-message/src /home/learner/lab/whole-message/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/message.rs <<'RS'
      use std::time::Duration;
      use tokio::io::{self, AsyncReadExt};
      use tokio::time::timeout;
      use whole_message::send_message;

      async fn through_a_pipe(message: String) -> String {
          let (mut writer, mut reader) = io::duplex(64);
          let reading = tokio::spawn(async move {
              let mut got = String::new();
              reader.read_to_string(&mut got).await.unwrap();
              got
          });
          send_message(&mut writer, &message).await.unwrap();
          timeout(Duration::from_secs(60), reading).await.expect("the reader never saw the end").unwrap()
      }

      #[tokio::test(start_paused = true)]
      async fn long_and_empty() {
          let long: String = (0..10_000).map(|i| char::from(b'a' + (i % 26) as u8)).collect();
          assert_eq!(through_a_pipe(long.clone()).await, long);
          assert_eq!(through_a_pipe(String::new()).await, "");
      }
      RS
      if timeout 100 cargo test -q --test message >/dev/null 2>&1; then echo "whole, and ended"; else echo "the test fails"; fi
    expect: "whole, and ended"
    timeout: 300
solution: |
  cd /home/learner/lab/whole-message
  sed -i 's/    w.write(message.as_bytes()).await?;/    w.write_all(message.as_bytes()).await?;/' src/lib.rs
  cargo run
```
