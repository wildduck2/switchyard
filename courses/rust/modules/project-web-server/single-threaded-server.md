---
id: single-threaded-server
title: "A single-threaded web server"
summary: "The Book's last project is a web server, built here in `~/lab/hello` on port 8080 and carried through this module. This lesson writes its first version: a `TcpListener` that takes connections one at a time, a `BufReader` that reads the request a line at a time, and a response written by hand: a status line, a `Content-Length`, a blank line, a page. curl and nc are the clients. Along the way, what the server does with two servers on one port, a client that never finishes its request, a wrong `Content-Length`, a request line it didn't expect, and a connection that closes before it says anything."
minutes: 50
objectives:
  - "Listen on a TCP port with `TcpListener::bind` and take connections from `incoming()`"
  - "Read an HTTP request's lines with `BufReader` and `lines()`, and know where the request ends"
  - "Write a response by hand: status line, headers, blank line, body, with a `Content-Length` in bytes"
  - "Answer `/` with a page and anything else with a 404, and know which requests a whole-line match leaves out"
  - "Read what curl and the server print when the server panics, closes early, or sends the wrong length"
sources:
  - title: "The Rust Programming Language, Final Project: Building a Multithreaded Web Server"
    url: https://doc.rust-lang.org/book/ch21-00-final-project-a-web-server.html
  - title: "The Rust Programming Language, Building a Single-Threaded Web Server"
    url: https://doc.rust-lang.org/book/ch21-01-single-threaded.html
  - title: "std, Struct std::net::TcpListener"
    url: https://doc.rust-lang.org/std/net/struct.TcpListener.html
  - title: "std, Struct std::net::TcpStream"
    url: https://doc.rust-lang.org/std/net/struct.TcpStream.html
  - title: "std, Trait std::io::BufRead"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
  - title: "std, Struct std::io::BufReader"
    url: https://doc.rust-lang.org/std/io/struct.BufReader.html
  - title: "std, Function std::fs::read_to_string"
    url: https://doc.rust-lang.org/std/fs/fn.read_to_string.html
resources:
  - title: "RFC 9112, HTTP/1.1"
    url: https://www.rfc-editor.org/rfc/rfc9112.html
    kind: reference
    note: "HTTP/1.1's messages as they go over a connection: the request line, the status line, the headers, and how a body's length is known."
  - title: "RFC 9110, HTTP Semantics"
    url: https://www.rfc-editor.org/rfc/rfc9110.html
    kind: reference
    note: "What methods, status codes and headers mean, 404 and 405 among them."
  - title: "curl, man page"
    url: https://curl.se/docs/manpage.html
    kind: reference
    note: "Every option this module uses: `-i`, `-v`, `-o`, `-w`, `-X`, `--http1.0`, and the exit codes."
---

## The project

The Book ends with a project: "For our final project, we'll make a web server that says "Hello!" and looks like Figure 21-1 in a web browser." This module builds it, then goes further:

- This lesson: a server that takes one connection at a time and answers each with a page.
- Lesson 2: a thread pool, so that a slow request doesn't hold up the others.
- Lesson 3: shutting the pool down cleanly, with `Drop`.
- Lesson 4: the same server on tokio.
- Lesson 5: limits and timeouts, for clients that send too much or too slowly.

The Book builds HTTP by hand, to show how it works: "the method we'll use won't be the best way to build a web server with Rust." Crates on crates.io "provide more complete web server and thread pool implementations than we'll build." The point is to learn what those crates do.

Two changes from the Book. Its server listens on port 7878; this sandbox keeps ports 8080 to 8089 for the servers you write, so yours listens on 8080. And its client is a browser; yours are `curl`, which makes HTTP requests, and `nc` (netcat), which sends whatever text you give it. Run the server in one terminal, and the clients in another.

Make the package in `~/lab`:

```console runnable
$ cargo new hello
    Creating binary (application) `hello` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

## Listening for connections

Listing 21-1, with port 8080:

```console runnable
$ cat src/main.rs
use std::net::TcpListener;

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        println!("Connection established!");
    }
}
$ cargo build -q
warning: unused variable: `stream`
 --> src/main.rs:7:13
  |
7 |         let stream = stream.unwrap();
  |             ^^^^^^ help: if this is intentional, prefix it with an underscore: `_stream`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default
```

- `TcpListener::bind("127.0.0.1:8080")` opens a socket on that address and port, and listens. `127.0.0.1` is the loopback address: only programs on the same machine can connect. `bind` returns a `Result`; the Book unwraps it, so a failure stops the program.
- `listener.incoming()` is an iterator over connections as they arrive. "Iterating over it is equivalent to calling TcpListener::accept in a loop." "The returned iterator will never return None", so the `for` loop never ends on its own.
- Each item is a `Result<TcpStream>`: "we're not actually iterating over connections. Instead, we're iterating over connection attempts." An attempt can fail, for example when the process has too many connections open.
- The warning: `stream` isn't used. The loop only counts connections for now.

Run it with `cargo run`, and in another terminal, two requests with curl. `-sS` makes curl quiet except for errors, and `echo "exit status: $?"` prints curl's exit status:

```console runnable
$ curl -sS http://127.0.0.1:8080; echo "exit status: $?"
curl: (56) Recv failure: Connection reset by peer
exit status: 56
$ curl -sS http://127.0.0.1:8080/test; echo "exit status: $?"
curl: (56) Recv failure: Connection reset by peer
exit status: 56
```

The server's terminal:

```console runnable
$ cargo run
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Connection established!
Connection established!
```

- `Connection established!` twice: one connection per curl. A browser can open several for one page: the page, `/favicon.ico`, and retries.
- curl got nothing back: the server never writes. At the end of each loop pass, `stream` is dropped, and "The connection will be closed when the value is dropped."
- curl reported two different errors for the same thing. `(52) Empty reply from server`: the connection closed before curl's request arrived, and curl read an empty reply. `(56) Recv failure: Connection reset by peer`: the request had arrived, and the server closed the connection without reading it. Linux answers a close with unread data by resetting the connection, since the data is lost. Which one you get depends on timing.
- `curl -sS http://127.0.0.1:8080/test` asked for `/test`; the server can't tell, since it reads nothing.

### Two servers, one port

With that server running, a second copy, run straight from `target/debug`:

```console runnable
$ ./target/debug/hello; echo "exit status: $?"

thread 'main' (482300) panicked at src/main.rs:4:56:
called `Result::unwrap()` on an `Err` value: Os { code: 98, kind: AddrInUse, message: "Address already in use" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status: 101
$ ss -ltnp 'sport = :8080'
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess                           
LISTEN 0      128        127.0.0.1:8080      0.0.0.0:*    users:(("hello",pid=482280,fd=3))
```

- `AddrInUse`, `Address already in use`, error 98: one listener per address and port. The first server has it. `bind`'s `unwrap()` turned the error into a panic, and the panic into exit status 101.
- `ss -ltnp` lists listening TCP sockets (`-l`, `-t`) with numeric ports (`-n`) and the process that has each (`-p`); `'sport = :8080'` keeps the ones on port 8080. `users:(("hello",pid=…,fd=3))`: the first `hello` has it, as its file descriptor 3.
- `Send-Q`, for a listening socket, is its backlog: how many connections the kernel holds for it before it accepts them, 128 here. `Recv-Q` is how many are waiting now.

When you see `Address already in use`, find the old server's terminal and stop it with Ctrl-C.

### Ports under 1024

On most Linux machines, only root may listen on a port below 1024, the range kept for well-known services: 80 for HTTP, 443 for HTTPS. The limit is a setting:

```console runnable
$ cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0
```

- `ip_unprivileged_port_start` is the first port any user may bind. The kernel's default is 1024. This sandbox runs in a container, and Docker sets it to 0 there, so any port is open to you. On a machine where it's 1024, binding port 80 as yourself fails with `Permission denied (os error 13)`.

## Reading the request

Listing 21-2 reads the request and prints it:

```console runnable
$ cat src/main.rs
use std::{
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let http_request: Vec<_> = buf_reader
        .lines()
        .map(|result| result.unwrap())
        .take_while(|line| !line.is_empty())
        .collect();

    println!("Request: {http_request:#?}");
}
$ cargo build -q
warning: variable does not need to be mutable
  --> src/main.rs:16:22
   |
16 | fn handle_connection(mut stream: TcpStream) {
   |                      ----^^^^^^
   |                      |
   |                      help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default
```

- `use std::io::prelude::*` brings the I/O traits into scope, `Read`, `Write` and `BufRead` among them; their methods, `lines` and `write_all`, need them.
- `handle_connection` takes the stream. `BufReader::new(&stream)` wraps a reference to it: `&TcpStream` implements `Read` too, so the stream stays usable for writing.
- A `BufReader` reads from the socket in large chunks and hands them out in pieces. Its buffer's size: "The default is currently 8 KiB, but may change in the future."
- `lines()` comes from `BufRead`. "The iterator returned from this function will yield instances of io::Result<String>. Each string returned will not have a newline byte (the 0xA byte) or CRLF (0xD, 0xA bytes) at the end."
- `.map(|result| result.unwrap())` takes the `String` out of each `Result`, and panics on an error.
- `.take_while(|line| !line.is_empty())` stops at the first empty line: "The browser signals the end of an HTTP request by sending two newline characters in a row".
- The warning: `stream` is `mut`, but nothing writes to it yet. Listing 21-3 will.

Two requests; the second asks for `/test?q=1`, and `-H` gives it its own `Accept` header:

```console runnable
$ curl -sS http://127.0.0.1:8080; echo "exit status: $?"
curl: (52) Empty reply from server
exit status: 52
$ curl -sS http://127.0.0.1:8080/test?q=1 -H 'Accept: text/html'; echo "exit status: $?"
curl: (52) Empty reply from server
exit status: 52
```

```console runnable
$ cargo run
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Request: [
    "GET / HTTP/1.1",
    "Host: 127.0.0.1:8080",
    "User-Agent: curl/8.18.0",
    "Accept: */*",
]
Request: [
    "GET /test?q=1 HTTP/1.1",
    "Host: 127.0.0.1:8080",
    "User-Agent: curl/8.18.0",
    "Accept: text/html",
]
```

- The request is text, a line at a time. `GET / HTTP/1.1`, then three headers that curl sends by itself: `Host`, the address you asked for; `User-Agent`, the client; `Accept`, the kinds of answer it takes, `*/*` for anything.
- In the second, the path is `/test?q=1`: the query string comes with it, as part of the line. And `Accept: text/html` replaced curl's own `Accept`.
- curl's errors are `(52) Empty reply from server` both times: the server read the whole request and closed the connection without answering.

### The bytes on the wire

`nc` sends exactly what it's given, and `printf` writes `\r\n` as the two bytes CR and LF. `-N` closes nc's side of the connection after its input ends:

```console runnable
$ printf 'GET /raw HTTP/1.1\r\nHost: anything\r\n\r\n' | nc -N 127.0.0.1 8080; echo "exit status: $?"
exit status: 0
$ printf 'hello\nworld\n\n' | nc -N 127.0.0.1 8080
```

```console runnable
…
Request: [
    "GET /raw HTTP/1.1",
    "Host: anything",
]
Request: [
    "hello",
    "world",
]
```

- A request with only a `Host` header, of any value: the server prints what it gets.
- `hello`, `world`, a blank line: not HTTP, but lines, so the server printed them as a request. It checks nothing yet.
- `lines()` splits at `\n` with or without a `\r` before it: `hello\n` and `GET /raw HTTP/1.1\r\n` both lost their line endings.

### A request that never ends

The server reads lines until a blank one. A client that sends a request line and then nothing, and keeps the connection open, holds it there. In the background, `nc` sends `GET /slow HTTP/1.1` and waits; `timeout 3` stops it after three seconds. Meanwhile, curl, which `timeout 2` stops after two:

```console runnable
$ (printf 'GET /slow HTTP/1.1\r\n'; sleep 5) | timeout 3 nc 127.0.0.1 8080 &
$ timeout 2 curl -sS http://127.0.0.1:8080/; echo "exit status: $?"
exit status: 124
```

```console runnable
…
Request: [
    "GET /slow HTTP/1.1",
]
Request: [
    "GET / HTTP/1.1",
    "Host: 127.0.0.1:8080",
    "User-Agent: curl/8.18.0",
    "Accept: */*",
]
```

- curl never got an answer, and `timeout` stopped it: exit status 124 is `timeout`'s own.
- The server was in `handle_connection`, waiting for the slow client's next line. Its loop calls `accept` again only when `handle_connection` returns, so curl's connection waited in the backlog.
- After three seconds `nc` was stopped and its connection closed. The iterator ended at the end of the stream, and the server printed the one line it got.
- Then it accepted curl's connection and printed its request, which was still there, although curl had gone.

One connection at a time: any client that is slow to send holds up every other. Lessons 2 and 4 serve connections at the same time; lesson 5 gives a slow client a deadline.

## The request, line by line

"HTTP is a text-based protocol, and a request takes this format":

```text
Method Request-URI HTTP-Version CRLF
headers CRLF
message-body
```

- The request line: the method, `GET`, which asks for something; the request URI, `/` or `/test?q=1`, what it asks for; the version, `HTTP/1.1`. Single spaces between them, and CRLF, `\r\n`, at the end.
- Then the headers, each `Name: value` and CRLF, then an empty line: the CRLF alone. That's the blank line `take_while` stops at.
- Then the body. "GET requests have no body." A `POST` would have one, and a `Content-Length` header saying how long it is.

## Writing a response

"Responses have the following format":

```text
HTTP-Version Status-Code Reason-Phrase CRLF
headers CRLF
message-body
```

The smallest one: "HTTP version 1.1 and has a status code of 200, an OK reason phrase, no headers, and no body": `HTTP/1.1 200 OK\r\n\r\n`. Listing 21-3 writes it in place of the `println!`:

```console runnable
$ cat src/main.rs
use std::{
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let http_request: Vec<_> = buf_reader
        .lines()
        .map(|result| result.unwrap())
        .take_while(|line| !line.is_empty())
        .collect();

    let response = "HTTP/1.1 200 OK\r\n\r\n";

    stream.write_all(response.as_bytes()).unwrap();
}
```

- `stream.write_all(response.as_bytes())`: `write_all` takes bytes, `&[u8]`, so `as_bytes()` turns the `&str` into them. "This method will not return until the entire buffer has been successfully written or such an error occurs."
- `http_request` is still read, but no longer used: Cargo warns about it, as `unused variable`, when `cargo run` builds it.

```console runnable
$ curl -sS http://127.0.0.1:8080; echo "exit status: $?"
exit status: 0
$ curl -sS -i http://127.0.0.1:8080
HTTP/1.1 200 OK

$ curl -sS -v http://127.0.0.1:8080 2>&1 | grep -v '^\* *\(Trying\|IPv[46]\|Established\|using\|Request\|  \)'
> GET / HTTP/1.1
> Host: 127.0.0.1:8080
> User-Agent: curl/8.18.0
> Accept: */*
> 
< HTTP/1.1 200 OK
* no chunk, no close, no size. Assume close to signal end
< 
{ [0 bytes data]
* shutting down connection #0
```

```console runnable
$ cargo run
   Compiling hello v0.1.0 (/home/learner/lab/hello)
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/hello`
```

- curl's exit status is 0 now, and it printed nothing: the body is empty.
- `-i` includes the response's status line and headers in curl's output: `HTTP/1.1 200 OK`, then the blank line.
- `-v` shows both sides: `>` lines are what curl sent, `<` lines what came back, `*` lines curl's own notes. The request is the one the server printed in Listing 21-2, and the blank `>` line ends it.
- `* no chunk, no close, no size. Assume close to signal end`: the response gave curl no way to know where its body ends: no `Content-Length`, no chunked encoding, no `Connection: close`. So curl read until the server closed the connection, and took that as the end.

## Returning real HTML

Listing 21-4 is `hello.html`, in the package's folder, next to `Cargo.toml`, not in `src`:

```console runnable
$ cat hello.html
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Hi from Rust</p>
  </body>
</html>
$ wc -c hello.html
176 hello.html
$ cat src/main.rs
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let http_request: Vec<_> = buf_reader
        .lines()
        .map(|result| result.unwrap())
        .take_while(|line| !line.is_empty())
        .collect();

    let status_line = "HTTP/1.1 200 OK";
    let contents = fs::read_to_string("hello.html").unwrap();
    let length = contents.len();

    let response =
        format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).unwrap();
}
```

- `wc -c` counts bytes: 176.
- `fs::read_to_string("hello.html")` reads the whole file into a `String`; the `unwrap()` stops the program if it can't.
- The response is now `status_line`, CRLF, a header `Content-Length: 176`, CRLF, CRLF, and the page. "To ensure a valid HTTP response, we add the Content-Length header, which is set to the size of our response body".
- `http_request` is still collected and unused, as before.

```console runnable
$ curl -sS -i http://127.0.0.1:8080
HTTP/1.1 200 OK
Content-Length: 176

<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Hi from Rust</p>
  </body>
</html>
$ curl -sS http://127.0.0.1:8080/something-else
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Hi from Rust</p>
  </body>
</html>
$ printf 'GET / HTTP/1.1\r\n\r\n' | nc -N 127.0.0.1 8080 | head -c 60 | od -c
0000000   H   T   T   P   /   1   .   1       2   0   0       O   K  \r
0000020  \n   C   o   n   t   e   n   t   -   L   e   n   g   t   h   :
0000040       1   7   6  \r  \n  \r  \n   <   !   D   O   C   T   Y   P
0000060   E       h   t   m   l   >  \n   <   h   t   m
0000074
```

- `Content-Length: 176`: `contents.len()`, the bytes `wc -c` counted.
- `/something-else` got the page too: "we're ignoring the request data in http_request and just sending back the contents of the HTML file unconditionally."
- `od -c` shows each byte: `\r  \n` after `OK`, then the header, then `\r  \n  \r  \n`: the header's end and the blank line. The page's own lines end in `\n` alone: the body is whatever bytes the file has.

### Content-Length counts bytes

The header has to be the body's exact length. Set it to 40, a number shorter than the page:

```console runnable
$ grep -n 'let length' src/main.rs
27:    let length = 40;
$ curl -sS http://127.0.0.1:8080; s=$?; echo; echo "exit status: $s"
<!DOCTYPE html>
<html lang="en">
  <head
exit status: 0
```

- curl read 40 bytes and stopped: the page is cut at `<head`. Exit status 0: curl got what the header promised, and couldn't tell anything was missing.

Then 300, more than the page has:

```console runnable
$ grep -n 'let length' src/main.rs
27:    let length = 300;
$ curl -sS -o /dev/null http://127.0.0.1:8080; echo "exit status: $?"
curl: (18) end of response with 124 bytes missing
exit status: 18
```

- `(18) end of response with 124 bytes missing`: 300 promised, 176 sent, and the connection closed. Exit status 18. A server that kept the connection open would leave curl waiting for the rest instead.

And the mistake that's easy to make: counting characters. `chars().count()` counts `char`s, and `len()` counts bytes. With a page that says `Grüße`:

```console runnable
$ grep -n 'let length' src/main.rs
27:    let length = contents.chars().count();
$ grep -n 'from Rust' hello.html
9:    <p>Grüße from Rust</p>
$ wc -c hello.html
181 hello.html
$ curl -sS -i http://127.0.0.1:8080
HTTP/1.1 200 OK
Content-Length: 179

<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Grüße from Rust</p>
  </body>
</html
```

- The file is 181 bytes; the header says 179. `ü` and `ß` are 2 bytes each in UTF-8, and one `char` each.
- curl stopped 2 bytes short: the page ends `</html`, without the `>` and the newline. With only ASCII in the file, the two counts agree, and the mistake hides.
- `String::len` is the length in bytes. That's what `Content-Length` wants.

## Validating the request

Listing 21-6 reads only the request line and answers `/` with the page; Listing 21-7 answers anything else with a 404 and `404.html`, Listing 21-8, next to `hello.html`:

```console runnable
$ cat src/main.rs
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let request_line = buf_reader.lines().next().unwrap().unwrap();

    if request_line == "GET / HTTP/1.1" {
        let status_line = "HTTP/1.1 200 OK";
        let contents = fs::read_to_string("hello.html").unwrap();
        let length = contents.len();

        let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

        stream.write_all(response.as_bytes()).unwrap();
    } else {
        let status_line = "HTTP/1.1 404 NOT FOUND";
        let contents = fs::read_to_string("404.html").unwrap();
        let length = contents.len();

        let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

        stream.write_all(response.as_bytes()).unwrap();
    }
}
$ cargo build -q
```

- `buf_reader.lines().next()` is the first line. The first `unwrap()` takes it out of the `Option`: `None` if the stream ended before a line. The second takes it out of the `Result`.
- `request_line == "GET / HTTP/1.1"` compares the whole line.
- `HTTP/1.1 404 NOT FOUND`: status code 404, "which signals that the content for the request was not found."

```console runnable
$ curl -sS -i http://127.0.0.1:8080/something-else
HTTP/1.1 404 NOT FOUND
Content-Length: 206

<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Oops!</h1>
    <p>Sorry, I don't know what you're asking for.</p>
  </body>
</html>
$ curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/
200
$ curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/foo
404
```

- `-o /dev/null` throws the body away, and `-w '%{http_code}\n'` prints the status code after the transfer: 200 for `/`, 404 for `/foo`.

### What the match leaves out

`"GET / HTTP/1.1"` is one exact line. Four requests for `/` that aren't it:

```console runnable
$ curl -sS -o /dev/null -w '%{http_code}\n' --http1.0 http://127.0.0.1:8080/
404
$ curl -sS -o /dev/null -w '%{http_code}\n' -X POST http://127.0.0.1:8080/
404
$ curl -sS -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8080/?lang=en'
404
$ curl -sS -o /dev/null -w '%{http_code}\n' -I http://127.0.0.1:8080/
404
```

- `--http1.0`: the line ends `HTTP/1.0`.
- `-X POST`: the method is `POST`.
- `/?lang=en`: the query string is part of the line.
- `-I` sends `HEAD`, which asks for the headers alone.

All four got the 404 page. Matching on the whole line is the Book's simplification; a real server reads the method, the path and the version separately. Practice asks you to.

### The rest of the request

The server now reads one line and never reads the headers. Each connection is closed with them unread, which, as in Listing 21-1, makes Linux reset it. The response is written before that, though. 200 requests, each with a 20,000-byte header, more than the `BufReader`'s first 8 KiB read takes in:

```console runnable
$ for i in $(seq 200); do curl -sS -o /dev/null -w '%{http_code}\n' -H "X-Pad: $(printf '%020000d' 0)" http://127.0.0.1:8080/ 2>&1; done | sort | uniq -c
    200 200
```

- 200 of 200 got their page: the response arrived before the reset. Over a slower network, a reset can arrive while the client is still sending, and the client can report an error even though the response was sent. Reading the whole request first, as Listing 21-5 did, avoids it.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
```

## When `unwrap` stops the server

Every `unwrap()` in `handle_connection` panics on an error, and a panic in the only thread ends the program: the server, for every client.

A connection that closes without sending anything:

```console runnable
$ nc -N 127.0.0.1 8080 < /dev/null; echo "exit status: $?"
exit status: 0
```

```console runnable
…

thread 'main' (482967) panicked at src/main.rs:19:50:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

```console runnable
$ curl -sS http://127.0.0.1:8080; echo "exit status: $?"
curl: (7) Failed to connect to 127.0.0.1 port 8080 after 0 ms: Could not connect to server
exit status: 7
```

- `nc -N` with no input connects and closes its side at once. The server's `lines().next()` found the stream at its end: `None`.
- `called Option::unwrap() on a None value`, at `src/main.rs:19:50`: line 19, column 50, the first `unwrap()`. The panic ended `main`, and the program.
- The next curl had nothing to connect to: `(7) Failed to connect`, `Could not connect to server`.

A request line that isn't UTF-8: `\351` is the byte 0xE9, `é` in Latin-1, and not valid UTF-8 on its own:

```console runnable
$ printf 'GET /caf\351 HTTP/1.1\r\n\r\n' | nc -N 127.0.0.1 8080; echo "exit status: $?"
exit status: 0
```

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`

thread 'main' (483413) panicked at src/main.rs:19:59:
called `Result::unwrap()` on an `Err` value: Error { kind: InvalidData, message: "stream did not contain valid UTF-8" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `lines()` returns `String`s, which hold UTF-8, so a line that isn't is an error: `InvalidData`, `stream did not contain valid UTF-8`. The second `unwrap()`, at column 59, panicked on it.

Any client can stop this server. Practice makes it answer such connections instead.

## Refactoring

The two branches of Listing 21-7 differ in two values: the status line and the file. Listing 21-9 picks the pair with `if`, and writes the response once:

```console runnable
$ cat src/main.rs
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let request_line = buf_reader.lines().next().unwrap().unwrap();

    let (status_line, filename) = if request_line == "GET / HTTP/1.1" {
        ("HTTP/1.1 200 OK", "hello.html")
    } else {
        ("HTTP/1.1 404 NOT FOUND", "404.html")
    };

    let contents = fs::read_to_string(filename).unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).unwrap();
}
$ cargo build -q
```

- `let (status_line, filename) = if … { (…, …) } else { (…, …) };`: both branches give a tuple of two `&str`s, and the `let` destructures it.
- "The behavior of the code in Listing 21-9 will be the same as that in Listing 21-7."

```console runnable
$ curl -sS -i http://127.0.0.1:8080/
HTTP/1.1 200 OK
Content-Length: 176

<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Hi from Rust</p>
  </body>
</html>
$ curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/foo
404
```

### Where `hello.html` is found

`fs::read_to_string("hello.html")` is a path relative to the program's working directory, not to the program or to `Cargo.toml`. `cargo run` from `~/lab`, with `--manifest-path` naming the package:

```console runnable
$ curl -sS http://127.0.0.1:8080/; echo "exit status: $?"
curl: (52) Empty reply from server
exit status: 52
```

```console runnable
$ cargo run --manifest-path hello/Cargo.toml
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `hello/target/debug/hello`

thread 'main' (483527) panicked at src/main.rs:27:49:
called `Result::unwrap()` on an `Err` value: Os { code: 2, kind: NotFound, message: "No such file or directory" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `NotFound`, `No such file or directory`, at `src/main.rs:27:49`: there's no `~/lab/hello.html`. The panic ended the server, and curl got an empty reply.
- Start the server from the package's folder, `~/lab/hello`, as `cargo run` does there.

## Check yourself

```quiz
id: incoming-items
question: "What does each item of `listener.incoming()` hold?"
options:
  - text: "A `Result<TcpStream>`: a connection attempt, which can fail"
    correct: true
  - text: "A `TcpStream` with the request already read"
    why: "Nothing is read until you read from the stream: Listing 21-1 never does."
  - text: "An `Option<TcpStream>`, `None` when no more clients come"
    why: "\"The returned iterator will never return None\". The loop waits for the next connection."
explain: "\"we're not actually iterating over connections. Instead, we're iterating over connection attempts.\""
```

```quiz
id: addr-in-use
question: "A server listens on 127.0.0.1:8080, and you start a second copy. What does the second do?"
options:
  - text: "Its `bind(...).unwrap()` panics with `AddrInUse`, and it exits with status 101"
    correct: true
  - text: "It waits until the first one stops"
    why: "`bind` returns at once, with `Err`: `Address already in use`."
  - text: "Both serve, and the kernel shares the connections between them"
    why: "One listener per address and port: `ss` shows only the first `hello`."
explain: "Find the first one's terminal and stop it with Ctrl-C, or pick another port."
```

```quiz
id: empty-reply
question: "Listing 21-2's server reads the request and closes the connection without writing. What does curl report?"
options:
  - text: "`(52) Empty reply from server`"
    correct: true
  - text: "`HTTP/1.1 200 OK` and an empty body"
    why: "No status line came back at all. That's Listing 21-3."
  - text: "`(7) Failed to connect`"
    why: "The connection was made, and the request read: the server printed it."
explain: "A connection closed with nothing sent back is an empty reply. In Listing 21-1, which didn't read the request, it could also be `(56) Connection reset by peer`."
```

```quiz
id: request-end
question: "How does Listing 21-2 know where a request's headers end?"
options:
  - text: "At the first empty line: a CRLF right after the last header's CRLF"
    correct: true
  - text: "When the client closes the connection"
    why: "curl keeps its side open to read the answer. A client that ends its request line and waits holds the server, as `nc` did."
  - text: "From the `Content-Length` header"
    why: "That's the length of a body, after the blank line. A `GET` has none."
explain: "`take_while(|line| !line.is_empty())`: \"two newline characters in a row\"."
```

```quiz
id: length-bytes
question: "A page holds `Grüße`. The server sends `Content-Length: contents.chars().count()`. What does curl get?"
options:
  - text: "The page cut short, 2 bytes early"
    correct: true
  - text: "The whole page: `chars().count()` and `len()` are the same"
    why: "Only for ASCII. `ü` and `ß` are 2 bytes each: 181 bytes, 179 `char`s."
  - text: "An error, `end of response with 2 bytes missing`"
    why: "That's a header longer than the body. A shorter one is read without complaint, and the rest ignored."
explain: "`Content-Length` counts bytes: `contents.len()`."
```

```quiz
id: whole-line-match
question: "The server answers `/` only when the request line is `GET / HTTP/1.1`. Which request for `/` gets the 404 page?"
options:
  - text: "`curl --http1.0 http://127.0.0.1:8080/`"
    correct: true
  - text: "`curl -H 'Accept: text/html' http://127.0.0.1:8080/`"
    why: "Headers come after the request line, which the server compares alone."
  - text: "`curl http://127.0.0.1:8080`, with no `/` at the end"
    why: "curl asks for `/` when the URL has no path: the request line is `GET / HTTP/1.1`."
explain: "`GET / HTTP/1.0` isn't `GET / HTTP/1.1`. So are `POST /`, `HEAD /` and `GET /?lang=en`."
```

```quiz
id: empty-connection
question: "A client connects to Listing 21-9's server and closes without sending anything. What happens?"
options:
  - text: "`lines().next()` is `None`, its `unwrap()` panics, and the server stops for everyone"
    correct: true
  - text: "The server answers 404 and goes on"
    why: "There's no line to compare: the first `unwrap()` is on the `Option`, and it panics."
  - text: "The server waits for a line forever"
    why: "The stream is at its end, so `next()` returns at once."
explain: "`called Option::unwrap() on a None value`, then `(7) Failed to connect` for the next client."
```

```quiz
id: relative-path
question: "Where does `fs::read_to_string(\"hello.html\")` look for the file?"
options:
  - text: "In the program's working directory, where it was started"
    correct: true
  - text: "Next to `Cargo.toml`, wherever the program runs"
    why: "From `~/lab` with `--manifest-path`, it panicked with `NotFound`."
  - text: "In `src`, next to `main.rs`"
    why: "The source's folder means nothing once the program is built. The Book puts the file next to `Cargo.toml`, and runs from there."
explain: "A relative path is relative to the working directory: `cargo run` in `~/lab/hello` finds `~/lab/hello/hello.html`."
```

```command
id: curl-include
question: "Request `http://127.0.0.1:8080/` with curl, and show the status line and headers before the body."
accept: ["curl -i http://127.0.0.1:8080/"]
pattern: '^curl (-[sS]*i[sS]*|--include)( -[sS]+)? http://127\.0\.0\.1:8080/?$'
placeholder: curl …
```

```command
id: curl-code
question: "Request `http://127.0.0.1:8080/foo`, throw the body away, and print only the status code."
accept: ["curl -s -o /dev/null -w '%{http_code}\\n' http://127.0.0.1:8080/foo"]
pattern: '^curl( -[sS]+)? -o /dev/null( -[sS]+)? -w ''%\{http_code\}(\\n)?''( -[sS]+)? http://127\.0\.0\.1:8080/foo$'
placeholder: curl …
```

```command
id: ss-port
question: "List the TCP sockets listening on port 8080, with the process that has each."
accept: ["ss -ltnp 'sport = :8080'"]
pattern: '^ss -(?=[ltnp]{4} )(?=\S*l)(?=\S*t)(?=\S*n)(?=\S*p)[ltnp]{4} (''sport = :8080''|"sport = :8080"|sport = :8080)$'
placeholder: ss …
```

## Practice

```task
id: serve-hello
title: Serve hello.html and a 404
goal: |
  In `~/lab/hello`, make the Book's server, as this lesson leaves it: it listens on `127.0.0.1:8080`, answers a request for `/` with `HTTP/1.1 200 OK` and `hello.html`, and anything else with `HTTP/1.1 404 NOT FOUND` and `404.html`, each with a `Content-Length`. The two pages are Listings 21-4 and 21-8, next to `Cargo.toml`.

  Stop your own server before you check: the check starts it.
hints:
  - "`cargo new hello` in `~/lab`, if you haven't made it."
  - "The response is the status line, `\\r\\n`, `Content-Length: ` and the body's length in bytes, `\\r\\n\\r\\n`, then the body."
  - "Run it from `~/lab/hello`, so that `hello.html` is found."
folder: /home/learner/lab/hello
setup: |
  @include shared/hello.sh
  hello 0
checks:
  - name: hello.html and 404.html are the Book's pages
    run: |
      cd /home/learner/lab/hello || exit 1
      grep -c '<h1>Hello!</h1>' hello.html
      grep -c '<h1>Oops!</h1>' 404.html
    expect: |
      1
      1
  - name: "`/` gets 200 and hello.html"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      curl -sS --max-time 10 -D /var/cache/sy-grade/hello.head -o /var/cache/sy-grade/hello.body http://127.0.0.1:8080/
      stop_bin
      head -n 1 /var/cache/sy-grade/hello.head | tr -d '\r'
      length=$(grep -i '^content-length:' /var/cache/sy-grade/hello.head | tr -d '\r' | sed 's/^[^:]*: *//')
      [ "$length" = "$(wc -c < hello.html)" ] && echo "Content-Length is hello.html's size"
      cmp -s /var/cache/sy-grade/hello.body hello.html && echo "the body is hello.html"
    expect: |
      HTTP/1.1 200 OK
      Content-Length is hello.html's size
      the body is hello.html
    timeout: 300
  - name: "`/something-else` gets 404 and 404.html"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      curl -sS --max-time 10 -D /var/cache/sy-grade/hello.head -o /var/cache/sy-grade/hello.body http://127.0.0.1:8080/something-else
      stop_bin
      head -n 1 /var/cache/sy-grade/hello.head | tr -d '\r'
      cmp -s /var/cache/sy-grade/hello.body 404.html && echo "the body is 404.html"
    expect: |
      HTTP/1.1 404 NOT FOUND
      the body is 404.html
    timeout: 300
solution: |
  @include shared/hello.sh
  rm -rf /home/learner/lab/hello
  hello 1
  cd /home/learner/lab/hello
  cargo build
```

```task
id: sturdy-server
title: Don't stop for one bad client
goal: |
  `~/lab/hello-sturdy` is Listing 21-9. A connection that closes before it sends a line stops it, and so does a request line that isn't UTF-8: an `unwrap()` panics, and every client after that gets `Failed to connect`.

  Make `handle_connection` deal with both, and go on serving:

  - a connection that sends no line at all gets no answer: just close it;
  - a request line that can't be read gets `HTTP/1.1 400 BAD REQUEST`, with `Content-Length: 0` and no body.

  Try it with `nc -N 127.0.0.1 8080 < /dev/null`, and with `printf 'GET /caf\351 HTTP/1.1\r\n\r\n' | nc -N 127.0.0.1 8080`.
hints:
  - "`lines().next()` is an `Option<io::Result<String>>`: `match` it with three arms, `None`, `Some(Err(_))` and `Some(Ok(line))`."
  - "`return` from `handle_connection` drops the stream, which closes the connection."
folder: /home/learner/lab/hello-sturdy
setup: |
  @include shared/hello.sh
  hello 1 /home/learner/lab/hello-sturdy
checks:
  - name: an empty connection doesn't stop it
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-sturdy || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-sturdy.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-sturdy.err; exit 0; }
      start_bin ./target/debug/hello-sturdy 8080 || exit 0
      echo "the empty connection got $(timeout 10 nc -N 127.0.0.1 8080 < /dev/null | wc -c) bytes"
      echo "after it, / gets $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      stop_bin
    expect: |
      the empty connection got 0 bytes
      after it, / gets 200
    timeout: 300
  - name: a request line that isn't UTF-8 gets 400, and it goes on
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-sturdy || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-sturdy.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-sturdy.err; exit 0; }
      start_bin ./target/debug/hello-sturdy 8080 || exit 0
      printf 'GET /caf\351 HTTP/1.1\r\n\r\n' | timeout 10 nc -N 127.0.0.1 8080 > /var/cache/sy-grade/hello-sturdy.res
      head -n 1 /var/cache/sy-grade/hello-sturdy.res | tr -d '\r'
      grep -i '^content-length:' /var/cache/sy-grade/hello-sturdy.res | tr -d '\r'
      echo "after it, / gets $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      stop_bin
    expect: |
      HTTP/1.1 400 BAD REQUEST
      Content-Length: 0
      after it, / gets 200
    timeout: 300
solution: |
  cd /home/learner/lab/hello-sturdy
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""    let request_line = buf_reader.lines().next().unwrap().unwrap();
  """, """    // the first line, or why there's none; the reader is done with once it's taken
      let first_line = buf_reader.lines().next();
      let request_line = match first_line {
          // the stream ended before a line: nothing to answer
          None => return,
          // a line that can't be read, such as one that isn't UTF-8
          Some(Err(_)) => {
              let _ = stream.write_all(b"HTTP/1.1 400 BAD REQUEST\\r\\nContent-Length: 0\\r\\n\\r\\n");
              return;
          }
          Some(Ok(line)) => line,
      };
  """)
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: route-by-path
title: Look at the method and the path
goal: |
  `~/lab/hello-routes` is Listing 21-9, which compares the whole request line with `GET / HTTP/1.1`. So `GET / HTTP/1.0` and `GET /?lang=en HTTP/1.1` get the 404 page.

  Make it read the request line's parts, the method, the path and the version, separated by spaces, and answer:

  - a `GET` for `/`, with any version and any query string after a `?`: `HTTP/1.1 200 OK` and `hello.html`;
  - a `GET` for any other path: `HTTP/1.1 404 NOT FOUND` and `404.html`;
  - any other method: `HTTP/1.1 405 METHOD NOT ALLOWED`, with a header `Allow: GET`, `Content-Length: 0`, and no body.
hints:
  - "`request_line.split(' ')` gives the parts. A `match` on the first two can do the rest."
  - "The path is the part before a `?`: `split('?').next()`, or `split_once('?')`."
  - "A 405 response must say which methods the resource allows: that's the `Allow` header."
folder: /home/learner/lab/hello-routes
setup: |
  @include shared/hello.sh
  hello 1 /home/learner/lab/hello-routes
checks:
  - name: "GET for `/` gets 200, with HTTP/1.0 and with a query"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-routes || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-routes.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-routes.err; exit 0; }
      start_bin ./target/debug/hello-routes 8080 || exit 0
      curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/
      curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' --http1.0 http://127.0.0.1:8080/
      curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8080/?lang=en'
      stop_bin
    expect: |
      200
      200
      200
    timeout: 300
  - name: GET for another path gets 404 and 404.html
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-routes || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-routes.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-routes.err; exit 0; }
      start_bin ./target/debug/hello-routes 8080 || exit 0
      curl -sS --max-time 10 -o /var/cache/sy-grade/hello-routes.body -w '%{http_code}\n' http://127.0.0.1:8080/foo
      cmp -s /var/cache/sy-grade/hello-routes.body 404.html && echo "the body is 404.html"
      curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8080/foo?next=/'
      stop_bin
    expect: |
      404
      the body is 404.html
      404
    timeout: 300
  - name: POST gets 405 with Allow GET
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-routes || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-routes.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-routes.err; exit 0; }
      start_bin ./target/debug/hello-routes 8080 || exit 0
      curl -sS --max-time 10 -X POST -D /var/cache/sy-grade/hello-routes.head -o /var/cache/sy-grade/hello-routes.body http://127.0.0.1:8080/
      stop_bin
      head -n 1 /var/cache/sy-grade/hello-routes.head | tr -d '\r'
      grep -i -E '^(allow|content-length):' /var/cache/sy-grade/hello-routes.head | tr -d '\r' | sort
      echo "body: $(wc -c < /var/cache/sy-grade/hello-routes.body) bytes"
    expect: |
      HTTP/1.1 405 METHOD NOT ALLOWED
      Allow: GET
      Content-Length: 0
      body: 0 bytes
    timeout: 300
solution: |
  cd /home/learner/lab/hello-routes
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  old = """    let (status_line, filename) = if request_line == "GET / HTTP/1.1" {
          ("HTTP/1.1 200 OK", "hello.html")
      } else {
          ("HTTP/1.1 404 NOT FOUND", "404.html")
      };
  """
  new = """    // the method, the target and the version, separated by spaces
      let mut parts = request_line.split(' ');
      let method = parts.next().unwrap_or("");
      let target = parts.next().unwrap_or("");
      // the path is the target without its query string
      let path = target.split('?').next().unwrap_or("");

      if method != "GET" {
          let response = "HTTP/1.1 405 METHOD NOT ALLOWED\\r\\nAllow: GET\\r\\nContent-Length: 0\\r\\n\\r\\n";
          stream.write_all(response.as_bytes()).unwrap();
          return;
      }

      let (status_line, filename) = if path == "/" {
          ("HTTP/1.1 200 OK", "hello.html")
      } else {
          ("HTTP/1.1 404 NOT FOUND", "404.html")
      };
  """
  assert old in t
  t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo build
```
