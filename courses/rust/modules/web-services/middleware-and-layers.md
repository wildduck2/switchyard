---
id: middleware-and-layers
title: "Middleware and layers"
summary: "A handler sees one route. A layer sees every request that reaches the router, on the way in and on the way out: that is where a service puts the things no single handler should own — a header on every answer, a log line per request, a limit on how big a body may be and how long an answer may take. This lesson writes middleware as a plain async function, puts ready-made layers from tower-http on top of it, reads what one layer left for a handler, and ends with the difference between a layer over the whole router and a layer over only the routes that matched."
minutes: 55
objectives:
  - "Write a middleware with `middleware::from_fn` and say which half of it runs on the way in"
  - "Read a stack of `.layer` calls in the order the requests actually go through it"
  - "Add `TraceLayer` and a subscriber, and read the fields of the line it logs"
  - "Refuse a request with `RequestBodyLimitLayer` and `TimeoutLayer`, before any handler runs"
  - "Pass a value from a middleware to a handler through the request's extensions"
  - "Choose between `layer` and `route_layer` by what each one sees"
sources:
  - title: "axum, Module axum::middleware"
    url: https://docs.rs/axum/0.8.9/axum/middleware/index.html
  - title: "axum, Function axum::middleware::from_fn"
    url: https://docs.rs/axum/0.8.9/axum/middleware/fn.from_fn.html
  - title: "axum, Struct axum::Extension"
    url: https://docs.rs/axum/0.8.9/axum/struct.Extension.html
  - title: "axum, Struct axum::Router, method route_layer"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html#method.route_layer
  - title: "tower-http, Struct tower_http::trace::TraceLayer"
    url: https://docs.rs/tower-http/0.7.1/tower_http/trace/struct.TraceLayer.html
  - title: "tower-http, Struct tower_http::limit::RequestBodyLimitLayer"
    url: https://docs.rs/tower-http/0.7.1/tower_http/limit/struct.RequestBodyLimitLayer.html
  - title: "tower-http, Struct tower_http::timeout::TimeoutLayer"
    url: https://docs.rs/tower-http/0.7.1/tower_http/timeout/struct.TimeoutLayer.html
resources:
  - title: "tower, Trait tower::Layer"
    url: https://docs.rs/tower/0.5.3/tower/trait.Layer.html
    kind: reference
    note: "The one-method trait every layer in this lesson implements: a service in, a service out."
  - title: "tower-http, the module list"
    url: https://docs.rs/tower-http/0.7.1/tower_http/
    kind: reference
    note: "What else is in the box: compression, CORS, static files, request ids, authorisation."
  - title: "axum, Function axum::middleware::from_fn_with_state"
    url: https://docs.rs/axum/0.8.9/axum/middleware/fn.from_fn_with_state.html
    kind: docs
    note: "The same thing as from_fn for a middleware that needs the router's state."
---

## A middleware is a function over the whole request

A handler is given the pieces of a request it asked for, and gives back a response. A middleware is given the request itself, and what is underneath it, and gives back the response that goes out. Everything a handler cannot see — the path that did not match, the body that was too big to read, the header that every answer in the service should carry — is visible from there.

In axum the smallest way to write one is an async function of two arguments: the request, and a `Next`, which is the rest of the service standing in one value. Calling `next.run(req).await` runs it. What you write before that call happens on the way in; what you write after it happens on the way out, with the response in your hands.

`middleware::from_fn` turns such a function into a layer, and `.layer` puts the layer on the router:

```console runnable
$ cat src/main.rs
//! paste, and the layers a request passes through on the way in and out.
use axum::{
    Router,
    extract::{Path, Request},
    http::HeaderValue,
    middleware::{self, Next},
    response::Response,
    routing::get,
};

async fn root() -> &'static str {
    "paste\n"
}

async fn one(Path(id): Path<u32>) -> String {
    format!("paste {id}\n")
}

/// A middleware is a function over the whole request and the whole response: it is handed the
/// request and what is under it, and gives back the response that goes out.
async fn stamp(req: Request, next: Next) -> Response {
    let started = std::time::Instant::now();
    let mut res = next.run(req).await;
    let micros = started.elapsed().as_micros().to_string();
    res.headers_mut().insert("x-served-by", HeaderValue::from_static("paste"));
    res.headers_mut().insert("x-took-micros", HeaderValue::from_str(&micros).unwrap());
    res
}

#[tokio::main]
async fn main() {
    let app = Router::new()
        .route("/", get(root))
        .route("/p/{id}", get(one))
        .layer(middleware::from_fn(stamp));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1
   Compiling syn v2.0.119
   Compiling tracing-attributes v0.1.31
   Compiling tracing v0.1.44
…
   Compiling axum v0.8.9
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 4.01s
$ curl -s -i http://127.0.0.1:3000/
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
x-served-by: paste
x-took-micros: 7
content-length: 6
date: Sat, 17 Oct 2026 04:19:21 GMT

paste
$ curl -s -i http://127.0.0.1:3000/p/7
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
x-served-by: paste
x-took-micros: 8
content-length: 8
date: Sat, 17 Oct 2026 04:19:21 GMT

paste 7
```

Four things to notice.

The function took the whole `Request` and gave back the whole `Response` — not a body, not a status, the response. That is why it can add a header to an answer it did not write.

The two headers are on both answers. The layer went on the router, not on a route, so every request that reaches that router goes through it, whichever handler ends up running.

`x-took-micros` is a different number on every run — seven and eight microseconds here, and something else on your machine. A middleware measuring the time around `next.run` is measuring the handler and everything inside it, and nothing that happens outside it, which is a useful thing to be precise about later.

And the elapsed time is read after the await, not before. A middleware is one function, but it is two moments: the request is going in at the top, the response is coming back at the bottom, and between them the whole rest of the service ran.

## The order layers go on, and the order they run in

One layer is easy. Three layers raise a question the compiler will not answer for you: which one sees the request first?

Two more middlewares, which do nothing but say when they see what:

```console runnable
$ sed -n "/Two more, which say/,/^}$/p" src/main.rs
/// Two more, which say when they see the request and when they see the response.
async fn outer(req: Request, next: Next) -> Response {
    eprintln!("outer: on the way in");
    let res = next.run(req).await;
    eprintln!("outer: on the way out");
    res
}
$ sed -n "/let app = Router::new/,/outer));/p" src/main.rs
    let app = Router::new()
        .route("/", get(root))
        .route("/p/{id}", get(one))
        .layer(middleware::from_fn(stamp))
        .layer(middleware::from_fn(inner))
        .layer(middleware::from_fn(outer));
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.63s
$ curl -s http://127.0.0.1:3000/
paste
$ cat /var/tmp/paste.log
outer: on the way in
inner: on the way in
inner: on the way out
outer: on the way out
```

The order on the page is stamp, inner, outer. The order on the wire is outer, inner, and then stamp around the handler. The rule: **each `.layer` wraps everything added before it**, so the last one added is the outermost, and the first one added sits closest to the handler.

Read the stack from the bottom up and you have the order requests arrive in. Read it from the top down and you have the order responses leave in. The log shows both at once — in, in, out, out — which is the shape of a function calling a function, because that is exactly what it is.

This matters the moment two layers disagree about who goes first. A layer that logs the status wants to be outside a layer that changes it. A layer that refuses a request wants to be outside the work it is saving. Put them in the wrong order and nothing fails to compile; the service is just subtly wrong.

## A layer somebody else wrote

`tower-http` is a crate of layers for HTTP services, built on the same `Layer` trait as the ones you write by hand — the trait is one method that takes a service and returns a service, which is why a `from_fn` middleware and a `TraceLayer` go in the same stack. It is where the things every service needs come from: logging, timeouts, body limits, compression, CORS.

The logging one is `TraceLayer`, and it comes with a catch worth understanding. The layer does not print. It emits events through the `tracing` crate, which by itself drops them on the floor. Something has to be listening, and that something is a subscriber, installed once at the start of `main`:

```console runnable
$ sed -n "/tracing_subscriber::fmt/,/TraceLayer::new_for_http/p" src/main.rs
    tracing_subscriber::fmt().with_max_level(tracing::Level::DEBUG).with_target(false).with_ansi(false).init();
    let app = Router::new()
        .route("/", get(root))
        .route("/p/{id}", get(one))
        .layer(middleware::from_fn(stamp))
        .layer(middleware::from_fn(inner))
        .layer(middleware::from_fn(outer))
        .layer(TraceLayer::new_for_http());
$ cargo build 2>&1
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.12s
$ curl -s -o /dev/null http://127.0.0.1:3000/p/7

$ curl -s -o /dev/null http://127.0.0.1:3000/nope

$ grep -v "^inner\|^outer" /var/tmp/paste.log
2026-10-17T04:19:23.521098Z DEBUG request{method=GET uri=/p/7 version=HTTP/1.1}: started processing request
2026-10-17T04:19:23.521148Z DEBUG request{method=GET uri=/p/7 version=HTTP/1.1}: finished processing request latency=0 ms status=200
2026-10-17T04:19:23.521167Z DEBUG request{method=GET uri=/p/7 version=HTTP/1.1}: end of stream stream_duration=0 ms
2026-10-17T04:19:23.523751Z DEBUG request{method=GET uri=/nope version=HTTP/1.1}: started processing request
2026-10-17T04:19:23.523782Z DEBUG request{method=GET uri=/nope version=HTTP/1.1}: finished processing request latency=0 ms status=404
```

`tracing_subscriber::fmt()` builds the usual one, which writes human-readable lines to standard error. The three calls on it are settings: `with_max_level` lets DEBUG events through, which is the level `TraceLayer` records at; `with_target(false)` drops the module path the line would otherwise start with; `with_ansi(false)` drops the colour escapes, which are noise in a file and useful only on a terminal.

Then read a line. The timestamp is UTC. DEBUG is the level. The part in braces is the span — the layer opens one per request, named request, with the method, the URI and the HTTP version as its fields, and every event inside the request is printed inside it. After the span comes the message: a line when the request arrives, one when the response is ready, with the latency and the status on it, and one when the body has finished streaming.

Both requests are there, including the one for a path with no route. The layer is outside the router, so a 404 the router produced is a response like any other on the way out.

## Layers that answer on their own

So far every layer has called `next.run`. Nothing makes that compulsory. A layer that decides the request should not happen can produce the response itself, and the rest of the service never runs.

Two from `tower-http` that do exactly that, over a route that waits on purpose and a route that echoes the length of its body:

```console runnable
$ sed -n "/layer(TraceLayer/,/from_millis(100)));/p" src/main.rs
        .layer(TraceLayer::new_for_http())
        .layer(RequestBodyLimitLayer::new(32))
        .layer(TimeoutLayer::new(Duration::from_millis(100)));
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.80s
$ curl -s -i -X POST -d "a short body" http://127.0.0.1:3000/echo
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
x-served-by: paste
x-took-micros: 18
content-length: 9
date: Sat, 17 Oct 2026 04:19:24 GMT

12 bytes
$ curl -s -i -X POST -d "a body that is well over the thirty-two bytes the layer allows" http://127.0.0.1:3000/echo
HTTP/1.1 413 Payload Too Large
content-type: text/plain; charset=utf-8
content-length: 21
date: Sat, 17 Oct 2026 04:19:24 GMT

length limit exceeded
$ curl -s -i http://127.0.0.1:3000/slow
HTTP/1.1 408 Request Timeout
content-length: 0
date: Sat, 17 Oct 2026 04:19:24 GMT
```

`RequestBodyLimitLayer::new(32)` refuses a body longer than thirty-two bytes with a 413 and a short text explaining itself. `TimeoutLayer::new(Duration::from_millis(100))` gives the whole thing underneath it a hundred milliseconds; the route that sleeps for three hundred gets a 408 with no body at all, and the answer the handler was going to send is dropped on the floor when it finally arrives.

Look at the headers on the two refusals, and at the headers on the request that worked. The 200 carries `x-served-by` and `x-took-micros`. The 413 and the 408 carry neither — and that is the whole point. Those two layers were added last, so they are outside everything else, including the middleware that stamps the headers. A request they refuse never reaches it. The service did not spend a handler, a body read, a lock or a log line on a request it was always going to turn away.

axum has a limit of its own, before any of this: the extractors that read a whole body — `String`, `Bytes`, `Json` — stop at two megabytes unless you say otherwise with `DefaultBodyLimit`. The tower-http layer is the one to reach for when the limit should apply to a route rather than to an extractor, or when it should be smaller than the default.

## What a middleware leaves for the handler

A middleware that only adds headers does not need to tell anyone what it did. One that makes a decision usually does: which user this is, which request id this is, which tenant the host header named. The place to put that is the request's extensions — a map on the request keyed by type, which is the detail that shapes the code you write.

Keyed by type means one value per type, and it means a bare `u64` would collide with every other middleware that ever wanted to store a number. So the value gets a type of its own, a one-field struct around the number, and the handler asks for it back by that type with the `Extension` extractor:

```console runnable
$ sed -n "/Something a middleware made/,/^static NEXT_ID/p" src/main.rs
/// Something a middleware made, for a handler further in to read.
#[derive(Clone)]
struct RequestId(u64);

static NEXT_ID: AtomicU64 = AtomicU64::new(1);
$ sed -n "/The request carries it in/,/^}$/p" src/main.rs
/// The request carries it in; the response carries it out.
async fn tag(mut req: Request, next: Next) -> Response {
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    req.extensions_mut().insert(RequestId(id));
    let mut res = next.run(req).await;
    res.headers_mut().insert("x-request-id", HeaderValue::from_str(&id.to_string()).unwrap());
    res
}
$ sed -n "/async fn whoami/,/^}$/p" src/main.rs
async fn whoami(Extension(RequestId(id)): Extension<RequestId>) -> String {
    format!("request {id}\n")
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.77s
$ curl -s -i http://127.0.0.1:3000/whoami
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
x-served-by: paste
x-took-micros: 12
x-request-id: 1
content-length: 10
date: Sat, 17 Oct 2026 04:19:25 GMT

request 1
$ curl -s http://127.0.0.1:3000/whoami
request 2
```

`req.extensions_mut().insert(RequestId(id))` on the way in, `Extension(RequestId(id))` in the handler's arguments, and the same value comes out — pattern-matched down to the number in the argument list, the way any other tuple struct is. The type has to be `Clone`, because the extractor hands the handler a copy and leaves the request's own intact.

The counter is a `static AtomicU64`, incremented with `fetch_add`: the middleware runs on many tasks at once, and this is the cheapest correct way to hand out numbers under that — see [[concurrency]] for what the ordering argument means. The first request gets one, the second gets two, and the header on the way out carries the same number the handler saw.

When the middleware needs the router's state rather than a static, `from_fn_with_state` is the same function with the state handed to it as a first argument.

## Everything, or only what matched

The last distinction is between two methods that look interchangeable and are not. `.layer` wraps the whole router: every request, including the ones no route matched. `.route_layer` wraps only the routes, so a request that matched nothing goes straight to the 404 without running it.

The same middleware twice, once each way:

```console runnable
$ sed -n "/One of these is added/,/^}$/p" src/main.rs
/// One of these is added with `layer`, the other with `route_layer`.
async fn everything(req: Request, next: Next) -> Response {
    eprintln!("layer: saw {}", req.uri());
    next.run(req).await
}
$ sed -n "/route_layer(middleware/,/from_fn(stamp))/p" src/main.rs
        .route_layer(middleware::from_fn(matched_only))
        .layer(middleware::from_fn(everything))
        .layer(middleware::from_fn(stamp))
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.82s
$ curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/
200
$ curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/nope
404
$ grep "^layer:\|^route_layer:" /var/tmp/paste.log
layer: saw /
route_layer: saw /
layer: saw /nope
```

The request for the root matched a route, so both of them saw it. The request for a path with no route was seen by the one added with `.layer` and not by the one added with `.route_layer`.

That is the choice in one line: an expensive or opinionated layer — authorisation, a rate limiter — usually wants `route_layer`, so that a request for a path this service has never heard of is answered with a plain 404 instead of being told it needs credentials for something that does not exist. A layer that is supposed to see everything — logging, a request id, a timeout — wants `layer`.

A layer is a value of a type that wraps a service in another service, and both methods take any of them; what differs is only the service being wrapped. The generic machinery underneath — one trait, implemented once per layer, composing types into types — is the same trick as [[generics-and-traits]], applied to a whole HTTP service instead of to a function argument.

```quiz
id: layer-order
question: "A router is built with `.layer(a)` then `.layer(b)` then `.layer(c)`. Which layer sees the request first?"
options:
  - text: "`c`: each `.layer` wraps everything added before it, so the last one added is the outermost"
    correct: true
  - text: "`a`: layers run in the order they are written"
    correct: false
  - text: "Whichever is listed first after the routes, since routes are matched before layers"
    correct: false
  - text: "They run at the same time, on separate tasks"
    correct: false
explain: "Read the stack bottom-up for the order requests go in, top-down for the order responses come out. The first layer added is the one closest to the handler."
```

```quiz
id: refused-outside
question: "A body-limit layer added after a header-stamping middleware refuses a request with a 413. Why does that 413 carry none of the stamped headers?"
options:
  - text: "The limit layer is outside the stamping one and answered on its own, so the middleware under it never ran"
    correct: true
  - text: "A 413 is not allowed to carry custom headers"
    correct: false
  - text: "tower-http layers replace the response, dropping headers other layers added"
    correct: false
  - text: "The stamping middleware only runs when a handler matched"
    correct: false
explain: "A layer does not have to call `next.run`. When it answers by itself, everything inside it — middleware, router, handler — is skipped, which is exactly the saving a limit is there to make."
```

```quiz
id: layer-vs-route-layer
question: "What does `route_layer` do that `layer` does not?"
options:
  - text: "It runs only for requests that matched a route in this router, leaving unmatched paths to go straight to the 404"
    correct: true
  - text: "It applies the layer to one route rather than to all of them"
    correct: false
  - text: "It runs the layer after the handler instead of around it"
    correct: false
  - text: "It makes the layer run on the response only"
    correct: false
explain: "The usual reason to want it is an authorisation layer: a path the service does not have should answer 404, not 401."
```

```quiz
id: limit-outside-the-stamp
question: "A body limit layer is added outside a middleware that stamps a header on every answer. A request over the limit arrives. What does the client get?"
options:
  - text: "413, with none of the stamped headers: the limit answered before the inner middleware was ever called"
    correct: true
  - text: "413, with the stamped headers, because the middleware runs for every answer"
    correct: false
  - text: "400, because the body could not be read"
    correct: false
  - text: "The handler's answer, with the body truncated at the limit"
    correct: false
explain: "A layer that refuses, refuses on behalf of everything underneath it — so whatever is underneath, including header stamping and logging, does not happen. Where a layer sits decides what its refusals carry."
```

```quiz
id: default-body-limit
question: "A service adds no body-limit layer at all. How large a body will it read?"
options:
  - text: "2 MB: axum applies a default limit, and a service that wants another number says so with a layer"
    correct: true
  - text: "As much as the client sends, until the process runs out of memory"
    correct: false
  - text: "Whatever the operating system's socket buffer holds"
    correct: false
  - text: "Nothing: without a limit layer every body is refused"
    correct: false
explain: "The default is there so that forgetting the layer is not a way to be knocked over. The layer is for choosing a different number, in either direction."
```

```quiz
id: extensions-by-type
question: "A middleware inserts a request id into the request's extensions and a handler takes it with the `Extension` extractor. What is the value stored under?"
options:
  - text: "Its type: extensions are a map keyed by type, which is why the id is a `RequestId` newtype rather than a bare `u64`"
    correct: true
  - text: "A string name given when it is inserted"
    correct: false
  - text: "The name of the middleware that inserted it"
    correct: false
  - text: "An index, in the order things were inserted"
    correct: false
explain: "A bare `u64` would collide with every other `u64` anybody puts there. The newtype is what makes the slot the middleware's own."
```

```task
id: paste-request-id
title: A number for every request
goal: |
  `~/lab/paste` is where the errors lesson left it: the error enum, the wrapper around the JSON extractor, and the fallback. Give every request a number of its own.

  - A middleware, written with `middleware::from_fn` and added with `.layer` so that it sees every request including the ones no route matched. It numbers requests from 1, upwards, and sets the number on the way out as the response header `x-request-id`.
  - The number goes into the request's extensions on the way in, inside a type of its own.
  - A new route, `GET /whoami`, whose handler reads that number back out of the extensions with `Extension` and answers with it on a line of its own — the digits and nothing else, so `1` for the first request the service handles.
  - Everything that worked before still works, and the new header is on those answers too.
hints:
  - "`async fn tag(mut req: Request, next: Next) -> Response`, with `req.extensions_mut().insert(…)` before the await and `res.headers_mut().insert(…)` after it."
  - "A `static NEXT_ID: AtomicU64 = AtomicU64::new(1);` and `NEXT_ID.fetch_add(1, Ordering::Relaxed)` hands out the numbers."
  - "The value in the extensions needs a type of its own and a `#[derive(Clone)]`; the handler asks for it as `Extension(RequestId(id)): Extension<RequestId>`."
  - "A header value is built with `HeaderValue::from_str(&id.to_string()).unwrap()`."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
checks:
  - name: every answer carries a number, and the numbers climb
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      header_of x-request-id GET /
      header_of x-request-id GET /count
      header_of x-request-id GET /nope
      stop_bin
    expect: |
      1
      2
      3
    timeout: 300
  - name: the handler answers with the number the middleware gave it
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /whoami
      req GET /whoami
      stop_bin
    expect: |
      1
      200
      2
      200
    timeout: 300
  - name: what worked before still works
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status POST /p '{"text":"the first one"}'
      req GET /p/1
      req GET /count
      json_keys GET /p/9
      json_keys GET /nowhere
      stop_bin
    expect: |
      201
      the first one
      200
      1 kept
      200
      error
      404
      error
      404
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Extension, Json, Router,
      extract::{FromRef, FromRequest, Path, Query, Request, State, rejection::JsonRejection},
      http::{HeaderValue, StatusCode, Uri, header},
      middleware::{self, Next},
      response::{IntoResponse, Response},
      routing::get,
  };
  use serde::{Deserialize, Serialize};
  use std::{
      collections::HashMap,
      sync::{
          Arc, Mutex,
          atomic::{AtomicU64, Ordering},
      },
  };

  /// The texts, and the id the next one will get.
  #[derive(Default)]
  struct Store {
      next: u32,
      texts: HashMap<u32, String>,
  }

  /// Everything a handler in this service can fail with, and nothing else.
  #[derive(Debug)]
  enum AppError {
      NotFound(u32),
      TooLong { bytes: usize, max: usize },
      NoRoute(String),
      Body { status: StatusCode, message: String },
  }

  /// What a failure looks like on the wire: one shape, every time.
  #[derive(Serialize)]
  struct ErrorBody {
      error: String,
  }

  /// The one place in the program where a failure becomes a response.
  impl IntoResponse for AppError {
      fn into_response(self) -> Response {
          let (status, error) = match self {
              AppError::NotFound(id) => (StatusCode::NOT_FOUND, format!("no paste with id {id}")),
              AppError::TooLong { bytes, max } => {
                  (StatusCode::PAYLOAD_TOO_LARGE, format!("{bytes} bytes is over the limit of {max}"))
              }
              AppError::NoRoute(path) => (StatusCode::NOT_FOUND, format!("nothing at {path}")),
              AppError::Body { status, message } => (status, message),
          };
          (status, Json(ErrorBody { error })).into_response()
      }
  }

  /// A JSON body, refused in this service's shape instead of axum's.
  struct AppJson<T>(T);

  impl<S, T> FromRequest<S> for AppJson<T>
  where
      Json<T>: FromRequest<S, Rejection = JsonRejection>,
      S: Send + Sync,
  {
      type Rejection = AppError;

      async fn from_request(req: Request, state: &S) -> Result<Self, Self::Rejection> {
          let Json(value) = Json::<T>::from_request(req, state).await?;
          Ok(Self(value))
      }
  }

  /// The rejection keeps its own status and its own words; only the shape changes.
  impl From<JsonRejection> for AppError {
      fn from(r: JsonRejection) -> Self {
          AppError::Body { status: r.status(), message: r.body_text() }
      }
  }

  /// A handler may return the error on its own: it is already a response.
  async fn nowhere(uri: Uri) -> AppError {
      AppError::NoRoute(uri.to_string())
  }

  /// The number this request got: made by a middleware, read by a handler.
  #[derive(Clone)]
  struct RequestId(u64);

  /// One counter for the whole program, which every request moves on by one.
  static NEXT_ID: AtomicU64 = AtomicU64::new(1);

  /// On the way in the number goes into the request; on the way out it goes onto the response.
  async fn tag(mut req: Request, next: Next) -> Response {
      let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
      req.extensions_mut().insert(RequestId(id));
      let mut res = next.run(req).await;
      res.headers_mut().insert("x-request-id", HeaderValue::from_str(&id.to_string()).unwrap());
      res
  }

  /// The handler asks for what the middleware made, not for the counter.
  async fn whoami(Extension(RequestId(id)): Extension<RequestId>) -> String {
      format!("{id}\n")
  }

  /// Settings, which no handler changes.
  #[derive(Clone)]
  struct Config {
      name: String,
      max_bytes: usize,
  }

  /// What every handler shares. `FromRef` lets a handler ask for one field instead of all of it.
  #[derive(Clone, FromRef)]
  struct AppState {
      store: Arc<Mutex<Store>>,
      config: Config,
  }

  /// The state this handler asks for is a field of the router's state, not the whole of it.
  async fn limits(State(config): State<Config>) -> String {
      format!("{} takes {} bytes\n", config.name, config.max_bytes)
  }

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

  /// The text kept under this id, or the error that says there is none.
  async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> Result<String, AppError> {
      let store = app.store.lock().unwrap();
      store.texts.get(&id).cloned().ok_or(AppError::NotFound(id))
  }

  async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
      format!("{a} then {b}\n")
  }

  async fn count(State(app): State<AppState>) -> String {
      format!("{} kept\n", app.store.lock().unwrap().texts.len())
  }

  #[derive(Deserialize)]
  struct NewPaste {
      text: String,
      title: Option<String>,
  }

  #[derive(Serialize)]
  struct Created {
      id: u32,
      title: String,
      bytes: usize,
  }

  /// The state comes first: the extractor that reads the body has to be last.
  async fn create(State(app): State<AppState>, AppJson(new): AppJson<NewPaste>) -> Result<Response, AppError> {
      let bytes = new.text.len();
      if bytes > app.config.max_bytes {
          return Err(AppError::TooLong { bytes, max: app.config.max_bytes });
      }
      let id = {
          let mut store = app.store.lock().unwrap();
          store.next += 1;
          let id = store.next;
          store.texts.insert(id, new.text);
          id
      };
      let answer = Created { id, title: new.title.unwrap_or_else(|| "untitled".to_string()), bytes };
      Ok((StatusCode::CREATED, [(header::LOCATION, format!("/p/{id}"))], Json(answer)).into_response())
  }

  /// Everything here is optional: an `Option` for the number, serde's default for the string.
  #[derive(Deserialize)]
  struct List {
      limit: Option<u32>,
      #[serde(default)]
      tag: String,
  }

  async fn list(Query(q): Query<List>) -> String {
      let limit = q.limit.map(|n| n.to_string()).unwrap_or_else(|| "none".to_string());
      format!("limit={limit} tag={}\n", q.tag)
  }

  #[tokio::main]
  async fn main() {
      let state = AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      };
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list).post(create))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair))
          .route("/count", get(count))
          .route("/limits", get(limits))
          .route("/whoami", get(whoami))
          .fallback(nowhere)
          .layer(middleware::from_fn(tag))
          .with_state(state);
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```

```task
id: paste-guards
title: Two layers that answer by themselves
goal: |
  Put two ready-made layers from `tower-http` on the service, outside everything else, so that a request they refuse costs nothing.

  - A route `GET /slow` whose handler waits 300 milliseconds and then answers.
  - `TimeoutLayer`, with a limit of 100 milliseconds, added last of all — so `/slow` answers 408 and every other route is untouched.
  - `RequestBodyLimitLayer`, with a limit of 1024 bytes, added just inside it — so a body over a kilobyte is refused by the layer, in the layer's own words, while a text that is merely over the service's 64-byte limit still gets the service's own JSON error.
hints:
  - "The crate is already in Cargo.toml: `use tower_http::{limit::RequestBodyLimitLayer, timeout::TimeoutLayer};`."
  - "`tokio::time::sleep(Duration::from_millis(300)).await` is the wait; `Duration` comes from `std::time`."
  - "The last `.layer` added is the outermost, so the timeout goes after the body limit, and both go after any middleware of your own."
  - "Nothing in the handlers changes: both layers answer before a handler is reached."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
checks:
  - name: the slow route times out, the quick ones do not
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status GET /slow
      status GET /
      status GET /count
      stop_bin
    expect: |
      408
      200
      200
    timeout: 300
  - name: which 413 came back, the layer's or the service's
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      small=$(python3 -c 'import json; print(json.dumps({"text": "x" * 65}))')
      big=$(python3 -c 'import json; print(json.dumps({"text": "x" * 1200}))')
      shape_of POST /p "$small"
      shape_of POST /p "$big"
      req GET /count
      stop_bin
    expect: |
      json
      413
      text
      413
      0 kept
      200
    timeout: 300
  - name: a text within both limits is still kept
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status POST /p '{"text":"the first one"}'
      req GET /p/1
      req GET /count
      stop_bin
    expect: |
      201
      the first one
      200
      1 kept
      200
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Extension, Json, Router,
      extract::{FromRef, FromRequest, Path, Query, Request, State, rejection::JsonRejection},
      http::{HeaderValue, StatusCode, Uri, header},
      middleware::{self, Next},
      response::{IntoResponse, Response},
      routing::get,
  };
  use serde::{Deserialize, Serialize};
  use std::{
      collections::HashMap,
      sync::{
          Arc, Mutex,
          atomic::{AtomicU64, Ordering},
      },
      time::Duration,
  };
  use tower_http::{limit::RequestBodyLimitLayer, timeout::TimeoutLayer};

  /// The texts, and the id the next one will get.
  #[derive(Default)]
  struct Store {
      next: u32,
      texts: HashMap<u32, String>,
  }

  /// Everything a handler in this service can fail with, and nothing else.
  #[derive(Debug)]
  enum AppError {
      NotFound(u32),
      TooLong { bytes: usize, max: usize },
      NoRoute(String),
      Body { status: StatusCode, message: String },
  }

  /// What a failure looks like on the wire: one shape, every time.
  #[derive(Serialize)]
  struct ErrorBody {
      error: String,
  }

  /// The one place in the program where a failure becomes a response.
  impl IntoResponse for AppError {
      fn into_response(self) -> Response {
          let (status, error) = match self {
              AppError::NotFound(id) => (StatusCode::NOT_FOUND, format!("no paste with id {id}")),
              AppError::TooLong { bytes, max } => {
                  (StatusCode::PAYLOAD_TOO_LARGE, format!("{bytes} bytes is over the limit of {max}"))
              }
              AppError::NoRoute(path) => (StatusCode::NOT_FOUND, format!("nothing at {path}")),
              AppError::Body { status, message } => (status, message),
          };
          (status, Json(ErrorBody { error })).into_response()
      }
  }

  /// A JSON body, refused in this service's shape instead of axum's.
  struct AppJson<T>(T);

  impl<S, T> FromRequest<S> for AppJson<T>
  where
      Json<T>: FromRequest<S, Rejection = JsonRejection>,
      S: Send + Sync,
  {
      type Rejection = AppError;

      async fn from_request(req: Request, state: &S) -> Result<Self, Self::Rejection> {
          let Json(value) = Json::<T>::from_request(req, state).await?;
          Ok(Self(value))
      }
  }

  /// The rejection keeps its own status and its own words; only the shape changes.
  impl From<JsonRejection> for AppError {
      fn from(r: JsonRejection) -> Self {
          AppError::Body { status: r.status(), message: r.body_text() }
      }
  }

  /// A handler may return the error on its own: it is already a response.
  async fn nowhere(uri: Uri) -> AppError {
      AppError::NoRoute(uri.to_string())
  }

  /// Slow on purpose: something for the timeout layer to catch.
  async fn slow() -> &'static str {
      tokio::time::sleep(Duration::from_millis(300)).await;
      "eventually\n"
  }

  /// The number this request got: made by a middleware, read by a handler.
  #[derive(Clone)]
  struct RequestId(u64);

  /// One counter for the whole program, which every request moves on by one.
  static NEXT_ID: AtomicU64 = AtomicU64::new(1);

  /// On the way in the number goes into the request; on the way out it goes onto the response.
  async fn tag(mut req: Request, next: Next) -> Response {
      let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
      req.extensions_mut().insert(RequestId(id));
      let mut res = next.run(req).await;
      res.headers_mut().insert("x-request-id", HeaderValue::from_str(&id.to_string()).unwrap());
      res
  }

  /// The handler asks for what the middleware made, not for the counter.
  async fn whoami(Extension(RequestId(id)): Extension<RequestId>) -> String {
      format!("{id}\n")
  }

  /// Settings, which no handler changes.
  #[derive(Clone)]
  struct Config {
      name: String,
      max_bytes: usize,
  }

  /// What every handler shares. `FromRef` lets a handler ask for one field instead of all of it.
  #[derive(Clone, FromRef)]
  struct AppState {
      store: Arc<Mutex<Store>>,
      config: Config,
  }

  /// The state this handler asks for is a field of the router's state, not the whole of it.
  async fn limits(State(config): State<Config>) -> String {
      format!("{} takes {} bytes\n", config.name, config.max_bytes)
  }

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

  /// The text kept under this id, or the error that says there is none.
  async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> Result<String, AppError> {
      let store = app.store.lock().unwrap();
      store.texts.get(&id).cloned().ok_or(AppError::NotFound(id))
  }

  async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
      format!("{a} then {b}\n")
  }

  async fn count(State(app): State<AppState>) -> String {
      format!("{} kept\n", app.store.lock().unwrap().texts.len())
  }

  #[derive(Deserialize)]
  struct NewPaste {
      text: String,
      title: Option<String>,
  }

  #[derive(Serialize)]
  struct Created {
      id: u32,
      title: String,
      bytes: usize,
  }

  /// The state comes first: the extractor that reads the body has to be last.
  async fn create(State(app): State<AppState>, AppJson(new): AppJson<NewPaste>) -> Result<Response, AppError> {
      let bytes = new.text.len();
      if bytes > app.config.max_bytes {
          return Err(AppError::TooLong { bytes, max: app.config.max_bytes });
      }
      let id = {
          let mut store = app.store.lock().unwrap();
          store.next += 1;
          let id = store.next;
          store.texts.insert(id, new.text);
          id
      };
      let answer = Created { id, title: new.title.unwrap_or_else(|| "untitled".to_string()), bytes };
      Ok((StatusCode::CREATED, [(header::LOCATION, format!("/p/{id}"))], Json(answer)).into_response())
  }

  /// Everything here is optional: an `Option` for the number, serde's default for the string.
  #[derive(Deserialize)]
  struct List {
      limit: Option<u32>,
      #[serde(default)]
      tag: String,
  }

  async fn list(Query(q): Query<List>) -> String {
      let limit = q.limit.map(|n| n.to_string()).unwrap_or_else(|| "none".to_string());
      format!("limit={limit} tag={}\n", q.tag)
  }

  #[tokio::main]
  async fn main() {
      let state = AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      };
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list).post(create))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair))
          .route("/count", get(count))
          .route("/limits", get(limits))
          .route("/whoami", get(whoami))
          .route("/slow", get(slow))
          .fallback(nowhere)
          .layer(middleware::from_fn(tag))
          .layer(RequestBodyLimitLayer::new(1024))
          .layer(TimeoutLayer::new(Duration::from_millis(100)))
          .with_state(state);
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```
