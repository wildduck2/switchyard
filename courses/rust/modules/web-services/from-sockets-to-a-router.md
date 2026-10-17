---
id: from-sockets-to-a-router
title: "From sockets to a router"
summary: "The web-server project wrote its status lines and headers into a socket by hand. This lesson starts the module's project, `paste`, on axum, the router most Rust services are built on: what a route is, what a handler is, the trait a function has to satisfy to be one, and the shapes a handler can return. It also reads the answers the router gives when nothing matches: 404 for an unknown path, 405 with an `allow` header for the wrong method, and 400 when a path segment will not parse."
minutes: 45
objectives:
  - "Start a package with axum and tokio, and serve a `Router` on a `TcpListener`"
  - "Write a handler, attach it to a path with `get`, and read what `Router::new().route(…)` builds"
  - "Return four shapes: a string slice, a `String`, a status and a body as a tuple, and `Json<T>`"
  - "Read the 404, the 405 with its `allow` header and the 400 the router produces on its own"
  - "Explain the `Handler` trait error a function with the wrong return type gives, and what the debug-handler attribute is for"
sources:
  - title: "axum, Crate axum"
    url: https://docs.rs/axum/0.8.9/axum/
  - title: "axum, Struct axum::Router"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html
  - title: "axum, Trait axum::handler::Handler"
    url: https://docs.rs/axum/0.8.9/axum/handler/trait.Handler.html
  - title: "axum, Trait axum::response::IntoResponse"
    url: https://docs.rs/axum/0.8.9/axum/response/trait.IntoResponse.html
  - title: "axum, Function axum::serve"
    url: https://docs.rs/axum/0.8.9/axum/fn.serve.html
  - title: "tokio, Struct tokio::net::TcpListener"
    url: https://docs.rs/tokio/1.53.3/tokio/net/struct.TcpListener.html
resources:
  - title: "axum examples"
    url: https://github.com/tokio-rs/axum/tree/main/examples
    kind: reference
    note: "One small runnable program per feature, kept against the current release."
  - title: "tower"
    url: https://docs.rs/tower/0.5.3/tower/
    kind: reference
    note: "The Service trait underneath axum, which the middleware lesson comes back to."
---

## What this part builds

[[project-web-server]] built a web server from the bottom: a `TcpListener`, a thread pool, and the status line and headers written into the socket by hand. That is worth doing once, because everything above it is an answer to a problem that project met. This part never writes a status line again.

The project of this module is `paste`: a service that keeps short texts and hands them back by an id. Over eight lessons it gains routes, shared state, errors that turn into responses, middleware, a client, a token, and tests. This lesson gets it listening.

It is built on axum, which is a router and a set of extractors on top of hyper and tower. Nothing in it is magic: a route is a path and a method mapped to a function, and that function is called a handler.

```console runnable
$ cargo new paste
    Creating binary (application) `paste` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "paste"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
```

Four dependencies. `axum` is the router. `tokio` is the runtime from [[tokio]], with `full` because the server wants its networking, its timers and its macros. `serde` and `serde_json` turn types into JSON and back, which the second half of this lesson starts using.

## The smallest service

```console runnable
$ cat src/main.rs
//! paste: keeps short texts and hands them back by id. This is its first route.
use axum::{Router, routing::get};

/// What the service is, for anyone who asks for its root.
async fn root() -> &'static str {
    "paste\n"
}

#[tokio::main]
async fn main() {
    let app = Router::new().route("/", get(root));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    println!("listening on {}", listener.local_addr().unwrap());
    axum::serve(listener, app).await.unwrap();
}
$ cargo build
    Updating crates.io index
     Locking 60 packages to highest Rust 1.99.0 compatible versions
      Adding matchit v0.8.4 (available: v0.8.6)
   Compiling libc v0.2.191
   Compiling proc-macro2 v1.0.107
   Compiling unicode-ident v1.0.27
…
   Compiling axum v0.8.9
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 9.07s
$ cat /var/tmp/paste.log
listening on 127.0.0.1:3000
$ curl -s http://127.0.0.1:3000/
paste
```

Three things happen in `main`:

- `Router::new().route("/", get(root))` builds the router. `route` takes a path and a method router; `get(root)` is a method router that answers GET with `root` and nothing else.
- `TcpListener::bind` is tokio's, not the standard library's, and it is awaited. `local_addr` reads back the address it was actually given, which matters when the port is 0 and the operating system chooses one.
- `axum::serve(listener, app)` accepts connections until it is stopped. It is a future, so it does nothing until it is awaited, the same laziness [[async-fundamentals]] established.

The first build locks 60 packages, because axum brings hyper, tower and the http types with it. They are compiled once and cached in the target folder.

The handler is an `async fn` that takes nothing and returns a string slice. Nothing in the program mentions a status or a header, and the response has both.

## What the router answers on its own

```console runnable
$ curl -s -i http://127.0.0.1:3000/
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
content-length: 6
date: Sat, 17 Oct 2026 02:45:20 GMT

paste
$ curl -s -i http://127.0.0.1:3000/nothing-here
HTTP/1.1 404 Not Found
content-length: 0
date: Sat, 17 Oct 2026 02:45:20 GMT

$ curl -s -i -X POST http://127.0.0.1:3000/
HTTP/1.1 405 Method Not Allowed
allow: GET,HEAD
content-length: 0
date: Sat, 17 Oct 2026 02:45:20 GMT
```

Three answers nobody wrote:

- A path with no route is 404 Not Found, with a `content-length` of 0. The router has no fallback unless it is given one.
- The right path with the wrong method is 405 Method Not Allowed, and the `allow` header lists what the path does take. `get(root)` registered GET, and the router added HEAD for free, because a HEAD is a GET whose body is thrown away.
- The `content-type` on the answer that worked is text/plain, charset utf-8, which the return type chose.

That last point is the rule worth carrying: in axum the return type decides the status, the headers and the body. The trait that does it is `IntoResponse`, and the standard library and http types a handler is likely to return already implement it.

## Four shapes a handler can return

```console runnable
$ cargo build 2>&1 | tail -2
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.55s
$ curl -s http://127.0.0.1:3000/health
ok
$ curl -s -i http://127.0.0.1:3000/version
HTTP/1.1 200 OK
content-type: application/json
content-length: 34
date: Sat, 17 Oct 2026 02:45:21 GMT

{"name":"paste","version":"0.1.0"}
```

- A string slice and a `String` both become a 200 with text/plain.
- A tuple of a `StatusCode` and a body is a response with that status. The tuple is the usual way to answer with a 201 or a 204 without building a `Response` by hand.
- `Json(value)` serialises the value with serde and sets the content type to application/json. `Version` derives `Serialize`, and `env!` reads the package's name and version at compile time out of the variables Cargo sets.

There is a fifth shape this lesson does not need yet, a `Result` whose two sides are both responses, and the errors lesson is built on it.

## What a handler actually is

A handler is not any function. It is a function that satisfies the `Handler` trait, and axum implements that trait for async functions whose arguments are all extractors and whose return type is a response. Break either half and the error arrives at the `get(…)` call, not at the function:

```console runnable
$ cargo build 2>&1 | head -24
   Compiling paste v0.1.0 (/home/learner/lab/paste)
error[E0277]: the trait bound `fn() -> impl Future<Output = std::net::TcpStream> {stream}: Handler<_, _>` is not satisfied
   --> src/main.rs:31:31
    |
 31 |         .route("/stream", get(stream));
    |                           --- ^^^^^^ the trait `Handler<_, _>` is not implemented for fn item `fn() -> impl Future<Output = std::net::TcpStream> {stream}`
    |                           |
    |                           required by a bound introduced by this call
    |
    = note: Consider using `#[axum::debug_handler]` to improve the error message
note: required by a bound in `axum::routing::get`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/axum-0.8.9/src/routing/method_routing.rs:167:16
    |
167 |             H: Handler<T, S>,
    |                ^^^^^^^^^^^^^ required by this bound in `get`
...
441 | top_level_handler_fn!(get, GET);
    | -------------------------------
    | |                     |
    | |                     required by a bound in this function
    | in this macro invocation
    = note: this error originates in the macro `top_level_handler_fn` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0277`.
```

`TcpStream` is not a response, so `stream` is not a handler, so `get(stream)` has no implementation to pick. The error is about a trait bound on `get`, which is why it points at the route rather than at the body of the function that is wrong, and the note in the middle is the one to act on: adding the debug-handler attribute above the function moves the error onto the function itself and names the argument or the return type at fault. It costs a compile-time dependency and nothing at run time, and on a handler with four extractors it is the difference between a readable error and a wall.

## Arguments are where input comes from

The arguments of a handler are extractors: each one says where the piece of the request it wants lives, and refuses the request on its own if it is not there.

```console runnable
$ cat src/main.rs
//! Two handlers whose arguments say where their input comes from.
use axum::{Router, extract::Path, routing::get};

/// The id comes out of the path, by the name the route gave it.
async fn one(Path(id): Path<String>) -> String {
    format!("paste {id}\n")
}

/// Two of them, in the order the path names them.
async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
    format!("{a} then {b}\n")
}

#[tokio::main]
async fn main() {
    let app = Router::new().route("/p/{id}", get(one)).route("/p/{a}/{b}", get(pair));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.54s
$ curl -s http://127.0.0.1:3000/p/abc
paste abc
$ curl -s http://127.0.0.1:3000/p/7/9
7 then 9
$ curl -s -i http://127.0.0.1:3000/p/7/nine
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 71
date: Sat, 17 Oct 2026 02:45:21 GMT

Invalid URL: Cannot parse value at index 1 with value `nine` to a `u32`
```

- `Path<String>` takes the one segment the route named `id`.
- `Path<(u32, u32)>` takes two, in the order the path names them, and parses each.
- A segment that will not parse is 400 Bad Request, with a message naming the index and the value. Nothing in the handler ran: an extractor that fails answers the request itself, and that is what keeps handlers short.

The braces around a segment name are axum 0.8's syntax. Earlier versions wrote a colon in front of the name instead, and a route written the old way in this version is a panic at startup rather than a 404 — the first thing to check against an example found online.

The next lesson is extractors proper: the body, the query string, the headers, and what each one does when it is not satisfied.

## Check yourself

```quiz
id: allow-header
question: "A service has one route, `get(root)` on `/`. A client sends a POST to `/`. What does the router answer?"
options:
  - text: "405, with an `allow` header listing GET and HEAD"
    correct: true
  - text: "404, because no route matches a POST to that path"
  - text: "400, because the method is wrong"
  - text: "500, because no handler ran"
explain: "The path matched and the method did not, which is 405. The router fills in `allow` from the methods the path has, and HEAD is there because the GET handler serves it with the body dropped. A path that matches nothing at all is the 404."
```

```quiz
id: handler-error-site
question: "A handler returns `std::net::TcpStream`. Where does the compiler report it?"
options:
  - text: "At the `get(handler)` call, as a `Handler` bound that is not satisfied"
    correct: true
  - text: "At the function, as a missing `IntoResponse` implementation"
  - text: "At `axum::serve`, when the router is passed to it"
  - text: "At run time, as a 500 for that route"
explain: "`get` requires its argument to implement `Handler`, and the blanket implementation for async functions requires the return type to be a response. The function on its own is valid Rust, so the error lands on the call that demanded the trait. The debug-handler attribute exists to move it back onto the function."
```

```quiz
id: json-content-type
question: "Which return type makes a response whose content type is application/json?"
options:
  - text: "`Json<T>`, where `T` implements `Serialize`"
    correct: true
  - text: "`String`, when the string holds JSON"
  - text: "`(StatusCode, String)`, when the string holds JSON"
  - text: "Any type that derives `Serialize`"
explain: "`Json` is the wrapper whose `IntoResponse` serialises with serde and sets the header. A `String` is text/plain whatever is in it, and a bare `Serialize` type is not a response at all — it has to be wrapped in something that is."
```

```quiz
id: head-for-free
question: "A route is built with `get(root)` and a client sends a HEAD request to that path. What happens?"
options:
  - text: "It is answered: the router registers HEAD alongside GET, because a HEAD is a GET whose body is thrown away"
    correct: true
  - text: "405 Method Not Allowed, with an `allow` header naming GET"
    correct: false
  - text: "404 Not Found, because no route was registered for HEAD"
    correct: false
  - text: "200, but only because the handler returns a string slice"
    correct: false
explain: "The `allow` header on a 405 from that path lists GET and HEAD, which is where the free registration shows."
```

```quiz
id: path-parse-400
question: "A route is `/add/{a}/{b}` with a handler taking `Path<(u32, u32)>`, and a request arrives for `/add/2/two`. Where is that request answered?"
options:
  - text: "By the extractor, with a 400 naming the index and the value it could not parse — the handler body never runs"
    correct: true
  - text: "By the handler, which receives 0 for the segment that would not parse"
    correct: false
  - text: "By the router, with a 404, because the path did not match"
    correct: false
  - text: "By the runtime, with a 500, because the parse panicked"
    correct: false
explain: "An extractor that cannot build its value answers the request itself. That is what keeps handler bodies free of validation."
```

```quiz
id: braces-not-colon
question: "A route in this version of axum is written `/paste/:id` instead of `/paste/{id}`. What does the program do?"
options:
  - text: "It panics at startup: the colon form is not this version's syntax, so the failure is loud and immediate"
    correct: true
  - text: "It compiles and serves, and every request to `/paste/1` is a 404"
    correct: false
  - text: "It fails to compile, because `route` checks the path at compile time"
    correct: false
  - text: "It works: both forms name a segment"
    correct: false
explain: "Braces are axum 0.8's syntax and a path written the old way is rejected when the router is built — the first thing to check when an example from an older version does not run."
```

## Practice

```task
id: paste-routes
title: A root, a health check and a version
goal: |
  `~/lab/paste` is a package with axum, tokio, serde and serde_json in its `Cargo.toml` and the `main` that `cargo new` writes.

  Make it a service listening on `127.0.0.1:3000` with three GET routes:

  - `/` answers with the text `paste` and a newline.
  - `/health` answers with the status 204 and an empty body.
  - `/version` answers with the JSON object `{"name":"paste","version":"0.1.0"}`.

  Nothing else changes: an unknown path is still the router's own 404.
hints:
  - "A tuple is a response: `async fn health() -> (StatusCode, &'static str)` can return the no-content status and an empty string."
  - "Derive `Serialize` on a struct with a `name` and a `version` field and return `Json` of it. `env!(\"CARGO_PKG_NAME\")` and `env!(\"CARGO_PKG_VERSION\")` read both from Cargo at compile time."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  pkg /home/learner/lab/paste
  if ! grep -q axum /home/learner/lab/paste/src/main.rs 2>/dev/null; then
    cat > /home/learner/lab/paste/src/main.rs <<'RS'
  fn main() {
      println!("Hello, world!");
  }
  RS
  fi
  chown -R learner:learner /home/learner/lab/paste
checks:
  - name: the root answers with the service's name
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /
      stop_bin
    expect: |
      paste
      200
    timeout: 300
  - name: health is a 204 with nothing in it, and an unknown path is still a 404
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /health
      req GET /nothing-here
      stop_bin
    expect: |
      204
      404
    timeout: 300
  - name: version is JSON with the package's name and version
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      curl -sS -o /dev/null -w '%{content_type}\n' http://127.0.0.1:3000/version
      req GET /version
      stop_bin
    expect: |
      application/json
      {"name":"paste","version":"0.1.0"}
      200
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{Json, Router, http::StatusCode, routing::get};
  use serde::Serialize;

  /// What the service is, for anyone who asks for its root.
  async fn root() -> &'static str {
      "paste\n"
  }

  /// A status with nothing to say: the empty body and the 204 go together.
  async fn health() -> (StatusCode, &'static str) {
      (StatusCode::NO_CONTENT, "")
  }

  /// What the service is, as JSON, from a type that knows how to serialise itself.
  #[derive(Serialize)]
  struct Version {
      name: &'static str,
      version: &'static str,
  }

  async fn version() -> Json<Version> {
      Json(Version { name: env!("CARGO_PKG_NAME"), version: env!("CARGO_PKG_VERSION") })
  }

  #[tokio::main]
  async fn main() {
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version));
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```

```task
id: paste-path
title: One id, and two
goal: |
  Add two more GET routes to `~/lab/paste`, keeping the three it has:

  - `/p/{id}` answers with `paste `, then the id, then a newline, for any id.
  - `/p/{a}/{b}` takes two numbers and answers with the first, then ` then `, then the second, then a newline.

  A second segment that is not a number has to be the router's own 400 — do not parse it yourself.
hints:
  - "`async fn one(Path(id): Path<String>) -> String` destructures the extractor in the argument."
  - "Two segments come out as a tuple: `Path((a, b)): Path<(u32, u32)>`. Asking for numbers is what makes a segment that is not one a 400 before the handler runs."
folder: /home/learner/lab/paste
checks:
  - name: one segment, and two
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /p/abc
      req GET /p/7/9
      stop_bin
    expect: |
      paste abc
      200
      7 then 9
      200
    timeout: 300
  - name: a segment that is not a number is the router's 400, and the first three routes still answer
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/p/7/nine
      curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/
      curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/health
      curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/version
      stop_bin
    expect: |
      400
      200
      204
      200
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{Json, Router, extract::Path, http::StatusCode, routing::get};
  use serde::Serialize;

  async fn root() -> &'static str {
      "paste\n"
  }

  async fn health() -> (StatusCode, &'static str) {
      (StatusCode::NO_CONTENT, "")
  }

  #[derive(Serialize)]
  struct Version {
      name: &'static str,
      version: &'static str,
  }

  async fn version() -> Json<Version> {
      Json(Version { name: env!("CARGO_PKG_NAME"), version: env!("CARGO_PKG_VERSION") })
  }

  /// The id comes out of the path, by the name the route gave it.
  async fn one(Path(id): Path<String>) -> String {
      format!("paste {id}\n")
  }

  /// Two of them, in the order the path names them, each parsed by the extractor.
  async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
      format!("{a} then {b}\n")
  }

  #[tokio::main]
  async fn main() {
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair));
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```
