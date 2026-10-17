---
id: spec-and-design
title: "The spec and the shape"
summary: "The capstone is one service, eventd, that keeps log events in SQLite and answers questions about them over HTTP, including questions written in the small query language the parsing module built. This lesson writes the spec down, settles the shape of the crate — a library with a thin binary on top, one file per responsibility — and gets a skeleton that builds, serves and refuses, before there is anything to serve."
minutes: 45
objectives:
  - "Read the spec for eventd and say which file of the crate owns each part of it"
  - "Split a service into a library and a thin binary, and say what the split buys"
  - "Write one error enum, and one JSON shape every refusal comes out in"
  - "Build a router that answers before there is anything to answer with"
  - "Name what axum sends for a path with no route, and what is missing from it"
  - "Read a package's own name and version at compile time instead of writing them out twice"
sources:
  - title: "The Cargo Book, Cargo Targets"
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
  - title: "axum, Struct axum::Router"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html
  - title: "axum, Trait axum::response::IntoResponse"
    url: https://docs.rs/axum/0.8.9/axum/response/trait.IntoResponse.html
  - title: "The Cargo Book, Environment Variables"
    url: https://doc.rust-lang.org/cargo/reference/environment-variables.html
  - title: "serde_json, Macro serde_json::json"
    url: https://docs.rs/serde_json/1.0.154/serde_json/macro.json.html
resources:
  - title: "axum, Struct axum::Router, method fallback"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html#method.fallback
    kind: reference
    note: "The route that catches what no other route matched, which this lesson's second task adds."
  - title: "The Rust API Guidelines, Documentation"
    url: https://rust-lang.github.io/api-guidelines/documentation.html
    kind: reference
    note: "Why the crate-level comment at the top of lib.rs is the first thing written, not the last."
---

## What the service has to do

Three modules each built a piece of a service and then threw it away. [[web-services]] built routers, extractors and error responses over a paste store that lived in memory. [[databases]] put rows in SQLite and Postgres through sqlx, with migrations and transactions, and printed them to a terminal. [[parsing]] built logq, a small language for saying which log lines you want — `level = error and bytes > 500` — all the way from bytes to a tree with spans, and then to SQL.

The capstone is the one program those three pieces were for. It is called eventd, it keeps log events, and this is everything it does:

- `GET /health` answers that the service is up.
- `POST /events` takes one event as JSON and keeps it, answering with the id it was given.
- `GET /events` lists events, newest first, with a `limit` and — the point of the whole exercise — a `where` holding a logq filter.
- `GET /events/{id}` answers one event, or says there is none.
- The same binary, run with arguments instead of serving, adds and lists events from a terminal: `eventd add`, `eventd list`, `eventd get`.

An event is six fields: an id the database gives it, an `at` timestamp, a `level`, a `service`, a `message`, and `bytes`, a number that stands for how much the line cost. Those are the fields logq is allowed to mention, and the reason the field list is short is that every field is a column, a filter name, and a thing the JSON has to spell the same way.

What it does not do is as much a decision as what it does. There is no login, no user, and no permission: the service is something you run behind one. There is no paging beyond `limit`, no deleting and no editing — events are a log, and a log is appended to. There is no configuration file; the port is `127.0.0.1:3000` and the database is `events.db` in the working directory. Each of those is a line of code away, and each of them would cost a lesson that is better spent on the seam between storage, the language and HTTP, which is the part nobody shows you.

Six lessons, each one layer: this one settles the shape, the next puts events in SQLite, the third puts the store behind HTTP, the fourth hands the `where` parameter to the parser and the parser's output to the query, the fifth adds tracing and the limits a service needs before anyone else can reach it, and the last tests it from the outside and builds it for release.

## One crate with two faces

The crate is a library with a binary on top. That is one package, two targets: `src/lib.rs` is compiled as the library `eventd`, `src/main.rs` is compiled as the program `eventd`, and the program depends on the library by name like any other crate. Cargo does this without being asked — a package with both files gets both targets.

The split pays for itself in the last lesson. An integration test in `tests/` is a separate crate that can only reach the library, so anything the binary holds is beyond its reach. Put the router in the library and a test can build it, start it on a port the operating system chooses, and drive it with a real client. Put it in `main.rs` and the only way to test the service is to shell out to the binary.

```console runnable
$ cargo new eventd
    Creating binary (application) `eventd` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "eventd"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
```

Four dependencies to start: axum for the HTTP side, tokio to run the futures it hands back, serde for turning Rust values into JSON and back, and serde_json for the places where the shape is decided at runtime rather than by a type. sqlx arrives in the next lesson, the parser's crates never do — logq is written by hand, out of the parsing module, and the whole of it is one file.

The `edition = "2024"` line matters more than it looks: it is why `use axum::{Json, Router, routing::get}` can be written in one brace group, and why the `/events/{id}` route is written with braces rather than the colon older axum used.

## Four files, four jobs

```console runnable
$ ls src
error.rs
http.rs
lib.rs
main.rs
$ cat src/lib.rs
//! eventd: a service that keeps log events and answers questions about them.
//!
//! The crate is a library with a thin binary on top: `main` reads the environment and serves,
//! and everything a test might want to reach lives here.
pub mod error;
pub mod http;
$ cat src/main.rs
//! The binary: one listener, and the router the library builds.
use eventd::http;

#[tokio::main]
async fn main() {
    let app = http::router();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    println!("listening on {}", listener.local_addr().unwrap());
    axum::serve(listener, app).await.unwrap();
}
$ cat src/error.rs
//! The one error a handler can return, and what it becomes over the wire.
use axum::Json;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use serde_json::json;

/// Everything that can go wrong while answering a request.
#[derive(Debug)]
pub enum Error {
    /// What was asked for is not there.
    NotFound,
    /// The request is wrong, and the message says how.
    BadRequest(String),
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let (status, message) = match self {
            Error::NotFound => (StatusCode::NOT_FOUND, "no such event".to_string()),
            Error::BadRequest(why) => (StatusCode::BAD_REQUEST, why),
        };
        (status, Json(json!({ "error": message }))).into_response()
    }
}
$ cat src/http.rs
//! The handlers, and the router that reaches them.
use axum::{Json, Router, routing::get};
use serde_json::{Value, json};

use crate::error::Error;

/// Every route the service answers.
pub fn router() -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/events/{id}", get(one_event))
}

/// Whether the service is up at all.
async fn health() -> Json<Value> {
    Json(json!({ "status": "ok" }))
}

/// One event by id. Nothing is kept yet, so there is never one.
async fn one_event() -> Result<Json<Value>, Error> {
    Err(Error::NotFound)
}
```

`src/lib.rs` is a table of contents and nothing else. Two `pub mod` lines, and the `//!` comment above them that says what the crate is for; the comment is the first thing anybody reading the crate sees, and `cargo doc` puts it on the front page. Everything the service can do is reachable through this file, which is the whole point of the library target.

`src/error.rs` holds the one thing that can go wrong, as an enum with two variants, and the one place it turns into a response. Every refusal this service makes comes out of that `impl IntoResponse` and comes out in the same shape — a JSON object with a single `error` field. A client can be written against that in an afternoon: anything that is not a 2xx has an `error` in it, and the status says which kind. The alternative, which services drift into, is a 404 with a plain-text body here, an empty 400 there, and a 500 with somebody's `Debug` output in it.

`NotFound` carries nothing and `BadRequest` carries the words, and that asymmetry is deliberate. Not finding an event is one fact with nothing to add, so the message lives in the match arm. A bad request is a hundred different facts — a level that is not a level, a limit that is not a number, a filter with a bracket missing — and each one has something useful to say. Lesson four will add a third variant for the filter, because a parse error has more to say than one line of text.

`src/http.rs` has the router and the handlers, and the handlers are deliberately thin. `health` answers a literal. `one_event` answers `Err(Error::NotFound)` whatever you ask it for, because there is nowhere yet to look. Both already have the signature they will keep: a handler returning `Result<Json<Value>, Error>` is a handler whose success side axum turns into a body and whose failure side goes through `IntoResponse`. When the store arrives, the body of that function changes and nothing around it does.

`Json<Value>` is the shape for a value that has no type yet. `json!({ "status": "ok" })` builds a `serde_json::Value` at runtime, and `Json` wraps it so that axum sets the content type and serializes it. From the next lesson on, most of these become real structs with `#[derive(Serialize)]`, which is both faster and a place for the compiler to catch a renamed field — but a health check that answers one word is not worth a struct.

`src/main.rs` is nine lines, and that is the target. It names the address, builds the router out of the library, prints where it is listening and serves. The one thing it does that the library cannot is choose: in the next lesson it grows a match over the command line, so the same binary can serve or be a CLI.

## The skeleton answers before it knows anything

```console runnable
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 8.11s
$ cat /var/tmp/eventd.log
listening on 127.0.0.1:3000
$ curl -s http://127.0.0.1:3000/health; echo
{"status":"ok"}
$ curl -s -i http://127.0.0.1:3000/events/1; echo
HTTP/1.1 404 Not Found
content-type: application/json
content-length: 25
date: Sat, 17 Oct 2026 09:14:20 GMT

{"error":"no such event"}
$ curl -s -i http://127.0.0.1:3000/nothing-here; echo
HTTP/1.1 404 Not Found
content-length: 0
date: Sat, 17 Oct 2026 09:14:20 GMT
```

Three answers, and they are worth reading one at a time.

`/health` is a 200 with `{"status":"ok"}` in it. Note the commands end with a semicolon and an echo: a JSON body has no trailing newline, so without that the next prompt lands on the same line as the answer. That is not a curl quirk — it is the body, exactly as many bytes as `content-length` says.

`/events/1` is a 404 with a JSON body, a content type and a length. That is the error type doing its job: the handler returned `Err(Error::NotFound)`, axum called `into_response` on it, and what came out has the service's one shape. The id in the path never reached the handler — the route is written as `/events/{id}` and the handler takes no arguments, so axum matched the path, captured the segment, and threw it away. The compiler is happy either way; an extractor you do not ask for is simply not run.

`/nothing-here` is the odd one out: a 404 with `content-length: 0`, no content type and no body. Nothing of yours produced that. It is axum's own answer for a path that matched no route, and it is the one hole in the promise that every refusal has an `error` field in it. A client written against this service would parse two answers out of three and fall over on the third. The second task below closes that hole with `fallback`.

The server itself is started the way it will be started all through the capstone: `cargo run` in one terminal, which holds that terminal until you stop it with Ctrl-C, and curl in another. The sandbox gives you as many terminals as you want, and the one running the server is where the log lines will appear once lesson five adds them.

```quiz
id: why-the-router-is-in-the-library
question: "Why does the router live in `src/lib.rs`'s module tree rather than in `src/main.rs`?"
options:
  - text: "An integration test in `tests/` is its own crate and can only reach the library, so a router in the binary cannot be started by a test"
    correct: true
  - text: "A router in `main.rs` cannot be `pub`, and axum requires the type to be public"
    why: "Items in `main.rs` can be `pub` perfectly well. The problem is not visibility, it is that nothing outside the binary target can link against it."
  - text: "Cargo compiles `lib.rs` with optimizations and `main.rs` without them"
    why: "Both targets are compiled with the profile in force — dev or release — and nothing about the file decides that."
  - text: "`#[tokio::main]` only works in a crate that also has a library target"
    why: "`#[tokio::main]` is a macro that wraps a function in a runtime; it has no opinion about targets."
explain: "That is the reason the split is worth the extra file. The test crate links against the library target, builds the router itself, and drives it over a real socket — which is exactly what the last lesson does."
```

```quiz
id: an-unmatched-path
question: "A request arrives for `GET /nothing-here`, a path no route matches. What does the skeleton in this lesson answer?"
options:
  - text: "404, with no body, no content type, and `content-length: 0`"
    correct: true
  - text: "404, with `{\"error\":\"no such event\"}` in it"
    why: "That body comes from `Error::NotFound`, which only a handler can return. No handler ran here."
  - text: "405, because the path exists but the method does not"
    why: "A 405 is what a router answers when the path matched a route and the method did not. Here nothing matched the path."
  - text: "500, because no handler was found to run"
    why: "Nothing failed; the router simply had nothing to run and said so with a 404."
explain: "That is axum's built-in answer for an unmatched path, and it does not go through the service's error type at all — which is why the answer has none of the service's shape in it."
```

```quiz
id: what-axum-asks-of-an-error
question: "`one_event` is written as `async fn one_event() -> Result<Json<Value>, Error>`. What does axum require of `Error` for that signature to compile?"
options:
  - text: "`impl IntoResponse for Error`, which is where the status and body of every refusal are decided"
    correct: true
  - text: "`impl std::error::Error for Error`, so the runtime can print the cause"
    why: "That trait is useful for the `?` operator and for printing, but axum never asks for it. A handler's error type only has to know how to become a response."
  - text: "`impl Serialize for Error`, so the enum can be turned into JSON"
    why: "The JSON here is built by hand inside `into_response`. Serializing the enum itself would leak variant names into the wire format."
  - text: "`#[derive(Debug)]`, which axum uses to build the body"
    why: "The derive is there for your own printing. Nothing in axum reads it, and a body built from `Debug` output is how internals end up in a client's logs."
explain: "Right. The success side needs `IntoResponse` too, and `Json<Value>` already has it."
```

```quiz
id: a-value-against-a-struct
question: "Both `health` and `one_event` answer a `Json<Value>` rather than a struct with `#[derive(Serialize)]`. What is the trade?"
options:
  - text: "`Value` decides the shape at runtime, which costs a map allocation and loses the compiler's check on field names; a struct pins the shape at compile time"
    correct: true
  - text: "`Value` cannot be serialized by serde_json, so it has to be converted first"
    why: "`Value` is serde_json's own type; serializing it is the cheapest path there is."
  - text: "A struct cannot be returned from an async handler"
    why: "It can, as long as it implements `Serialize` and is wrapped in `Json`."
  - text: "`Value` sets the content type to text/plain, and a struct sets it to application/json"
    why: "`Json` sets the content type, whatever is inside it."
explain: "That is why the next lessons use structs for anything with real fields, and leave `json!` for one-off answers like a health check."
```

```quiz
id: what-it-does-not-do
question: "The spec says there is no login, no user and no permission. Is that a gap?"
options:
  - text: "No: it is a decision, and it says where the service is meant to run — behind something that does authenticate — which is as much a part of the shape as the five routes"
    correct: true
  - text: "Yes: a service on a port without authentication is unfinished whatever the spec says"
    correct: false
  - text: "No, because the capstone adds it in the last lesson"
    correct: false
  - text: "Yes, but only for the HTTP side; the command-line face needs none"
    correct: false
explain: "What a program does not do is as much a decision as what it does, and writing it down is what stops it being an oversight. The same spec rules out paging beyond `limit` and deleting, for the same reason."
```

```quiz
id: notfound-carries-nothing
question: "`Error::NotFound` carries no data and `Error::BadRequest` carries a string. Why the asymmetry?"
options:
  - text: "Not finding an event is one fact with nothing to add, so its words live in the match arm — a bad request is many different mistakes, and only the place that found one knows which"
    correct: true
  - text: "Because a 404 has no body, so there is nothing to carry"
    correct: false
  - text: "Because a `String` in an enum variant costs an allocation, and 404 is the common case"
    correct: false
  - text: "Because the 404 is axum's own answer and the service does not write it"
    correct: false
explain: "An enum variant carries what the answer needs and no more. When every 404 would say the same sentence, that sentence belongs in the one place that writes it."
```

```task
id: a-version-route
title: A route that knows the package's version
goal: |
  Add `GET /version` to the router. It answers a JSON object with two fields, `name` and `version`, and the values are the package's own, taken from Cargo at compile time rather than written out a second time in the source:

  ```
  {"name":"eventd","version":"0.1.0"}
  ```

  The status is 200. Change `Cargo.toml`'s version and the answer has to change with it, without touching `src/http.rs`.
hints:
  - "Cargo sets environment variables while it compiles, and `env!` reads one of them and puts the text in the binary: `env!(\"CARGO_PKG_VERSION\")`."
  - "The other one is `CARGO_PKG_NAME`. Both are `&'static str`."
  - "The handler is the same shape as `health`: `async fn version() -> Json<Value>`, and one more `.route(…, get(version))` on the router."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
checks:
  - name: the service names itself
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req GET /version
      stop_bin
    expect: |
      {"name":"eventd","version":"0.1.0"}
      200
    timeout: 300
  - name: it comes from Cargo, not from the source
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      grep -c -E '"0\.1\.0"' src/http.rs
    expect: |
      0
    timeout: 60
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, and the router that reaches them.
  use axum::{Json, Router, routing::get};
  use serde_json::{Value, json};

  use crate::error::Error;

  /// Every route the service answers.
  pub fn router() -> Router {
      Router::new()
          .route("/health", get(health))
          .route("/events/{id}", get(one_event))
          .route("/version", get(version))
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// The name and version cargo built this with.
  async fn version() -> Json<Value> {
      Json(json!({ "name": env!("CARGO_PKG_NAME"), "version": env!("CARGO_PKG_VERSION") }))
  }

  /// One event by id. Nothing is kept yet, so there is never one.
  async fn one_event() -> Result<Json<Value>, Error> {
      Err(Error::NotFound)
  }
  RS
```

```task
id: no-such-route
title: The hole in the one shape
goal: |
  A request for a path no route matches gets axum's own 404: no body, no content type, nothing a client can read. Close it, so that every refusal this service makes has the same shape.

  - Add a fallback handler to the router. It answers 404 with the service's error body, worded `no such route`.
  - The answers that already work keep working: `/health` is still 200, and `/events/1` is still a 404 worded `no such event`.
hints:
  - "`Router::new().route(…).fallback(no_route)` — the fallback is a handler like any other, with no path of its own."
  - "The service already has a way to produce a 404 with a body: a variant of `Error`. `BadRequest` carries its words; `NotFound` has them written in the match arm."
  - "Either add a variant to the enum, or return the tuple yourself: `(StatusCode::NOT_FOUND, Json(json!({ \"error\": \"no such route\" })))`."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
checks:
  - name: a path with no route
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req GET /nothing-here
      req POST /also/not/here '{}'
      stop_bin
    expect: |
      {"error":"no such route"}
      404
      {"error":"no such route"}
      404
    timeout: 300
  - name: and the routes that are there
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req GET /health
      req GET /events/1
      stop_bin
    expect: |
      {"status":"ok"}
      200
      {"error":"no such event"}
      404
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, and the router that reaches them.
  use axum::http::StatusCode;
  use axum::{Json, Router, routing::get};
  use serde_json::{Value, json};

  use crate::error::Error;

  /// Every route the service answers.
  pub fn router() -> Router {
      Router::new()
          .route("/health", get(health))
          .route("/events/{id}", get(one_event))
          .fallback(no_route)
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// Every path the router has no route for.
  async fn no_route() -> (StatusCode, Json<Value>) {
      (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
  }

  /// One event by id. Nothing is kept yet, so there is never one.
  async fn one_event() -> Result<Json<Value>, Error> {
      Err(Error::NotFound)
  }
  RS
```
