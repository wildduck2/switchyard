---
id: limits-and-timeouts
title: "Limits and timeouts"
summary: "The async server trusts every client: it waits for a request line forever, reads one of any length, and gives every connection a task and a file descriptor. This lesson plays the slow and greedy client with `nc`, and watches what each costs: a task that panics on a connection with nothing in it, a line that takes all the memory it's sent, and enough idle connections to use up the open-file limit, which ends the server. Then the fixes, each tested the same way: `tokio::time::timeout` and a 408 for a request line that doesn't come, `take` and a 414 for one that's too long, a drain so that the 414 isn't lost to a reset, and a `Semaphore` that caps the connections, waiting or answering 503."
minutes: 50
objectives:
  - "Play a slow or greedy client with `nc`, and measure what it costs the server: tasks, memory and file descriptors"
  - "Give reading the request line a deadline with `tokio::time::timeout`, and answer `408` when it passes"
  - "Cap the request line with `take` and `read_line`, and answer `414` for one that's too long"
  - "Cap the connections with a `Semaphore` and `acquire_owned`, waiting for a permit or answering `503` at once"
  - "Explain why `accept` fails with too many open files, and keep the connections under that limit"
  - "Close a connection in stages, so that a client still sending gets its answer and not a reset"
sources:
  - title: "tokio, Function tokio::time::timeout"
    url: https://docs.rs/tokio/latest/tokio/time/fn.timeout.html
  - title: "tokio, Struct tokio::sync::Semaphore"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Semaphore.html
  - title: "tokio, Trait tokio::io::AsyncBufReadExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncBufReadExt.html
  - title: "tokio, Trait tokio::io::AsyncReadExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncReadExt.html
resources:
  - title: "tokio, Struct tokio::sync::OwnedSemaphorePermit"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.OwnedSemaphorePermit.html
    kind: reference
    note: "The permit `acquire_owned` gives: it can move into a task, and returns itself to the semaphore when dropped."
  - title: "RFC 9110, HTTP Semantics: status codes"
    url: https://www.rfc-editor.org/rfc/rfc9110#name-status-codes
    kind: reference
    note: "408 Request Timeout, 414 URI Too Long and 503 Service Unavailable, and what each tells the client."
  - title: "RFC 9112, HTTP/1.1: Tear-down"
    url: https://www.rfc-editor.org/rfc/rfc9112#name-tear-down
    kind: reference
    note: "The TCP reset problem, and closing in stages: a half-close, then reading what's left, then the close."
  - title: "getrlimit(2)"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
    kind: reference
    note: "`RLIMIT_NOFILE`, the open-file limit `ulimit -n` sets, and the `EMFILE` error past it."
---
## Clients that don't play along

The server here is the last lesson's tokio server, in `~/lab/hello-async`, before Ctrl-C was handled: a task per connection, `next_line` for the request line, `/`, `/sleep` and a 404. Every client so far was `curl`, which sends a whole request at once and then reads the answer. This lesson's client is `nc`, netcat, which sends what it's given, when it's given it:

- `nc -z HOST PORT` connects and closes at once, sending nothing.
- `nc -d HOST PORT` connects and sends nothing: it doesn't read its own input. It prints what the server sends, and ends when the server closes the connection.
- `nc HOST PORT` sends its input as it comes, and prints what the server sends.
- `nc -N HOST PORT` does the same, and closes its sending side once its input ends.

The server runs with `cargo run` in one terminal, and the clients run in another.

## Nothing at all

`nc -z`, then a page:

```console runnable
$ nc -z 127.0.0.1 8080; echo "nc exit status $?"
Connection to 127.0.0.1 8080 port [tcp/http-alt] succeeded!
nc exit status 0
$ curl -sS -o /dev/null -w '/: %{http_code}\n' http://127.0.0.1:8080/
/: 200
```

- `nc -z` printed `Connection to 127.0.0.1 8080 port [tcp/http-alt] succeeded!` and exited with 0: the connection was made, and closed. `http-alt` is the name `/etc/services` gives port 8080.
- `/: 200`: the server still answers.

Its terminal:

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello-async`

thread 'tokio-rt-worker' (526303) panicked at src/main.rs:23:70:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `thread 'tokio-rt-worker' (526303) panicked at src/main.rs:23:70`: line 23 is `let request_line = buf_reader.lines().next_line().await.unwrap().unwrap();`, and column 70 is its second `unwrap`. `next_line` gave `Ok(None)`: the connection ended before a line came.
- The number in brackets is the thread's id. It changes from run to run.
- The panic ended that connection's task, and nothing else: tokio catches a panic in a spawned task, and the task's `JoinHandle` gives an `Err` for it. The worker thread went on with the other tasks, and `/` got its page. A panic in `main` is another matter, as the open-file limit shows below.

## Idle connections

`nc -d` connects and sends nothing, and the server waits for a request line from it, with no end. Fifty of them, each in the background with `&` and its output thrown away; `sleep 1` gives them time to connect:

```console runnable
$ for i in $(seq 50); do nc -d 127.0.0.1 8080 > /dev/null & done; sleep 1
$ ss -Htn state established '( sport = :8080 )' | wc -l
50
$ ls /proc/$(pgrep -x hello-async)/fd | wc -l; ls /proc/$(pgrep -x hello-async)/task | wc -l
60
3
$ ls -l /proc/$(pgrep -x hello-async)/fd | tail -n 3
lrwx------ 1 learner learner 64 Oct 15 04:49 7 -> socket:[126619855]
lrwx------ 1 learner learner 64 Oct 15 04:49 8 -> socket:[126619854]
lrwx------ 1 learner learner 64 Oct 15 04:49 9 -> socket:[126619856]
$ curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/
/: 200 after 0.000310s
```

- `ss -Htn state established '( sport = :8080 )'` lists the TCP connections (`-t`) in the established state whose source port, the server's side, is 8080, with numbers for addresses (`-n`) and no header (`-H`). `wc -l` counts them: 50.
- `/proc/<pid>/fd` has an entry per open file descriptor of the server: 60. `/proc/<pid>/task` has a folder per thread: 3, the main thread and the two workers.
- `ls -l` shows what each descriptor is. The last three are `socket:[…]`, connections; the number in the brackets is the socket's inode.
- `/: 200 after 0.000310s`: fifty idle connections cost no thread and no time.

What each one costs: a task waiting in `next_line`, and a file descriptor. Nothing ends them. A client that connects and says nothing keeps both until it leaves.

## The open-file limit

A process can't open as many files as it likes. `getrlimit(2)` on `RLIMIT_NOFILE`: "This specifies a value one greater than the maximum file descriptor number that can be opened by this process. Attempts (open(2), pipe(2), dup(2), etc.) to exceed this limit yield the error EMFILE." A socket is a file descriptor too. `ulimit -n` shows the limit, the soft one, for the shell and what it starts; `ulimit -Hn` shows the hard limit, the most the soft one can be raised to without privileges.

In the server's terminal: Ctrl-C, a lower soft limit for that shell, and the server again:

```sh
ulimit -Sn 64
cargo run
```

That's 64 descriptors, numbers 0 to 63. In the other terminal:

```console runnable
$ ulimit -n; ulimit -Hn
1048576
1048576
$ ls /proc/$(pgrep -x hello-async)/fd | wc -l
10
$ for i in $(seq 70); do nc -d 127.0.0.1 8080 > /dev/null & done; sleep 1; pgrep -c -x hello-async; curl -sS -o /dev/null http://127.0.0.1:8080/; echo "curl exit status $?"
0
curl: (7) Failed to connect to 127.0.0.1 port 8080 after 0 ms: Could not connect to server
curl exit status 7
```

- `1048576` for both: the sandbox's limits, as the second terminal sees them. The 64 is only in the server's shell.
- `ls /proc/<pid>/fd | wc -l`: 10 descriptors with no connection. Standard input, output and error, the listening socket, and what the runtime uses itself. 54 are left for connections.
- Seventy idle connections, then `pgrep -c -x hello-async`, which counts the processes with that exact name: `0`. The server is gone, and `curl` gets `(7) Failed to connect`.

The server's terminal:

```console runnable
$ ulimit -Sn 64
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello-async`

thread 'main' (526402) panicked at src/main.rs:15:51:
called `Result::unwrap()` on an `Err` value: Os { code: 24, kind: TooManyOpenFiles, message: "Too many open files" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `$ ulimit -Sn 64` and `$ cargo run` are the commands typed there.
- `thread 'main' (526402) panicked at src/main.rs:15:51`: line 15 is `let (stream, _) = listener.accept().await.unwrap();`. Once the connections held the last descriptors, the next `accept` needed a 65th one, and got `Os { code: 24, kind: TooManyOpenFiles, message: "Too many open files" }`: `EMFILE`, error 24.
- This panic is in `main`, not in a task. It ended the program, and with it every connection.

The limit stays in that shell: `ulimit -Sn 1048576` puts it back.

## A deadline for the request line

`tokio::time::timeout` "Requires a Future to complete before the specified duration has elapsed." "If the future completes before the duration has elapsed, then the completed value is returned. Otherwise, an error is returned and the future is canceled." Reading the request line, with a deadline of 5 seconds:

```console runnable
$ sed -n '/^const READ_TIMEOUT/p; /^async fn handle_connection/,/^    };/p' src/main.rs
const READ_TIMEOUT: Duration = Duration::from_secs(5);
async fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&mut stream);
    let request_line = match time::timeout(READ_TIMEOUT, buf_reader.lines().next_line()).await {
        Ok(read) => read.unwrap().unwrap(),
        Err(_) => {
            stream
                .write_all(b"HTTP/1.1 408 REQUEST TIMEOUT\r\nContent-Length: 0\r\n\r\n")
                .await
                .unwrap();
            return;
        }
    };
$ cargo build -q
```

- `const READ_TIMEOUT: Duration = Duration::from_secs(5);` at the top of the file, after the `use`s. `Duration::from_secs` is a `const fn`, so it can make a constant.
- `time::timeout(READ_TIMEOUT, buf_reader.lines().next_line())` takes the future `next_line` returns, not yet awaited. "This function returns a future whose return type is Result<T,Elapsed>, where T is the return type of the provided future": `Ok` with `next_line`'s own `io::Result<Option<String>>`, or `Err(Elapsed)` once the 5 seconds have passed.
- `Ok(read) => read.unwrap().unwrap()`: in time, the same two `unwrap`s as before.
- `Err(_)`: the answer `408 REQUEST TIMEOUT`, with `Content-Length: 0` and no body, then `return`. The task ends, `stream` is dropped, and that closes the connection. RFC 9110: "The 408 (Request Timeout) status code indicates that the server did not receive a complete request message within the time that it was prepared to wait."
- `b"…"` is a byte string, a `&[u8; N]`: `write_all` takes bytes.
- `stream.write_all` in the `Err` arm, while `buf_reader` borrowed `stream`: `.await` took the `timeout` future, and the `BufReader` inside it, by value, and dropped them when it finished. The borrow is over by then, and it compiles.
- `cargo build -q` printed nothing.

The server again, and `nc -d`. `SECONDS` is a shell variable that counts the seconds since it was set:

```console runnable
$ SECONDS=0; nc -d 127.0.0.1 8080; echo "nc ended after ${SECONDS}s"
HTTP/1.1 408 REQUEST TIMEOUT
Content-Length: 0

nc ended after 5s
```

- `nc -d` printed the answer: the status line, `Content-Length: 0`, and the empty line that ends the headers. Then the server closed the connection, and `nc` ended, after 5 seconds.

A client that does send, too slowly. The `for` loop prints `GET / HTTP` one letter a second, into `nc`:

```console runnable
$ SECONDS=0; for c in G E T ' ' / ' ' H T T P; do printf %s "$c"; sleep 1; done | nc 127.0.0.1 8080; echo "nc ended after ${SECONDS}s"
HTTP/1.1 408 REQUEST TIMEOUT
Content-Length: 0

nc ended after 6s
```

- The 408 again. The deadline is on the whole `next_line` future, however many reads it takes: each letter that came didn't move it.
- A deadline per read would never pass here, since no gap is longer than a second. That's what std's `TcpStream::set_read_timeout` sets, a timeout for each read call.
- 6 seconds for the whole pipeline: the loop was still sending when the 408 came at 5.

The deadline is on reading the request line, not on the answer:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep
/sleep: 200 after 5.005416s
```

- `/sleep: 200 after 5.005416s`: the 5-second sleep comes after the line was read.

## A long line

`next_line` reads until a newline, however far away it is, and keeps everything in a `String`. `VmHWM` in `/proc/<pid>/status` is the most memory the process has had in RAM at once, its high-water mark:

```console runnable
$ grep VmHWM /proc/$(pgrep -x hello-async)/status
VmHWM:	    8996 kB
$ { printf 'GET /'; head -c 50000000 /dev/zero | tr '\0' a; printf ' HTTP/1.1\r\n\r\n'; } | nc -N 127.0.0.1 8080 | head -n 1
HTTP/1.1 404 NOT FOUND
$ grep VmHWM /proc/$(pgrep -x hello-async)/status
VmHWM:	   57924 kB
```

- 8996 kB before.
- The request: `printf 'GET /'`, then 50,000,000 letters `a` (`head -c 50000000 /dev/zero` gives that many zero bytes, and `tr '\0' a` turns each one into an `a`), then ` HTTP/1.1` and the empty line. `nc -N` sends it all and closes its sending side at the end. `head -n 1` keeps the first line of the answer.
- `HTTP/1.1 404 NOT FOUND`: the server read the 50 MB line whole, compared it with `GET / HTTP/1.1`, and answered.
- 57924 kB after, 49 MB more: the line, in the `String`. Nothing stops ten clients from sending one each.

## A cap on the line

`AsyncReadExt::take` "Creates an adaptor which reads at most limit bytes from it." "This function returns a new instance of AsyncRead which will read at most limit bytes, after which it will always return EOF (Ok(0))." On the `BufReader`, it gives a reader that ends after `MAX_LINE` bytes, and `read_line` on that reader stops there, newline or not. The new `handle_connection`, with `AsyncReadExt` in the `use` for `take`:

```console runnable
$ sed -n '/^use tokio/,/^};/p; /^const/p' src/main.rs
use tokio::{
    fs,
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    time,
};
const READ_TIMEOUT: Duration = Duration::from_secs(5);
const MAX_LINE: u64 = 8 * 1024;
$ sed -n '/^async fn handle_connection/,/^}/p' src/main.rs
async fn handle_connection(mut stream: TcpStream) {
    let mut request_line = String::new();
    let mut reader = BufReader::new(&mut stream).take(MAX_LINE);
    let read = time::timeout(READ_TIMEOUT, reader.read_line(&mut request_line)).await;

    let (status_line, filename) = match read {
        // no whole request line in time
        Err(_) => ("HTTP/1.1 408 REQUEST TIMEOUT", None),
        // closed before sending anything, or a read error: no one to answer
        Ok(Ok(0) | Err(_)) => return,
        // MAX_LINE bytes, and still no end of line
        Ok(Ok(n)) if n as u64 == MAX_LINE && !request_line.ends_with('\n') => {
            ("HTTP/1.1 414 URI TOO LONG", None)
        }
        Ok(Ok(_)) => match request_line.trim_end() {
            "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", Some("hello.html")),
            "GET /sleep HTTP/1.1" => {
                time::sleep(Duration::from_secs(5)).await;
                ("HTTP/1.1 200 OK", Some("hello.html"))
            }
            _ => ("HTTP/1.1 404 NOT FOUND", Some("404.html")),
        },
    };

    let contents = match filename {
        Some(filename) => fs::read_to_string(filename).await.unwrap(),
        None => String::new(),
    };
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).await.unwrap();
}
$ cargo build -q
```

- `const MAX_LINE: u64 = 8 * 1024;`: 8 KiB. `take` counts in `u64`.
- `BufReader::new(&mut stream).take(MAX_LINE)`: the `BufReader` still reads from the socket in blocks; `take` limits what passes through it.
- `reader.read_line(&mut request_line)` "Reads all bytes until a newline (the 0xA byte) is reached, and append them to the provided buffer." "If successful, this function will return the total number of bytes read." "If this function returns Ok(0), the stream has reached EOF." The line keeps its `\r\n`, unlike `next_line`'s.
- The match on the result, two `Result`s deep:
  - `Err(_)`: the deadline passed, `408`.
  - `Ok(Ok(0) | Err(_))`: `Ok(0)` is a connection that closed before sending anything, and `Err` a read error, among them "an error if the read bytes are not valid UTF-8". There's no one to answer: `return`. That's the end of `nc -z`'s panic.
  - `Ok(Ok(n)) if n as u64 == MAX_LINE && !request_line.ends_with('\n')`: `take` stopped the read at `MAX_LINE` bytes, with no newline yet, so the line is longer than the cap. `414 URI TOO LONG`. RFC 9110: "The 414 (URI Too Long) status code indicates that the server is refusing to service the request because the target URI is longer than the server is willing to interpret."
  - `Ok(Ok(_))`: a whole line. `trim_end()` cuts the `\r\n`, and the match inside is the old one.
- `filename` is an `Option` now, since the 408 and 414 have no page. `Some(filename)` reads the file; `None` gives an empty body, and `Content-Length: 0`.

The 50 MB line again, on the new server:

```console runnable
$ { printf 'GET /'; head -c 50000000 /dev/zero | tr '\0' a; printf ' HTTP/1.1\r\n\r\n'; } | nc -N 127.0.0.1 8080 | head -n 1
HTTP/1.1 414 URI TOO LONG
$ grep VmHWM /proc/$(pgrep -x hello-async)/status
VmHWM:	    6920 kB
```

- `HTTP/1.1 414 URI TOO LONG`.
- `VmHWM` 6920 kB, on the server started after the build: it read 8 KiB of the line, and answered.

## Resets

The 414 came, that once. Ten times, counting the first lines: `grep .` passes a line that isn't empty, and `|| echo '(nothing)'` stands in when there's none. `sort | uniq -c` counts the same lines. Around it, `nstat -asz TcpOutRsts` prints the kernel's count of TCP resets sent: `-a` the count since boot, `-s` without updating `nstat`'s own history, `-z` even when it's 0:

```console runnable
$ nstat -asz TcpOutRsts
#kernel
TcpOutRsts                      1975               0.0
$ for i in $(seq 10); do { printf 'GET /'; head -c 50000000 /dev/zero | tr '\0' a; printf ' HTTP/1.1\r\n\r\n'; } | nc -N 127.0.0.1 8080 | head -n 1 | grep . || echo '(nothing)'; done | sort | uniq -c
      6 (nothing)
      4 HTTP/1.1 414 URI TOO LONG
$ nstat -asz TcpOutRsts
#kernel
TcpOutRsts                      1985               0.0
```

- 4 of 10 got the 414. 6 got nothing at all.
- `TcpOutRsts` went from 1975 to 1985: ten resets, one per request. The counter is the whole sandbox's, so its value depends on what ran before; the difference is what counts.

The server answered after 8 KiB and closed the connection, while the client still had most of its 50 MB to send. RFC 9112: "If a server performs an immediate close of a TCP connection, there is a significant risk that the client will not be able to read the last HTTP response." "If the server receives additional data from the client on a fully closed connection, such as another request sent by the client before receiving the server's response, the server's TCP stack will send a reset packet to the client; unfortunately, the reset packet might erase the client's unacknowledged input buffers before they can be read and interpreted by the client's HTTP parser." Linux sends that reset as well when a socket is closed with input it hasn't read. In 6 of 10 runs, the reset ended the connection before `nc` had the 414.

## Closing in stages

RFC 9112's way out: "To avoid the TCP reset problem, servers typically close a connection in stages. First, the server performs a half-close by closing only the write side of the read/write connection. The server then continues to read from the connection until it receives a corresponding close by the client, or until the server is reasonably certain that its own TCP stack has received the client's acknowledgement of the packet(s) containing the server's last response. Finally, the server fully closes the connection." At the end of `handle_connection`, with `io::{self, …}` in the `use`:

```console runnable
$ sed -n '/^    io::/p; /^    let response/,/^}/p' src/main.rs
    io::{self, AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).await.unwrap();

    // the client may still be sending: a socket closed with input unread sends a reset, which
    // can reach the client before it has read the answer. End the answer, then read and drop
    // what's left, for a second at most
    let _ = stream.shutdown().await;
    let _ = time::timeout(
        Duration::from_secs(1),
        io::copy(&mut stream, &mut io::sink()),
    )
    .await;
}
$ cargo build -q
```

- `stream.shutdown().await` is the half-close: it closes the sending side. The client sees the answer end, and can still send.
- `io::copy(&mut stream, &mut io::sink())` reads what the client still sends and writes it into `io::sink()`, which drops it, until the client closes its side.
- `time::timeout(Duration::from_secs(1), …)`: for one second at most. A client that keeps sending doesn't keep the task.
- `let _ =`: neither result matters. A client that has already gone gives an error, and that's fine here.
- Then the end of the function drops `stream`, the full close, with nothing left unread.
- `rustfmt` laid the `timeout` call out one argument a line. The line fits in 100 characters, but its arguments take 62, and rustfmt's `fn_call_width` puts a call's arguments on one line only up to 60.

The ten runs again:

```console runnable
$ nstat -asz TcpOutRsts
#kernel
TcpOutRsts                      1985               0.0
$ for i in $(seq 10); do { printf 'GET /'; head -c 50000000 /dev/zero | tr '\0' a; printf ' HTTP/1.1\r\n\r\n'; } | nc -N 127.0.0.1 8080 | head -n 1 | grep . || echo '(nothing)'; done | sort | uniq -c
     10 HTTP/1.1 414 URI TOO LONG
$ nstat -asz TcpOutRsts
#kernel
TcpOutRsts                      1985               0.0
$ grep VmHWM /proc/$(pgrep -x hello-async)/status
VmHWM:	    7012 kB
$ nc -z 127.0.0.1 8080; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; curl -sS -o /dev/null -w '/nothing: %{http_code}\n' http://127.0.0.1:8080/nothing
Connection to 127.0.0.1 8080 port [tcp/http-alt] succeeded!
/: 200 after 0.000245s
/nothing: 404
$ SECONDS=0; nc -d 127.0.0.1 8080; echo "nc ended after ${SECONDS}s"
HTTP/1.1 408 REQUEST TIMEOUT
Content-Length: 0

nc ended after 5s
```

- 10 of 10 got the 414, and `TcpOutRsts` stayed at 1985: no reset.
- `VmHWM` 7012 kB: the drain doesn't keep what it reads.
- `nc -z`, then `/` and `/nothing`: the empty connection no longer panics, and the server answers.
- `nc -d` gets its 408 after 5 seconds.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello-async`
```

- No panic.

## A cap on the connections

The deadline frees an idle connection after 5 seconds, but within those 5 seconds, clients can open as many as they like, and each one takes a file descriptor. tokio's `Semaphore` hands out a fixed number of permits: "When acquire is called and the semaphore has remaining permits, the function immediately returns a permit. However, if no remaining permits are available, acquire (asynchronously) waits until an outstanding permit is dropped." Its documentation has this server's case: "Similar to limiting the number of simultaneously opened files, network handles are a limited resource. Allowing an unbounded amount of requests to be processed could result in a denial-of-service, among many other issues." Two permits, so that the cap shows:

```console runnable
$ sed -n '1,/^}$/p' src/main.rs
use std::{sync::Arc, time::Duration};

use tokio::{
    fs,
    io::{self, AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time,
};

const READ_TIMEOUT: Duration = Duration::from_secs(5);
const MAX_LINE: u64 = 8 * 1024;
const MAX_CONNECTIONS: usize = 2;

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();
    let permits = Arc::new(Semaphore::new(MAX_CONNECTIONS));

    loop {
        // a permit first: past MAX_CONNECTIONS, wait for one to come back
        let permit = Arc::clone(&permits).acquire_owned().await.unwrap();
        let (stream, _) = listener.accept().await.unwrap();

        tokio::spawn(async move {
            handle_connection(stream).await;
            drop(permit);
        });
    }
}
$ cargo build -q
```

- `const MAX_CONNECTIONS: usize = 2;`, and `Semaphore::new(MAX_CONNECTIONS)` in an `Arc`: the loop and every task share it.
- `Arc::clone(&permits).acquire_owned().await`: "The semaphore must be wrapped in an Arc to call this method." It gives an `OwnedSemaphorePermit`, which holds its own `Arc` to the semaphore and can move into a task: "Permits must be acquired via Semaphore::acquire_owned to be movable across the task boundary." The `unwrap` is for an `AcquireError`, which only a closed semaphore gives.
- The permit comes before `accept`: with two connections running, the loop waits for a permit, and accepts nothing.
- `tokio::spawn(async move { … })`: an `async` block, which moves `stream` and `permit` in. After `handle_connection`, `drop(permit)` gives the permit back. The end of the block would drop it as well; the `drop` says where.

Two `/sleep`s, and `/` a second later. Half a second after that, `ss -Htln 'sport = :8080'` shows the listening socket (`-l`):

```console runnable
$ for i in 1 2; do curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & done; sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/ & sleep 0.5; ss -Htln 'sport = :8080'; wait
LISTEN 1      128    127.0.0.1:8080 0.0.0.0:*
/sleep: 200 after 5.007705s
/sleep: 200 after 5.007705s
/: 200 after 3.993481s
```

- `LISTEN 1 128`. On a listening socket, `Recv-Q` is the number of connections waiting to be accepted, here `/`'s, and `Send-Q` is the backlog's size, how many may wait. The kernel made the connection, and `curl` sent its request into it: both wait for `accept`.
- Both `/sleep`s: 200 after 5 seconds.
- `/: 200 after 3.993481s`: accepted when a `/sleep` gave its permit back.

Two idle connections in place of the `/sleep`s:

```console runnable
$ for i in 1 2; do nc -d 127.0.0.1 8080 > /dev/null & done; sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/
/: 200 after 3.995931s
```

- `/: 200 after 3.995931s`. The two `nc -d` held both permits until their 408s, at 5 seconds. Without `READ_TIMEOUT`, two idle connections would hold the server for good: the cap and the deadline need each other.

## 503 at once

Waiting in the backlog is one answer to a full server. RFC 9110 has another: "The 503 (Service Unavailable) status code indicates that the server is currently unable to handle the request due to a temporary overload or scheduled maintenance, which will likely be alleviated after some delay." `try_acquire_owned` doesn't wait. It "Tries to acquire a permit from the semaphore", and gives `TryAcquireError::NoPermits` "if there are no permits left". So the loop accepts first, then tries:

```console runnable
$ sed -n '/^    loop {/,/^    }/p' src/main.rs
    loop {
        let (mut stream, _) = listener.accept().await.unwrap();

        // no permit left: say so at once, and close
        let Ok(permit) = Arc::clone(&permits).try_acquire_owned() else {
            // a client that has gone can't be told, and that's no reason to end the server
            let _ = stream
                .write_all(b"HTTP/1.1 503 SERVICE UNAVAILABLE\r\nContent-Length: 0\r\n\r\n")
                .await;
            continue;
        };

        tokio::spawn(async move {
            handle_connection(stream).await;
            drop(permit);
        });
    }
$ cargo build -q
```

- `accept` comes first now: every connection is taken from the backlog at once.
- `let Ok(permit) = … else { … }` is a let-else. With a permit, `permit` is bound and the loop goes on. Without one, the `else` block runs, and it must leave the loop's turn: `continue`.
- The 503 is written in the loop itself, with no task and no permit; `let _ =`, since a client that has gone can't be told. Then `continue` drops `stream`, which closes the connection.

```console runnable
$ for i in 1 2; do curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & done; sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; wait; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/
/: 503 after 0.000502s
/sleep: 200 after 5.003741s
/sleep: 200 after 5.003741s
/: 200 after 0.000838s
```

- `/: 503 after 0.000502s`: at once, while both `/sleep`s run.
- Both `/sleep`s still get their page.
- After them, `/` gets 200: the permits came back.

RFC 9110's note under 503: "The existence of the 503 status code does not imply that a server has to use it when becoming overloaded. Some servers might simply refuse the connection." Waiting in the backlog, a refused connection and a 503 each tell the client something else. The 503 tells it at once.

## The open-file limit again

The cap's other point: staying under the open-file limit. `MAX_CONNECTIONS` is 32 now, and the server's terminal runs `ulimit -Sn 64` and `cargo run` again:

```console runnable
$ grep -n '^const MAX_CONNECTIONS' src/main.rs
13:const MAX_CONNECTIONS: usize = 32;
$ cargo build -q
$ for i in $(seq 70); do nc -d 127.0.0.1 8080 > /dev/null & done; sleep 1; pgrep -c -x hello-async; ss -Htn state established '( sport = :8080 )' | wc -l; curl -sS -o /dev/null -w '/: %{http_code}\n' http://127.0.0.1:8080/
1
32
/: 503
$ sleep 5; pgrep -c -x hello-async; curl -sS -o /dev/null -w '/: %{http_code}\n' http://127.0.0.1:8080/
1
/: 200
```

- `grep -n '^const MAX_CONNECTIONS'` shows line 13: 32. The server's 10 descriptors, 32 connections, and one more for a 503 while it's written: 43, under 64.
- Seventy idle connections. `pgrep -c` counts 1: the server is still up. 32 connections are established: the other 38 got a 503 and were closed. `/` gets a 503 too.
- `sleep 5`: the 32 idle connections reach `READ_TIMEOUT`, get their 408, and go. `/` gets 200.

```console runnable
$ ulimit -Sn 64
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello-async`
```

- Nothing but cargo's two lines: no panic.

The `accept` in the loop still ends in `unwrap`, and the limit can still be reached: a lower `ulimit`, or a larger `MAX_CONNECTIONS`. The cap keeps the server away from it only when the two numbers fit.

## Check yourself

```quiz
id: panic-in-a-task
question: "`nc -z` connects and closes without sending anything, and the server panics at `next_line().await.unwrap().unwrap()`. Why does `/` still get its page afterwards?"
options:
  - text: "The panic ended only that connection's task; tokio catches it, and the worker goes on with other tasks"
    correct: true
  - text: "tokio restarts the server after a panic"
    why: "Nothing restarts: the process never ended. A panic in `main` does end it, as the `accept` that hit the open-file limit showed."
  - text: "The second `unwrap` doesn't panic on `Ok(None)`"
    why: "It did: \"called `Option::unwrap()` on a `None` value\", at line 23, column 70."
explain: "The task's `JoinHandle` gives an `Err` for the panic; the server just never awaits it."
```

```quiz
id: idle-cost
question: "Fifty `nc -d` connections sit idle on the server without a deadline. What does each one hold?"
options:
  - text: "A task waiting in `next_line`, and a file descriptor, for as long as the client stays"
    correct: true
  - text: "A worker thread"
    why: "The server had 3 threads with fifty connections open. A task waiting at `.await` holds no thread."
  - text: "Nothing: the server closes connections that send nothing"
    why: "Nothing closes them: `ss` counted 50 established, and the server had 60 descriptors."
explain: "That's why idle connections can still end the server: descriptors are limited."
```

```quiz
id: emfile-in-main
question: "With `ulimit -Sn 64`, seventy idle connections end the server. Where does it fail?"
options:
  - text: "In `main`: `accept` gets `EMFILE`, \"Too many open files\", and its `unwrap` panics, which ends the program"
    correct: true
  - text: "In a task: `next_line` fails, and the task panics"
    why: "A task's panic wouldn't end the server. The panic was in thread `main`, at line 15: the `accept`."
  - text: "The kernel kills the process for having too many sockets"
    why: "The limit makes the call fail, with error 24; the program decides what to do with the error. Here, `unwrap` panics."
explain: "64 descriptors are numbers 0 to 63: the server's own 10, and room for 54 connections."
```

```quiz
id: timeout-whole-line
question: "The request line is read inside `time::timeout(READ_TIMEOUT, …)`, 5 seconds. A client sends `GET / HTTP` a letter a second. When does it get the 408?"
options:
  - text: "After 5 seconds: the deadline is on the whole read, however many letters arrive"
    correct: true
  - text: "Never: every letter starts the 5 seconds again"
    why: "That would be a deadline per read, as std's `set_read_timeout` sets. `timeout` wraps the whole `next_line` future."
  - text: "After 10 seconds, when the letters stop"
    why: "The answer came while the loop was still sending: `nc` printed the 408 and the pipeline ended after 6 seconds."
explain: "A deadline per read is no defence against a client that sends just enough."
```

```quiz
id: take-414
question: "`read_line` on `BufReader::new(&mut stream).take(MAX_LINE)` gives `Ok(n)`, with `n == MAX_LINE` and no `\\n` at the end of the line. What happened?"
options:
  - text: "`take` ended the read after `MAX_LINE` bytes: the line is longer than the cap, and the answer is 414"
    correct: true
  - text: "The client closed the connection"
    why: "A client that closed before sending anything gives `Ok(0)`. `take`'s end, after `MAX_LINE` bytes, looks like EOF to `read_line` too, which is why the length is checked."
  - text: "`read_line` failed on bytes that aren't UTF-8"
    why: "That's an `Err`, not an `Ok(n)`."
explain: "\"will read at most limit bytes, after which it will always return EOF (Ok(0))\". The server never holds more than `MAX_LINE` bytes of the line."
```

```quiz
id: reset-loses-answer
question: "The server answers 414 after 8 KiB of a 50 MB line, and drops the connection. In 6 of 10 runs, `nc` printed nothing. Why?"
options:
  - text: "The socket was closed with the client's data unread, so the kernel sent a reset, which ended the connection before `nc` had the 414"
    correct: true
  - text: "The server never wrote the 414"
    why: "It wrote it every time: 4 runs got it. And `TcpOutRsts` went up by ten, one reset per run."
  - text: "`nc -N` closed the connection before the answer came"
    why: "`-N` only closes `nc`'s sending side, at the end of its input. The reset came from the server."
explain: "RFC 9112: \"the reset packet might erase the client's unacknowledged input buffers before they can be read\"."
```

```quiz
id: drain-stages
question: "The end of `handle_connection` is `stream.shutdown().await`, then `io::copy(&mut stream, &mut io::sink())` inside a 1-second `timeout`. What does each do?"
options:
  - text: "`shutdown` closes the sending side, so the answer ends; `copy` reads and drops what the client still sends, until it closes or a second passes"
    correct: true
  - text: "`shutdown` closes the connection; `copy` sends the rest of the answer"
    why: "`shutdown` is the half-close: the server can still read. `copy` reads from `stream` and writes to `sink`."
  - text: "`copy` keeps the client's data, in case the server needs it"
    why: "`io::sink()` drops everything written to it: `VmHWM` stayed at 7012 kB."
explain: "Then the socket closes with nothing unread, and no reset: 10 of 10 runs got the 414."
```

```quiz
id: permit-before-accept
question: "The loop takes a permit with `acquire_owned().await`, then calls `accept`. Two `/sleep`s hold both permits, and `/` comes. What happens to `/`?"
options:
  - text: "The kernel completes its connection, and it waits in the listen backlog until a permit comes back and the loop accepts it"
    correct: true
  - text: "`curl` can't connect, and fails at once"
    why: "`ss` showed `LISTEN 1 128`: one connection waiting to be accepted. `/` got its page after 3.99 seconds."
  - text: "The server answers 503"
    why: "That's `try_acquire_owned` with the 503 in the `else`. `acquire_owned` waits."
explain: "Without a deadline on the request line, two idle connections would hold both permits for good."
```

```quiz
id: let-else-503
question: "`let Ok(permit) = Arc::clone(&permits).try_acquire_owned() else { …; continue; };`. Why must the `else` block end in `continue`?"
options:
  - text: "A let-else's `else` must leave: without a permit there's nothing to bind `permit` to"
    correct: true
  - text: "`continue` gives the permit back"
    why: "There's no permit in the `else` block: `try_acquire_owned` gave `TryAcquireError::NoPermits`."
  - text: "It doesn't have to: the code after it would run without a permit"
    why: "The `else` block of a let-else must diverge: `continue`, `break`, `return` or a panic. Otherwise it doesn't compile."
explain: "The `continue` also drops `stream`, closing the connection after the 503."
```

## Practice

```task
id: read-timeout
title: A deadline for the request line
goal: |
  `~/lab/hello-timeout` is the tokio server of the last lesson: it waits for a request line for as long as the client likes.

  Give the request line a deadline of 3 seconds. A client that hasn't sent a whole line by then gets `HTTP/1.1 408 REQUEST TIMEOUT` with `Content-Length: 0` and no body, and the connection is closed. The deadline is on the whole line, not on each read: a client that sends a letter a second still gets the 408 after 3 seconds. Once the line is in, the deadline is over: `/sleep` still gets its page after 5 seconds, `/` its page, and anything else a 404.

  The checks start the server themselves: stop yours first.
hints:
  - "`tokio::time::timeout(Duration::from_secs(3), future)` gives `Err` when the time has passed. Pass it the future `next_line()` returns, and `.await` the `timeout`."
  - "The `Ok` side holds `next_line`'s own `io::Result<Option<String>>`: match `Ok(Ok(Some(line)))`, and `return` for the rest."
  - "Only the reading goes inside the `timeout`. Around `handle_connection` as a whole, it would cut `/sleep` off too."
folder: /home/learner/lab/hello-timeout
setup: |
  @include shared/hello.sh
  hello_async 1 /home/learner/lab/hello-timeout
checks:
  - name: "a client that sends nothing gets `408 REQUEST TIMEOUT`, with `Content-Length: 0`, after about 3 seconds"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-timeout || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-timeout.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-timeout.err; exit 0; }
      start_bin ./target/debug/hello-timeout 8080 || exit 0
      start=$(date +%s)
      timeout 15 nc -d 127.0.0.1 8080 | tr -d '\r' > /var/cache/sy-grade/hello-timeout.answer
      took=$(($(date +%s) - start))
      echo "first line: $(head -n 1 /var/cache/sy-grade/hello-timeout.answer | grep . || echo '(nothing)')"
      if grep -q -i -x 'content-length: 0' /var/cache/sy-grade/hello-timeout.answer; then echo "Content-Length: 0"; else echo "no Content-Length: 0 header"; fi
      if [ $took -ge 2 ] && [ $took -le 4 ]; then echo "after about 3 seconds"; else echo "after ${took}s"; fi
      stop_bin
    expect: |
      first line: HTTP/1.1 408 REQUEST TIMEOUT
      Content-Length: 0
      after about 3 seconds
    timeout: 300
  - name: "a client that sends a letter a second gets the 408 before its line is done"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-timeout || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-timeout.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-timeout.err; exit 0; }
      start_bin ./target/debug/hello-timeout 8080 || exit 0
      start=$(date +%s)
      # the time the first line of the answer came, not the time the pipeline ended
      got=$( (for c in G E T ' ' / ' ' H T T P; do printf %s "$c"; sleep 1; done) 2>/dev/null | timeout 20 nc 127.0.0.1 8080 | { IFS= read -r l; echo "$(date +%s) $(printf %s "$l" | tr -d '\r')"; cat > /dev/null; })
      took=$((${got%% *} - start))
      line=${got#* }
      echo "first line: ${line:-(nothing)}"
      if [ $took -le 5 ]; then echo "before the line was done"; else echo "after ${took}s"; fi
      stop_bin
    expect: |
      first line: HTTP/1.1 408 REQUEST TIMEOUT
      before the line was done
    timeout: 300
  - name: "the deadline is only on the request line: `/sleep` still gets its page, and `/` and a 404 work"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-timeout || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-timeout.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-timeout.err; exit 0; }
      start_bin ./target/debug/hello-timeout 8080 || exit 0
      echo "/: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      echo "/sleep: $(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep 2>&1)"
      echo "/nothing: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/nothing 2>&1)"
      stop_bin
    expect: |
      /: 200
      /sleep: 200
      /nothing: 404
    timeout: 300
solution: |
  cd /home/learner/lab/hello-timeout
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  def rep(a, b):
      global t
      assert t.count(a) == 1, a
      t = t.replace(a, b)
  rep("#[tokio::main]", "const READ_TIMEOUT: Duration = Duration::from_secs(3);\n\n#[tokio::main]")
  rep("""    let request_line = buf_reader.lines().next_line().await.unwrap().unwrap();
  """, """    let request_line = match time::timeout(READ_TIMEOUT, buf_reader.lines().next_line()).await {
          Ok(Ok(Some(line))) => line,
          // closed before a line, or a read error: no one to answer
          Ok(_) => return,
          Err(_) => {
              let _ = stream
                  .write_all(b"HTTP/1.1 408 REQUEST TIMEOUT\\r\\nContent-Length: 0\\r\\n\\r\\n")
                  .await;
              return;
          }
      };
  """)
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: line-limit
title: A cap on the request line
goal: |
  `~/lab/hello-line` is the tokio server of the last lesson: `next_line` reads a request line of any length, and keeps all of it.

  Cap the request line at 1024 bytes. A line that's longer gets `HTTP/1.1 414 URI TOO LONG` with `Content-Length: 0` and no body, after the server has read about 1024 bytes of it: a 50 MB line must not take 50 MB of memory. The answer must reach a client that is still sending, every time, and not be lost to a reset. Lines under the cap work as before: `/` and `/sleep` get the page, anything else a 404.

  The checks start the server themselves: stop yours first.
hints:
  - "`AsyncReadExt::take(1024)` on the `BufReader` gives a reader that ends after 1024 bytes. `read_line` on it returns the number of bytes read; at the cap with no `\\n` at the end, the line is too long."
  - "`read_line` keeps the `\\r\\n`: `trim_end()` before comparing the line."
  - "Closing a socket with the client's data still unread sends a reset. After the answer: `stream.shutdown().await`, then `io::copy` from the stream into `io::sink()`, inside a `time::timeout`."
folder: /home/learner/lab/hello-line
setup: |
  @include shared/hello.sh
  hello_async 1 /home/learner/lab/hello-line
checks:
  - name: "a 2000-byte path gets `414`, with `Content-Length: 0`, and a 900-byte one doesn't"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-line || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-line.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-line.err; exit 0; }
      start_bin ./target/debug/hello-line 8080 || exit 0
      long=$(head -c 2000 /dev/zero | tr '\0' a)
      short=$(head -c 900 /dev/zero | tr '\0' a)
      s=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code} %header{content-length}' "http://127.0.0.1:8080/$long" 2>&1)
      case $s in
      "414 0") echo "2000-byte path: 414, with Content-Length: 0" ;;
      *) echo "2000-byte path: $s" ;;
      esac
      echo "900-byte path: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "http://127.0.0.1:8080/$short" 2>&1)"
      stop_bin
    expect: |
      2000-byte path: 414, with Content-Length: 0
      900-byte path: 404
    timeout: 300
  - name: "a 50 MB line gets the 414 three times out of three, and the server never holds it"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-line || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-line.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-line.err; exit 0; }
      start_bin ./target/debug/hello-line 8080 || exit 0
      for i in 1 2 3; do
        { printf 'GET /'; head -c 50000000 /dev/zero | tr '\0' a; } | timeout 30 nc -N 127.0.0.1 8080 | head -n 1 | tr -d '\r' | grep . || echo "(nothing)"
      done | sort | uniq -c | sed 's/^ *//'
      hwm=$(awk '/^VmHWM/ { print $2 }' /proc/$bin/status)
      if [ "$hwm" -lt 30000 ]; then echo "memory: under 30 MB at its highest"; else echo "memory: $hwm kB at its highest: it kept the line"; fi
      stop_bin
    expect: |
      3 HTTP/1.1 414 URI TOO LONG
      memory: under 30 MB at its highest
    timeout: 300
  - name: "`/`, `/sleep` and a 404 still work"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-line || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-line.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-line.err; exit 0; }
      start_bin ./target/debug/hello-line 8080 || exit 0
      echo "/: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      echo "/sleep: $(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep 2>&1)"
      echo "/nothing: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/nothing 2>&1)"
      stop_bin
    expect: |
      /: 200
      /sleep: 200
      /nothing: 404
    timeout: 300
solution: |
  cd /home/learner/lab/hello-line
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  def rep(a, b):
      global t
      assert t.count(a) == 1, a
      t = t.replace(a, b)
  rep("    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},", "    io::{self, AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},")
  rep("#[tokio::main]", "const MAX_LINE: u64 = 1024;\n\n#[tokio::main]")
  i = t.index("async fn handle_connection")
  t = t[:i] + """async fn handle_connection(mut stream: TcpStream) {
      let mut request_line = String::new();
      let mut reader = BufReader::new(&mut stream).take(MAX_LINE);

      let (status_line, filename) = match reader.read_line(&mut request_line).await {
          Ok(0) | Err(_) => return,
          Ok(n) if n as u64 == MAX_LINE && !request_line.ends_with('\\n') => {
              ("HTTP/1.1 414 URI TOO LONG", None)
          }
          Ok(_) => match request_line.trim_end() {
              "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", Some("hello.html")),
              "GET /sleep HTTP/1.1" => {
                  time::sleep(Duration::from_secs(5)).await;
                  ("HTTP/1.1 200 OK", Some("hello.html"))
              }
              _ => ("HTTP/1.1 404 NOT FOUND", Some("404.html")),
          },
      };

      let contents = match filename {
          Some(filename) => fs::read_to_string(filename).await.unwrap(),
          None => String::new(),
      };
      let length = contents.len();

      let response = format!("{status_line}\\r\\nContent-Length: {length}\\r\\n\\r\\n{contents}");

      stream.write_all(response.as_bytes()).await.unwrap();

      // close in stages: end the answer, then read and drop what the client still sends
      let _ = stream.shutdown().await;
      let _ = time::timeout(Duration::from_secs(1), io::copy(&mut stream, &mut io::sink())).await;
  }
  """
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: max-connections
title: Two at a time, 503 for the rest
goal: |
  `~/lab/hello-cap` is the tokio server of the last lesson: it takes every connection that comes.

  Let it serve at most 2 connections at a time. A connection past that gets `HTTP/1.1 503 SERVICE UNAVAILABLE` with `Content-Length: 0` at once, without waiting for a place, and is closed. When a connection ends, its place is free again: after any number of requests, two at a time are served.

  The checks start the server themselves: stop yours first.
hints:
  - "`Arc::new(tokio::sync::Semaphore::new(2))`, and `Arc::clone(&permits).try_acquire_owned()` after each `accept`: it doesn't wait, and gives `Err` when no permit is left."
  - "`let Ok(permit) = … else { …; continue; };`: write the 503 in the `else` block."
  - "Move the permit into the task, `tokio::spawn(async move { … })`, and drop it once `handle_connection` has finished."
folder: /home/learner/lab/hello-cap
setup: |
  @include shared/hello.sh
  hello_async 1 /home/learner/lab/hello-cap
checks:
  - name: "with two `/sleep`s running, a third request gets `503` at once, with `Content-Length: 0`, and the two get their pages"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-cap || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-cap.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-cap.err; exit 0; }
      start_bin ./target/debug/hello-cap 8080 || exit 0
      # the server runs in the background too: wait for the curls by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-cap.s1 2>&1 ) &
      s1=$!
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-cap.s2 2>&1 ) &
      s2=$!
      sleep 1
      s=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code} %{time_total} %header{content-length}' http://127.0.0.1:8080/ 2>/var/cache/sy-grade/hello-cap.curl)
      case $s in
      000*) echo "/: $(cat /var/cache/sy-grade/hello-cap.curl)" ;;
      *)
        set -- $s
        if [ "${2%%.*}" -lt 2 ]; then echo "/: $1, at once"; else echo "/: $1 after $2s: it waited"; fi
        if [ "$1" = 503 ]; then echo "Content-Length: ${3:-(none)}"; fi
        ;;
      esac
      wait $s1 $s2
      echo "/sleep: $(cat /var/cache/sy-grade/hello-cap.s1)"
      echo "/sleep: $(cat /var/cache/sy-grade/hello-cap.s2)"
      stop_bin
    expect: |
      /: 503, at once
      Content-Length: 0
      /sleep: 200
      /sleep: 200
    timeout: 300
  - name: "once the two are done, their places are free again"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-cap || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-cap.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-cap.err; exit 0; }
      start_bin ./target/debug/hello-cap 8080 || exit 0
      ( curl -sS --max-time 20 -o /dev/null http://127.0.0.1:8080/sleep > /dev/null 2>&1 ) &
      s1=$!
      ( curl -sS --max-time 20 -o /dev/null http://127.0.0.1:8080/sleep > /dev/null 2>&1 ) &
      s2=$!
      wait $s1 $s2
      for i in 1 2 3 4; do curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/ 2>&1; done | tr '\n' ' ' | sed 's/^/afterwards, \/ four times: /; s/ $//'
      echo
      stop_bin
    expect: |
      afterwards, / four times: 200 200 200 200
    timeout: 300
solution: |
  cd /home/learner/lab/hello-cap
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  def rep(a, b):
      global t
      assert t.count(a) == 1, a
      t = t.replace(a, b)
  rep("use std::time::Duration;", "use std::{sync::Arc, time::Duration};")
  rep("    net::{TcpListener, TcpStream},\n    time,\n};", "    net::{TcpListener, TcpStream},\n    sync::Semaphore,\n    time,\n};")
  rep("#[tokio::main]", "const MAX_CONNECTIONS: usize = 2;\n\n#[tokio::main]")
  rep("""    loop {
          let (stream, _) = listener.accept().await.unwrap();

          tokio::spawn(handle_connection(stream));
      }""", """    let permits = Arc::new(Semaphore::new(MAX_CONNECTIONS));

      loop {
          let (mut stream, _) = listener.accept().await.unwrap();

          let Ok(permit) = Arc::clone(&permits).try_acquire_owned() else {
              let _ = stream
                  .write_all(b"HTTP/1.1 503 SERVICE UNAVAILABLE\\r\\nContent-Length: 0\\r\\n\\r\\n")
                  .await;
              continue;
          };

          tokio::spawn(async move {
              handle_connection(stream).await;
              drop(permit);
          });
      }""")
  open(p, "w").write(t)
  PY
  cargo build
```
